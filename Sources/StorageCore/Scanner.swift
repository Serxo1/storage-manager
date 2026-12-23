import Darwin
import Foundation

public struct ScanProgress: Sendable {
    public var files = 0
    public var bytes: Int64 = 0
    public var current = ""
    public init() {}
}

public struct ScanResult: @unchecked Sendable {
    public let root: Node
    public let deniedPaths: [String]
    public let duration: TimeInterval
}

/// Varredura somente leitura baseada em getattrlistbulk, que devolve os
/// metadados de muitos arquivos por chamada, sem um stat para cada um.
public final class DiskScanner: @unchecked Sendable {
    private let base: String
    private let fileThreshold: Int64
    private let folderThreshold: Int64
    private let threads: Int

    private let queue = NSCondition()
    private var stack: [(Node, String)] = []
    private var active = 0

    private let lock = NSLock()
    private var progress = ScanProgress()
    private var hardlinks = Set<UInt64>()
    private var denied: [String] = []
    private var cancelled = false
    private var device: dev_t = 0

    /// Arquivos e pastas abaixo dos limites são somados ao pai, sem nó próprio,
    /// para a memória ficar baixa mesmo com milhões de arquivos.
    public init(base: String = "/System/Volumes/Data", fileThreshold: Int64 = 1 << 20,
                folderThreshold: Int64 = 1 << 19, threads: Int? = nil) {
        self.base = base
        self.fileThreshold = fileThreshold
        self.folderThreshold = folderThreshold
        self.threads = threads ?? max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2))
    }

    public func snapshot() -> ScanProgress { lock.withLock { progress } }

    public func cancel() {
        lock.withLock { cancelled = true }
        queue.lock(); queue.broadcast(); queue.unlock()
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    /// Bloqueia até terminar. Devolve nil se foi cancelada ou se a raiz não existe.
    public func run() -> ScanResult? {
        let start = Date()
        // Nunca baixar arquivos que só existem no iCloud.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        var st = stat()
        guard lstat(base, &st) == 0 else { return nil }
        device = st.st_dev

        let root = Node(name: "", isDirectory: true, parent: nil)
        stack = [(root, base)]
        let group = DispatchGroup()
        for _ in 0..<threads {
            group.enter()
            let t = Thread { [self] in worker(); group.leave() }
            t.stackSize = 1 << 20
            t.qualityOfService = .userInitiated
            t.start()
        }
        group.wait()
        if isCancelled { return nil }
        finish(root)
        return ScanResult(root: root, deniedPaths: denied.sorted(), duration: Date().timeIntervalSince(start))
    }

    private func worker() {
        let bufferSize = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            queue.lock()
            while stack.isEmpty && active > 0 && !isCancelled { queue.wait() }
            guard !isCancelled, let (node, path) = stack.popLast() else {
                queue.broadcast(); queue.unlock(); return
            }
            active += 1
            queue.unlock()

            let found = autoreleasepool { read(node, path, buffer, bufferSize) }

            queue.lock()
            stack.append(contentsOf: found)
            active -= 1
            queue.broadcast()
            queue.unlock()
        }
    }

    private func read(_ node: Node, _ path: String, _ buffer: UnsafeMutableRawPointer, _ size: Int) -> [(Node, String)] {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == EPERM || errno == EACCES {
                let shown = String(path.dropFirst(base.count))
                lock.withLock { denied.append(shown) }
            }
            return []
        }
        defer { close(fd) }

        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.commonattr = attrgroup_t(0x8000_0000) | 0x2000_0000 // RETURNED_ATTRS, ERROR
            | attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME
                          | ATTR_CMN_ACCTIME | ATTR_CMN_FILEID)
        want.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        want.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE)
        want.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)

        var subdirs: [(Node, String)] = []
        var files = 0
        var bytes: Int64 = 0

        while true {
            let n = getattrlistbulk(fd, &want, buffer, size,
                                    UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if n <= 0 { break }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<n {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                defer { entry += length }
                var p = entry + 4
                let got = p.loadUnaligned(as: attribute_set_t.self)
                p += MemoryLayout<attribute_set_t>.size

                func take<T>(_ type: T.Type) -> T {
                    defer { p += MemoryLayout<T>.size }
                    return p.loadUnaligned(as: T.self)
                }
                func has(_ mask: Int32) -> Bool { got.commonattr & attrgroup_t(mask) != 0 }

                if got.commonattr & 0x2000_0000 != 0, take(UInt32.self) != 0 { continue }
                guard has(ATTR_CMN_NAME) else { continue }
                let nameBase = p
                let ref = take(attrreference_t.self)
                let name = String(cString: (nameBase + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                let dev = has(ATTR_CMN_DEVID) ? take(dev_t.self) : device
                let type = has(ATTR_CMN_OBJTYPE) ? take(UInt32.self) : 0
                let mod = has(ATTR_CMN_MODTIME) ? take(timespec.self).tv_sec : 0
                let acc = has(ATTR_CMN_ACCTIME) ? take(timespec.self).tv_sec : 0
                let fileID = has(ATTR_CMN_FILEID) ? take(UInt64.self) : 0

                if type == 2 { // VDIR
                    let mount = got.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 ? take(UInt32.self) : 0
                    if dev != device || mount & 1 != 0 { continue }
                    let child = Node(name: name, isDirectory: true, parent: node)
                    node.children.append(child)
                    subdirs.append((child, path + "/" + name))
                    continue
                }

                let links = got.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 ? take(UInt32.self) : 1
                let alloc = got.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 ? take(Int64.self) : 0
                let priv = got.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0 ? take(Int64.self) : alloc

                files += 1
                if let marker = Markers.byName[name] { node.markers.insert(marker) }
                node.newestModified = max(node.newestModified, Int64(mod))
                // Um arquivo com vários hard links ocupa espaço uma vez só.
                if links > 1, !lock.withLock({ hardlinks.insert(fileID).inserted }) { continue }

                let freed = links > 1 ? 0 : min(max(priv, 0), alloc)
                bytes += alloc
                node.size += alloc
                node.privateSize += freed
                if alloc >= fileThreshold {
                    let child = Node(name: name, isDirectory: false, parent: node)
                    child.size = alloc
                    child.privateSize = freed
                    child.fileCount = 1
                    child.newestModified = Int64(mod)
                    child.lastAccess = Int64(acc)
                    node.children.append(child)
                }
            }
        }
        node.fileCount = files
        lock.withLock {
            progress.files += files
            progress.bytes += bytes
            progress.current = String(path.dropFirst(base.count))
        }
        return subdirs
    }

    /// Soma as subárvores nos pais, descarta pastas pequenas e ordena por tamanho.
    private func finish(_ node: Node) {
        node.ownModified = node.newestModified
        for child in node.children where child.isDirectory {
            finish(child)
            node.size += child.size
            node.privateSize += child.privateSize
            node.fileCount += child.fileCount
            node.newestModified = max(node.newestModified, child.newestModified)
            if child.size < folderThreshold { node.ownModified = max(node.ownModified, child.newestModified) }
        }
        node.children.removeAll { $0.isDirectory && $0.size < folderThreshold }
        node.children.sort { $0.size > $1.size }
    }
}
