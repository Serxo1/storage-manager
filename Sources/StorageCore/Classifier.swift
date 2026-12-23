import CoreServices
import Darwin
import Foundation

public enum Kind: String, CaseIterable, Sendable, Identifiable {
    case regenerable, stale, global
    public var id: String { rawValue }
}

public struct FileIdentity: Equatable, Sendable {
    public let device: Int32
    public let inode: UInt64
    public init?(path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        device = st.st_dev
        inode = st.st_ino
    }
}

public enum Action: Equatable, Sendable {
    case trash
    /// Itens que têm uma ferramenta própria para remover com segurança.
    case command(String)
    case openTrash
}

public struct Recommendation: Identifiable, Sendable {
    public let path: String
    public let title: String
    public let reason: String
    public let category: Kind
    /// Volta sozinho e não está em uso recente.
    public let safe: Bool
    public let size: Int64
    public let privateSize: Int64
    public let lastUsed: Date?
    public let action: Action
    public let identity: FileIdentity?
    public var id: String { path }
}

public final class Classifier {
    private let root: Node
    private let home: String
    private let now: Date
    private let lastOpened: (String) -> Date?
    private var out: [Recommendation] = []
    private let minimum: Int64 = 20_000_000
    private let staleDays = 180.0

    public init(root: Node, home: String = NSHomeDirectory(), now: Date = Date(),
                lastOpened: @escaping (String) -> Date? = Classifier.spotlightDate) {
        self.root = root
        self.home = home
        self.now = now
        self.lastOpened = lastOpened
    }

    public func run() -> [Recommendation] {
        out = []
        paintDefaults()
        caches()
        appCaches()
        globals()
        artifacts()
        staleFiles()
        apps()
        trash()
        return out.sorted { $0.size > $1.size }
    }

    // MARK: Regras

    private var homeNode: Node? { root.descend(home) }

    private func paintDefaults() {
        paint(root, .system)
        if let apps = root.child("Applications") { paint(apps, .yours) }
        guard let h = homeNode else { return }
        for c in h.children where !c.name.hasPrefix(".") && c.name != "Library" { paint(c, .yours) }
    }

    /// Caches em locais conhecidos: (caminho na home, título, motivo, seguro).
    private static let knownCaches: [(String, String, String, Bool)] = [
        (".npm/_cacache", "Cache do npm", "O npm baixa de novo quando precisar.", true),
        (".npm/_npx", "Cache do npx", "Baixados de novo no próximo uso. Ferramentas abertas agora, como servidores MCP, podem parar.", false),
        (".pnpm-store", "Store do pnpm", "O pnpm baixa de novo no próximo install.", true),
        ("Library/pnpm/store", "Store do pnpm", "O pnpm baixa de novo no próximo install.", true),
        (".bun/install/cache", "Cache do Bun", "O Bun baixa de novo no próximo install.", true),
        (".cargo/registry", "Registro do Cargo", "O Cargo baixa as dependências de novo no próximo build.", true),
        (".cargo/git", "Dependências git do Cargo", "O Cargo clona de novo no próximo build.", true),
        (".gradle/caches", "Cache do Gradle", "O Gradle baixa de novo no próximo build.", true),
        ("go/pkg/mod", "Módulos do Go", "O Go baixa de novo no próximo build.", true),
        (".nuget/packages", "Pacotes NuGet", "O .NET restaura no próximo build.", true),
        (".m2/repository", "Repositório Maven", "O Maven baixa de novo, exceto artefatos que só existam localmente.", false),
        (".cocoapods/repos", "Índice do CocoaPods", "Recriado no próximo pod install.", true),
        (".electron-gyp", "Cabeçalhos do Electron", "Baixados de novo ao compilar módulos nativos.", true),
        ("Library/Developer/Xcode/DerivedData", "DerivedData do Xcode", "O Xcode recompila; o próximo build será mais lento.", true),
        ("Library/Developer/Xcode/iOS DeviceSupport", "Suporte a iPhones no Xcode", "Copiado de novo ao conectar o aparelho.", true),
        ("Library/Developer/Xcode/Archives", "Archives do Xcode", "Não volta sozinho: guarda builds enviados e símbolos de crash.", false),
        ("Library/Developer/CoreSimulator/Caches", "Cache dos simuladores", "O Xcode recria ao abrir um simulador.", true),
        ("Library/Logs", "Logs de apps", "Só servem para diagnosticar problemas passados.", true),
        (".ollama/models", "Modelos do Ollama", "Podem ser baixados de novo, mas são downloads grandes.", false),
    ]

    private func caches() {
        guard let h = homeNode else { return }
        for (path, title, reason, safe) in Self.knownCaches {
            if let n = h.descend(path) { add(n, title, reason, .regenerable, safe: safe) }
        }
        for n in h.descend("Library/Caches")?.children ?? [] where n.isDirectory && !n.name.hasPrefix("com.apple.") {
            add(n, "Cache: \(n.name)", "O app recria quando precisar. Feche o app antes de mover.", .regenerable, safe: true)
        }
        for n in h.descend(".cache")?.children ?? [] where n.isDirectory {
            let models = ["huggingface", "torch", "whisper", "lm-studio"].contains(n.name)
            add(n, "Cache: \(n.name)",
                models ? "Modelos baixados. Voltam com um novo download, que pode ser grande."
                       : "A ferramenta recria quando precisar.",
                .regenerable, safe: !models)
        }
    }

    private static let webCaches: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs", "DawnGraphiteCache", "DawnWebGPUCache",
    ]

    /// Caches do Chromium dentro de Application Support e caches de apps em sandbox.
    private func appCaches() {
        guard let h = homeNode else { return }
        func search(_ n: Node, app: String, depth: Int) {
            for c in n.children where c.isDirectory {
                if Self.webCaches.contains(c.name) || (c.name == "CacheStorage" && n.name == "Service Worker") {
                    add(c, "Cache: \(app)", "Cache interno (\(c.name)). Feche o app antes de mover.", .regenerable, safe: true)
                } else if depth > 0 { search(c, app: app, depth: depth - 1) }
            }
        }
        for app in h.descend("Library/Application Support")?.children ?? [] where app.isDirectory {
            search(app, app: app.name, depth: 4)
        }
        for box in h.descend("Library/Containers")?.children ?? [] where !box.name.hasPrefix("com.apple.") {
            if let c = box.descend("Data/Library/Caches") {
                add(c, "Cache: \(box.name)", "Cache do app em sandbox. Feche o app antes de mover.", .regenerable, safe: true)
            }
        }
    }

    /// Ferramentas instaladas para o usuário inteiro, compartilhadas entre projetos.
    private func globals() {
        guard let h = homeNode else { return }
        let shared = "Instalação global, usada por todos os projetos. "
        for n in h.descend(".rustup/toolchains")?.children ?? [] {
            add(n, "Rust \(n.name)", shared + "Remova só se nenhum projeto usar esta versão.", .global, action: .command("rustup toolchain uninstall \(quote(n.name))"))
        }
        for n in h.descend(".nvm/versions/node")?.children ?? [] {
            add(n, "Node \(n.name)", shared + "Remova só se nenhum projeto usar esta versão.", .global, action: .command("nvm uninstall \(quote(n.name))"))
        }
        for n in h.descend(".pyenv/versions")?.children ?? [] {
            add(n, "Python \(n.name)", shared + "Remova só se nenhum projeto usar esta versão.", .global, action: .command("pyenv uninstall \(quote(n.name))"))
        }
        npmGlobals(h.descend(".npm-global/lib/node_modules"), shared)
        npmGlobals(root.descend("opt/homebrew/lib/node_modules"), shared)
        for n in root.descend("opt/homebrew/Cellar")?.children ?? [] {
            add(n, "Homebrew: \(n.name)", shared + "O brew avisa se outro pacote depender dele.", .global, action: .command("brew uninstall \(quote(n.name))"))
        }
        let single: [(Node?, String, String, String)] = [
            (h.descend("Library/Containers/com.docker.docker"), "Docker", "Imagens, containers e volumes. O comando preserva os volumes.", "docker system prune -a"),
            (h.descend("Library/Developer/CoreSimulator/Devices"), "Simuladores do iOS", "O comando apaga só simuladores sem runtime instalado.", "xcrun simctl delete unavailable"),
            (h.descend("Library/Android/sdk"), "Android SDK", shared + "Liste os pacotes e remova os que não usa.", "sdkmanager --list_installed"),
        ]
        for (n, title, reason, cmd) in single {
            if let n { add(n, title, reason, .global, action: .command(cmd)) }
        }
    }

    private func npmGlobals(_ folder: Node?, _ shared: String) {
        for n in folder?.children ?? [] where n.isDirectory {
            for p in n.name.hasPrefix("@") ? n.children : [n] {
                let name = n.name.hasPrefix("@") ? "\(n.name)/\(p.name)" : p.name
                if name == "npm" { continue }
                add(p, "npm global: \(name)", shared + "Reinstale com npm install -g.", .global, action: .command("npm uninstall -g \(quote(name))"))
            }
        }
    }

    /// Builds e dependências dentro de projetos, só com o arquivo que prova como recriá-los.
    private func artifacts() {
        guard let h = homeNode else { return }
        for c in h.children where c.isDirectory && !c.name.hasPrefix(".") && c.name != "Library" { walkProjects(c) }
    }

    private func walkProjects(_ n: Node) {
        var found: [(Node, String)] = []
        for c in n.children where c.isDirectory {
            if let how = Self.rebuild(c, in: n) { found.append((c, how)) } else if c.name != ".git" { walkProjects(c) }
        }
        guard !found.isEmpty else { return }
        let skip = Set(found.map { $0.0.id })
        let edited = max(n.newestOwn(excluding: skip), 0)
        let date = edited > 0 ? Date(timeIntervalSince1970: TimeInterval(edited)) : nil
        for (c, how) in found {
            let days = date.map { now.timeIntervalSince($0) / 86400 } ?? 0
            let active = days < 14
            add(c, "\(n.name)/\(c.name)",
                how + (active ? " Projeto editado nos últimos 14 dias." : " Projeto parado há \(Self.age(days))."),
                .regenerable, safe: !active, lastUsed: date)
        }
    }

    static func rebuild(_ c: Node, in parent: Node) -> String? {
        let m = parent.markers
        switch c.name {
        case "node_modules" where m.contains(.packageJSON): return "Volta com npm, pnpm ou yarn install."
        case ".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".angular", ".expo":
            return m.contains(.packageJSON) ? "Volta no próximo build." : nil
        case "target" where m.contains(.cargoToml): return "Volta com cargo build."
        case ".build" where m.contains(.packageSwift): return "Volta com swift build."
        case "Pods" where m.contains(.podfile): return "Volta com pod install."
        case ".venv", "venv":
            return c.markers.contains(.pyvenv) && m.contains(.pythonDeps) ? "Recrie o ambiente com as dependências do projeto." : nil
        case "build", ".gradle": return m.contains(.gradle) ? "Volta com gradle build." : nil
        default: return nil
        }
    }

    private static let packages: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "logicx", "xcarchive", "sparsebundle", "git",
    ]

    /// Arquivos grandes do usuário que ninguém abre há muito tempo, e instaladores esquecidos.
    private func staleFiles() {
        guard let h = homeNode else { return }
        func walk(_ n: Node) {
            for c in n.children {
                if c.isDirectory {
                    let ext = (c.name as NSString).pathExtension.lowercased()
                    if Self.packages.contains(ext) || c.verdict == .regenerable || c.name == ".git" { continue }
                    walk(c)
                    continue
                }
                let ext = (c.name as NSString).pathExtension.lowercased()
                let installer = ["dmg", "pkg", "xip", "iso"].contains(ext)
                guard c.size >= (installer ? minimum : 100_000_000) else { continue }
                // O sinal mais recente vence, para nunca exagerar o tempo parado.
                var last = max(c.newestModified, c.lastAccess)
                let limit = installer ? 30.0 : staleDays
                if now.timeIntervalSince1970 - Double(last) < limit * 86400 { continue }
                if let opened = lastOpened(c.path) { last = max(last, Int64(opened.timeIntervalSince1970)) }
                let days = (now.timeIntervalSince1970 - Double(last)) / 86400
                guard days >= limit else { continue }
                add(c, c.name, installer ? "Instalador sem uso há \(Self.age(days))." : "Arquivo grande sem uso há \(Self.age(days)). Não volta sozinho.",
                    .stale, lastUsed: Date(timeIntervalSince1970: TimeInterval(last)))
            }
        }
        for c in h.children where c.isDirectory && !c.name.hasPrefix(".") && c.name != "Library" { walk(c) }
    }

    private func apps() {
        for folder in [root.child("Applications"), homeNode?.child("Applications")].compactMap({ $0 }) {
            for a in folder.children where a.name.hasSuffix(".app") && a.size >= minimum {
                let path = a.path
                if Bundle(path: path)?.bundleIdentifier?.hasPrefix("com.apple.") ?? true { continue }
                // Sem registro de uso não há como afirmar que o app está parado.
                guard let used = lastOpened(path) else { continue }
                let days = now.timeIntervalSince(used) / 86400
                guard days >= staleDays else { continue }
                add(a, String(a.name.dropLast(4)), "App sem abrir há \(Self.age(days)). Os dados dele em Library continuam no disco.",
                    .stale, lastUsed: used)
            }
        }
    }

    private func trash() {
        if let n = homeNode?.child(".Trash") {
            add(n, "Lixeira", "Já foi descartado, mas só libera espaço quando você esvaziar.", .regenerable, action: .openTrash)
        }
    }

    // MARK: Apoio

    private func add(_ n: Node, _ title: String, _ reason: String, _ category: Kind, safe: Bool = false,
                     lastUsed: Date? = nil, action: Action = .trash) {
        guard n.size >= minimum else { return }
        let path = n.path
        if action == .trash, RemovalGuard.refusal(path: path, home: home) != nil { return }
        paint(n, category == .regenerable && safe ? .regenerable : .review)
        out.append(Recommendation(path: path, title: title, reason: reason, category: category, safe: safe,
                                  size: n.size, privateSize: n.privateSize, lastUsed: lastUsed, action: action,
                                  identity: FileIdentity(path: path)))
    }

    private func paint(_ n: Node, _ v: Verdict) {
        n.verdict = v
        for c in n.children { paint(c, v) }
    }

    private func quote(_ s: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@/._+-")
        return s.unicodeScalars.allSatisfy(plain.contains) ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func age(_ days: Double) -> String {
        if days < 60 { return "\(Int(days)) dias" }
        if days < 730 { return "\(Int(days / 30.4)) meses" }
        return "\(Int(days / 365.25)) anos"
    }

    public static func spotlightDate(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

extension Node {
    /// Edição mais recente ignorando as pastas geradas, que mudam sozinhas.
    func newestOwn(excluding: Set<ObjectIdentifier>) -> Int64 {
        var newest = ownModified
        for c in children where !excluding.contains(c.id) { newest = max(newest, c.newestModified) }
        return newest
    }
}
