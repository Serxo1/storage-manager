import Darwin
import Foundation

public enum RemovalError: LocalizedError {
    case refused(String)
    public var errorDescription: String? { if case .refused(let why) = self { return why }; return nil }
}

/// Última barreira antes de remover qualquer coisa: vale mesmo que uma regra esteja errada.
public enum RemovalGuard {
    private static let standard: Set<String> = [
        "Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
    ]
    private static let protected: Set<String> = [
        "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers",
        "Library/Developer", "Library/Developer/Xcode", "Library/Preferences", "Library/Keychains", "Library/Mail",
        "Library/Messages", "Library/Mobile Documents", "Library/CloudStorage",
        ".ssh", ".gnupg", ".config", ".local", ".cache", ".Trash",
    ]
    private static let protectedTrees = [
        "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Preferences", ".ssh", ".gnupg", ".Trash",
    ]

    /// Devolve o motivo da recusa, ou nil se o item pode ser removido.
    /// `manual` é um pedido direto do usuário e libera pastas próprias na raiz da home, como ~/projetos.
    public static func refusal(path: String, home: String, manual: Bool = false) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if !path.hasPrefix("/") || parts.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return "Caminho inválido."
        }
        if path.hasPrefix("/Applications/") {
            return parts.count == 3 && path.hasSuffix(".app") ? nil : "Só apps inteiros podem sair de Aplicativos."
        }
        guard path.hasPrefix(home + "/") else { return "Fora da sua pasta de usuário." }
        let rel = String(path.dropFirst(home.count + 1))
        if standard.contains(rel) || protected.contains(rel) || protectedTrees.contains(where: { rel.hasPrefix($0 + "/") }) {
            return "Local protegido."
        }
        if !manual && !rel.contains("/") { return "Pasta principal do usuário." }
        return nil
    }

    private static let emptiable: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]

    public static func emptyRefusal(path: String, home: String) -> String? {
        if path.hasPrefix(home + "/"), emptiable.contains(String(path.dropFirst(home.count + 1))) { return nil }
        if path.hasPrefix("/Applications/") { return "Um app não pode ser esvaziado." }
        return refusal(path: path, home: home, manual: true)
    }
}

public enum Remover {
    public enum Mode: Sendable { case trash, permanent }

    /// Remove o item se ele ainda é exatamente o que foi analisado.
    public static func remove(path: String, identity: FileIdentity?, mode: Mode, manual: Bool = false,
                              home: String = NSHomeDirectory()) throws {
        if let why = RemovalGuard.refusal(path: path, home: home, manual: manual) { throw RemovalError.refused(why) }
        try verify(path, identity)
        try discard(path, mode)
    }

    /// Remove o conteúdo e mantém a pasta. Devolve os nomes que não puderam sair.
    public static func empty(path: String, identity: FileIdentity?, mode: Mode, home: String = NSHomeDirectory()) throws -> [String] {
        if let why = RemovalGuard.emptyRefusal(path: path, home: home) { throw RemovalError.refused(why) }
        try verify(path, identity)
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { throw RemovalError.refused("Não é uma pasta.") }
        var failed: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: path) {
            do { try discard(path + "/" + name, mode) } catch { failed.append(name) }
        }
        return failed
    }

    private static func verify(_ path: String, _ identity: FileIdentity?) throws {
        guard let identity, FileIdentity(path: path) == identity else {
            throw RemovalError.refused("O item mudou desde a análise. Analise de novo.")
        }
        // Um link simbólico no meio do caminho levaria a outro lugar.
        let parent = (path as NSString).deletingLastPathComponent
        guard let real = realpath(parent, nil) else { throw RemovalError.refused("O item não existe mais.") }
        defer { free(real) }
        guard String(cString: real) == parent else { throw RemovalError.refused("O caminho passa por um link simbólico.") }
        // Apagar uma pasta com um disco montado dentro apagaria o disco.
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        defer { free(mounts) }
        for i in 0..<Int(max(0, count)) {
            let point = withUnsafeBytes(of: mounts![i].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if point == path || point.hasPrefix(path + "/") { throw RemovalError.refused("Há um disco montado dentro desta pasta.") }
        }
    }

    private static func discard(_ path: String, _ mode: Mode) throws {
        let url = URL(fileURLWithPath: path)
        switch mode {
        case .trash: try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        case .permanent: try FileManager.default.removeItem(at: url)
        }
    }
}
