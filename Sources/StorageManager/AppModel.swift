import AppKit
import StorageCore
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case map = "Mapa", clean = "Limpeza", recommendations = "Recomendações", system = "Dados do Sistema"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .map: "square.grid.2x2"
        case .clean: "sparkles"
        case .recommendations: "list.bullet"
        case .system: "gearshape.2"
        }
    }
}

struct Notice: Identifiable {
    let id = UUID()
    let text: String
    let isError: Bool
    var showTrash = false
}

/// Pedido que só segue depois da confirmação do usuário.
struct Pending: Identifiable {
    enum Kind { case deleteNode(Node), emptyNode(Node), deleteItems([Recommendation]) }
    let id = UUID()
    let kind: Kind
}

@MainActor @Observable
final class AppModel {
    enum Phase { case welcome, scanning, ready }
    var phase = Phase.welcome
    var screen: Screen? = .map
    var progress = ScanProgress()
    var disk: DiskInfo?
    var root: Node?
    var current: Node?
    var items: [Recommendation] = []
    var overview: Overview?
    var denied = 0
    /// Muda quando a árvore muda, para o mapa refazer o layout.
    var revision = 0
    var busy: String?
    var notice: Notice?
    var pending: Pending?
    var excluded: Set<String> = []
    var runningApps: Set<String> = []
    private var scanner: DiskScanner?

    /// O macOS não informa esta permissão; o jeito é tentar abrir algo que só ela libera.
    /// São vários locais porque nenhum deles existe em todas as versões do sistema.
    var hasFullAccess: Bool {
        let home = NSHomeDirectory()
        return ["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Safari",
                home + "/Library/Messages", home + "/Library/Mail"].contains { path in
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd) }
            return fd >= 0
        }
    }

    func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, _ in
            if app != nil { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // MARK: Análise

    func scan() {
        guard phase != .scanning else { return }
        phase = .scanning
        progress = ScanProgress()
        notice = nil
        let scanner = DiskScanner()
        let access = hasFullAccess
        self.scanner = scanner
        Task {
            let work = Task.detached(priority: .userInitiated) { () -> (ScanResult, [Recommendation], DiskInfo?, Overview)? in
                guard let r = scanner.run() else { return nil }
                let items = Classifier(root: r.root).run()
                let disk = DiskInfo.load()
                return (r, items, disk, SystemData.build(root: r.root, disk: disk, denied: r.deniedPaths.count, fullAccess: access))
            }
            let ticker = Task {
                while !Task.isCancelled { progress = scanner.snapshot(); try? await Task.sleep(for: .milliseconds(120)) }
            }
            let result = await work.value
            ticker.cancel()
            self.scanner = nil
            guard let (r, items, disk, overview) = result else { phase = root == nil ? .welcome : .ready; return }
            root = r.root
            current = r.root
            self.items = items
            self.disk = disk
            self.overview = overview
            denied = r.deniedPaths.count
            excluded = []
            refreshRunning()
            revision += 1
            phase = .ready
        }
    }

    func cancelScan() { scanner?.cancel() }

    // MARK: Limpeza

    func refreshRunning() {
        var names = Set<String>()
        for a in NSWorkspace.shared.runningApplications {
            if let n = a.localizedName { names.insert(n.lowercased()) }
            if let b = a.bundleIdentifier { names.insert(b.lowercased()) }
        }
        runningApps = names
    }

    /// Reconhece "Slack", "com.app.id" e "Google/Chrome" como pastas de um app aberto.
    func isRunning(_ item: Recommendation) -> Bool {
        let parts = item.path.lowercased().split(separator: "/").map(String.init)
        guard let lib = parts.firstIndex(of: "library") else { return false }
        for i in (lib + 1)..<max(lib + 1, parts.count) {
            if runningApps.contains(parts[i]) || runningApps.contains(parts[i - 1] + " " + parts[i]) { return true }
        }
        return false
    }

    var cleanable: [Recommendation] { items.filter { $0.safe && $0.action == .trash } }
    var cleanSelection: [Recommendation] { cleanable.filter { !excluded.contains($0.id) && !isRunning($0) } }

    func clean(_ list: [Recommendation], mode: Remover.Mode) {
        refreshRunning()
        let list = list.filter { !isRunning($0) }
        guard !list.isEmpty else { return }
        run("Limpando \(list.count) itens", mode: mode) {
            var done: [String] = [], failed: [String] = []
            for i in list {
                do { try Remover.remove(path: i.path, identity: i.identity, mode: mode); done.append(i.path) } catch {
                    failed.append("\(i.title): \(error.localizedDescription)")
                }
            }
            return (done, failed)
        }
    }

    func remove(_ item: Recommendation) {
        run("Movendo \(item.title)", mode: .trash) {
            do { try Remover.remove(path: item.path, identity: item.identity, mode: .trash); return ([item.path], []) } catch {
                return ([], [error.localizedDescription])
            }
        }
    }

    func refusal(_ n: Node) -> String? { RemovalGuard.refusal(path: n.path, home: NSHomeDirectory(), manual: true) }
    func emptyRefusal(_ n: Node) -> String? {
        n.isDirectory ? RemovalGuard.emptyRefusal(path: n.path, home: NSHomeDirectory()) : "Não é uma pasta."
    }

    func remove(_ node: Node, mode: Remover.Mode) {
        let path = node.path, identity = FileIdentity(path: node.path)
        run(mode == .trash ? "Movendo \(node.name)" : "Apagando \(node.name)", mode: mode) {
            do { try Remover.remove(path: path, identity: identity, mode: mode, manual: true); return ([path], []) } catch {
                return ([], [error.localizedDescription])
            }
        }
    }

    func empty(_ node: Node, mode: Remover.Mode) {
        let path = node.path, identity = FileIdentity(path: node.path)
        run("Esvaziando \(node.name)", mode: mode, emptied: path) {
            do {
                let failed = try Remover.empty(path: path, identity: identity, mode: mode)
                return ([], failed.isEmpty ? [] : ["\(failed.count) itens não puderam sair: \(failed.prefix(3).joined(separator: ", "))"])
            } catch { return ([], [error.localizedDescription]) }
        }
    }

    private func run(_ label: String, mode: Remover.Mode, emptied: String? = nil,
                     _ work: @escaping @Sendable () -> (done: [String], failed: [String])) {
        guard busy == nil else { return }
        busy = label
        Task {
            let result = await Task.detached(priority: .userInitiated, operation: work).value
            var bytes: Int64 = 0
            for path in result.done {
                if let n = root?.descend(path) { bytes += n.privateSize; leave(n); n.detach() }
                forget(path)
            }
            if let emptied, result.failed.isEmpty, let n = root?.descend(emptied) {
                bytes += n.privateSize
                leave(n)
                n.clear()
                forget(emptied)
            }
            disk = await Task.detached { DiskInfo.load() }.value ?? disk
            if let root { overview = SystemData.build(root: root, disk: disk, denied: denied, fullAccess: hasFullAccess) }
            revision += 1
            busy = nil
            let moved = !result.done.isEmpty || (emptied != nil && result.failed.isEmpty)
            var text = !moved ? "" : mode == .trash
                ? "\(bytes.gb) na Lixeira. O espaço só é liberado quando você a esvaziar."
                : "\(bytes.gb) apagados."
            if !result.failed.isEmpty {
                text += (text.isEmpty ? "" : " ") + "Não removido: " + result.failed.prefix(2).joined(separator: "; ")
                if result.failed.count > 2 { text += " e mais \(result.failed.count - 2)" }
            }
            notice = Notice(text: text, isError: !result.failed.isEmpty, showTrash: moved && mode == .trash)
        }
    }

    /// Se o mapa está dentro do que saiu, volta para a pasta de cima.
    private func leave(_ n: Node) {
        var c = current
        while let x = c { if x === n { current = n.parent ?? root; return }; c = x.parent }
    }

    private func forget(_ path: String) {
        items.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
    }

    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    func openTrash() { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }
    func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }

    func showOnMap(_ path: String) {
        guard let n = root?.descend(path) else { return }
        current = n.isDirectory && !n.children.isEmpty ? n : n.parent
        screen = .map
    }

    /// Totais por veredito. O sistema recebe o que o APFS cobra e não é de nenhum outro grupo.
    var totals: [(Verdict, Int64)] {
        guard let root else { return [] }
        var sum: [Verdict: Int64] = [:]
        func walk(_ n: Node) {
            sum[n.verdict, default: 0] += n.unlistedSize
            for c in n.children { walk(c) }
        }
        walk(root)
        let mine = (sum[.regenerable] ?? 0) + (sum[.review] ?? 0) + (sum[.yours] ?? 0)
        if let disk { sum[.system] = max(0, disk.capacity - disk.free - mine) }
        return Verdict.allCases.map { ($0, sum[$0] ?? 0) }
    }
}
