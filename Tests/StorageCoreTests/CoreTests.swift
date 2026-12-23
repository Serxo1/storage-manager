import CoreGraphics
import Foundation
import Testing
@testable import StorageCore

/// Pasta temporária com caminho real, já que /var é um link simbólico.
final class Sandbox {
    let path: String
    init() throws {
        let raw = NSTemporaryDirectory() + "sm-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: raw, withIntermediateDirectories: true)
        path = String(cString: realpath(raw, nil))
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    func file(_ rel: String, mb: Int = 0, daysOld: Double = 0) throws {
        let p = path + "/" + rel
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: mb == 0 ? 10 : mb * 1_000_000).write(to: URL(fileURLWithPath: p))
        let t = Date().timeIntervalSince1970 - daysOld * 86400
        utimes(p, [timeval(tv_sec: Int(t), tv_usec: 0), timeval(tv_sec: Int(t), tv_usec: 0)])
    }
    func scan() throws -> ScanResult { try #require(DiskScanner(base: path).run()) }
}

@Test func scannerCountsHardlinksOnceAndSkipsSymlinks() throws {
    let s = try Sandbox()
    try s.file("a/big.bin", mb: 3)
    try s.file("b/ação.txt")
    #expect(link(s.path + "/a/big.bin", s.path + "/a/same.bin") == 0)
    #expect(symlink("/Applications", s.path + "/apps") == 0)
    let r = try s.scan()
    #expect(r.root.size >= 3_000_000 && r.root.size < 3_200_000)
    #expect(r.root.child("a")?.children.count == 1)
    #expect(r.root.child("apps") == nil)
    #expect(r.root.fileCount == 4)
}

@Test func scannerReportsSharedCloneSpace() throws {
    let s = try Sandbox()
    try s.file("one.bin", mb: 4)
    try #require(clonefile(s.path + "/one.bin", s.path + "/two.bin", 0) == 0)
    let r = try s.scan()
    #expect(r.root.size >= 8_000_000)
    #expect(r.root.privateSize < 1_000_000)
}

@Test func artifactsNeedEvidence() {
    let withProof = Node(name: "app", isDirectory: true, parent: nil)
    withProof.markers = [.packageJSON]
    let modules = Node(name: "node_modules", isDirectory: true, parent: withProof)
    #expect(Classifier.rebuild(modules, in: withProof) != nil)
    let without = Node(name: "x", isDirectory: true, parent: nil)
    #expect(Classifier.rebuild(modules, in: without) == nil)
    #expect(Classifier.rebuild(Node(name: "target", isDirectory: true, parent: nil), in: withProof) == nil)
}

/// A árvore da varredura começa em "/", então a home é recriada abaixo dela.
private func recommendations(_ s: Sandbox, opened: @escaping (String) -> Date? = { _ in nil }) throws -> [Recommendation] {
    let r = try s.scan()
    return Classifier(root: r.root, home: "/Users/eu", lastOpened: opened).run()
}

@Test func classifierSeparatesActiveAndIdleProjects() throws {
    let s = try Sandbox()
    try s.file("Users/eu/dev/velho/package.json", daysOld: 200)
    try s.file("Users/eu/dev/velho/node_modules/x/lib.bin", mb: 25)
    try s.file("Users/eu/dev/novo/package.json")
    try s.file("Users/eu/dev/novo/node_modules/x/lib.bin", mb: 25)
    try s.file("Users/eu/dev/sem/node_modules/x/lib.bin", mb: 25)
    let recs = try recommendations(s)
    #expect(recs.first { $0.title == "velho/node_modules" }?.safe == true)
    #expect(recs.first { $0.title == "novo/node_modules" }?.safe == false)
    #expect(!recs.contains { $0.path.contains("/sem/") })
}

@Test func recentOpenPreventsStaleSuggestion() throws {
    let s = try Sandbox()
    try s.file("Users/eu/Movies/filme.mov", mb: 101, daysOld: 400)
    #expect(try recommendations(s).contains { $0.category == .stale })
    #expect(try !recommendations(s, opened: { _ in Date() }).contains { $0.category == .stale })
}

@Test(arguments: ["/", "/System/x", "/Users/eu", "/Users/eu/Documents", "/Users/eu/Library/Caches", "/Users/eu/.ssh/id",
                  "/Users/eu/dev/../.ssh", "/Users/eu/dev//x", "/Users/euzinho/dev/x", "/Users/eu/Library/Keychains/a",
                  "/Applications/A.app/Contents", "relativo/x"])
func guardRefuses(_ path: String) { #expect(RemovalGuard.refusal(path: path, home: "/Users/eu") != nil) }

@Test func guardAllows() {
    for p in ["/Users/eu/dev/x/node_modules", "/Users/eu/Library/Caches/pip", "/Applications/A.app"] {
        #expect(RemovalGuard.refusal(path: p, home: "/Users/eu") == nil)
    }
}

@Test func replacedItemIsNotTrashed() throws {
    let s = try Sandbox()
    try s.file("dev/x/velho.bin")
    let p = s.path + "/dev/x/velho.bin"
    let rec = Recommendation(path: p, title: "", reason: "", category: .stale, safe: false, size: 1, privateSize: 1,
                             lastUsed: nil, action: .trash, identity: FileIdentity(path: p))
    try FileManager.default.moveItem(atPath: p, toPath: p + ".orig")
    try s.file("dev/x/velho.bin")
    #expect(throws: RemovalError.self) { try Remover.remove(path: p, identity: rec.identity, mode: .permanent, home: s.path) }
    #expect(FileManager.default.fileExists(atPath: p))
}

@Test func treemapFillsAreaWithoutOverlap() {
    let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
    let rects = Treemap.layout([60, 60, 40, 30, 20, 20, 10, 0], in: bounds)
    #expect(rects.count == 8)
    #expect(abs(rects.reduce(0) { $0 + $1.width * $1.height } - 240_000) < 1)
    for (i, a) in rects.enumerated() {
        #expect(a.isEmpty || bounds.insetBy(dx: -0.01, dy: -0.01).contains(a))
        for b in rects[(i + 1)...] {
            let o = a.intersection(b)
            #expect(o.isNull || o.width * o.height < 0.01)
        }
    }
}

@Test func permanentDeleteRemovesOnlyTheTarget() throws {
    let s = try Sandbox()
    try s.file("dev/x/a.bin"); try s.file("dev/keep.txt"); try s.file("fora/alvo.txt")
    #expect(symlink(s.path + "/fora", s.path + "/dev/x/link") == 0)
    let p = s.path + "/dev/x"
    try Remover.remove(path: p, identity: FileIdentity(path: p), mode: .permanent, home: s.path)
    let fm = FileManager.default
    #expect(!fm.fileExists(atPath: p))
    #expect(fm.fileExists(atPath: s.path + "/dev/keep.txt") && fm.fileExists(atPath: s.path + "/fora/alvo.txt"))
}

@Test func emptyKeepsFolderAndRemovesHiddenFiles() throws {
    let s = try Sandbox()
    try s.file("Downloads/a.bin"); try s.file("Downloads/.oculto"); try s.file("Downloads/sub/b.bin")
    let p = s.path + "/Downloads"
    #expect(try Remover.empty(path: p, identity: FileIdentity(path: p), mode: .permanent, home: s.path) == [])
    #expect(try FileManager.default.contentsOfDirectory(atPath: p).isEmpty)
}

@Test func removalRefusesSymlinkedParent() throws {
    let s = try Sandbox()
    try s.file("real/sub/a.bin")
    #expect(symlink(s.path + "/real", s.path + "/atalho") == 0)
    let p = s.path + "/atalho/sub"
    #expect(throws: RemovalError.self) { try Remover.remove(path: p, identity: FileIdentity(path: p), mode: .permanent, home: s.path) }
    #expect(FileManager.default.fileExists(atPath: s.path + "/real/sub/a.bin"))
}

@Test func manualRequestsStillRespectProtectedPlaces() {
    let home = "/Users/eu"
    #expect(RemovalGuard.refusal(path: "/Users/eu/projetos", home: home, manual: true) == nil)
    #expect(RemovalGuard.emptyRefusal(path: "/Users/eu/Downloads", home: home) == nil)
    for p in ["/Users/eu/Library", "/Users/eu/Downloads", "/Users/eu/.ssh", "/Library/x", "/Users/eu/Library/Mail/V10"] {
        #expect(RemovalGuard.refusal(path: p, home: home, manual: true) != nil)
    }
    for p in ["/Users/eu", "/Users/eu/Library", "/Users/eu/Library/Caches", "/Users/eu/.ssh", "/Applications/A.app"] {
        #expect(RemovalGuard.emptyRefusal(path: p, home: home) != nil)
    }
}

@Test func detachUpdatesAncestors() throws {
    let s = try Sandbox()
    try s.file("a/b/big.bin", mb: 3); try s.file("a/c.bin", mb: 2)
    let root = try s.scan().root
    let before = root.size, b = try #require(root.descend("a/b"))
    let size = b.size
    b.detach()
    #expect(root.size == before - size && root.descend("a/b") == nil)
}

/// Usa a Lixeira real, então só roda quando pedido: SM_TRASH_TEST=1 swift test
@Test(.enabled(if: ProcessInfo.processInfo.environment["SM_TRASH_TEST"] == "1"))
func trashMovesItemToRealTrash() throws {
    let s = try Sandbox()
    let name = "storage-manager-teste-" + UUID().uuidString
    try s.file("dev/\(name)/a.txt")
    let p = s.path + "/dev/" + name
    try Remover.remove(path: p, identity: FileIdentity(path: p), mode: .trash, home: s.path)
    #expect(!FileManager.default.fileExists(atPath: p))
    let trashed = NSHomeDirectory() + "/.Trash/" + name
    #expect(FileManager.default.fileExists(atPath: trashed + "/a.txt"))
    try FileManager.default.removeItem(atPath: trashed)
}
