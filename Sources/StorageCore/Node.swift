import Foundation

/// O que o usuário pode fazer com um item. É também o que define a cor no mapa.
public enum Verdict: String, CaseIterable, Sendable {
    case regenerable, review, yours, system
}

/// Arquivos cuja presença prova que uma pasta vizinha pode ser recriada.
public struct Markers: OptionSet, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let packageJSON = Markers(rawValue: 1 << 0)
    public static let cargoToml = Markers(rawValue: 1 << 1)
    public static let packageSwift = Markers(rawValue: 1 << 2)
    public static let podfile = Markers(rawValue: 1 << 3)
    public static let pyvenv = Markers(rawValue: 1 << 4)
    public static let pythonDeps = Markers(rawValue: 1 << 5)
    public static let gradle = Markers(rawValue: 1 << 6)

    static let byName: [String: Markers] = [
        "package.json": .packageJSON, "Cargo.toml": .cargoToml,
        "Package.swift": .packageSwift, "Podfile": .podfile,
        "pyvenv.cfg": .pyvenv, "requirements.txt": .pythonDeps,
        "pyproject.toml": .pythonDeps, "Pipfile": .pythonDeps,
        "build.gradle": .gradle, "build.gradle.kts": .gradle,
    ]
}

public final class Node: Identifiable, @unchecked Sendable {
    public let name: String
    public let isDirectory: Bool
    public private(set) weak var parent: Node?
    public internal(set) var children: [Node] = []
    /// Espaço alocado no disco.
    public internal(set) var size: Int64 = 0
    /// Parte que não é compartilhada com clones do APFS: o mínimo liberado ao apagar.
    public internal(set) var privateSize: Int64 = 0
    public internal(set) var fileCount: Int = 0
    /// Segundos desde 1970 da modificação mais recente de um arquivo na subárvore.
    public internal(set) var newestModified: Int64 = 0
    /// Como newestModified, mas só dos arquivos próprios e das subpastas pequenas sem nó.
    var ownModified: Int64 = 0
    public internal(set) var lastAccess: Int64 = 0
    public internal(set) var markers: Markers = []
    public internal(set) var verdict: Verdict = .system

    public init(name: String, isDirectory: Bool, parent: Node?) {
        self.name = name
        self.isDirectory = isDirectory
        self.parent = parent
    }

    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    /// Caminho visto pelo usuário. O nó raiz representa "/".
    public var path: String {
        var parts: [String] = []
        var n = self
        while let p = n.parent { parts.append(n.name); n = p }
        return "/" + parts.reversed().joined(separator: "/")
    }

    public func child(_ name: String) -> Node? { children.first { $0.name == name } }

    /// Desce por um caminho relativo ("Library/Caches").
    public func descend(_ relative: String) -> Node? {
        var n = self
        for part in relative.split(separator: "/") {
            guard let next = n.child(String(part)) else { return nil }
            n = next
        }
        return n
    }

    /// Tamanho que não está em nenhum filho listado (arquivos pequenos agrupados).
    public var unlistedSize: Int64 { max(0, size - children.reduce(0) { $0 + $1.size }) }

    /// Tira o nó da árvore e desconta o tamanho dos ancestrais.
    public func detach() {
        parent?.children.removeAll { $0 === self }
        parent?.subtract(size, privateSize, fileCount)
        parent = nil
    }

    public func clear() {
        subtract(size, privateSize, fileCount)
        children = []
    }

    private func subtract(_ s: Int64, _ p: Int64, _ f: Int) {
        var n: Node? = self
        while let c = n { c.size -= s; c.privateSize -= p; c.fileCount -= f; n = c.parent }
    }
}
