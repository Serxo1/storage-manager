import Foundation

public struct APFSVolume: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let role: String
    public let used: Int64
}

public struct DiskInfo: Sendable {
    public let capacity: Int64
    public let free: Int64
    public let volumes: [APFSVolume]
    public let snapshots: [String]

    public func used(_ role: String) -> Int64 {
        volumes.filter { $0.role == role }.reduce(0) { $0 + $1.used }
    }

    /// Lê o container APFS que guarda o volume de dados do usuário.
    public static func load() -> DiskInfo? {
        guard let data = run("/usr/sbin/diskutil", ["apfs", "list", "-plist"]),
              var info = parse(data) else { return nil }
        let listing = run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]).map { String(decoding: $0, as: UTF8.self) } ?? ""
        info = DiskInfo(capacity: info.capacity, free: info.free, volumes: info.volumes,
                        snapshots: listing.split(separator: "\n").map(String.init).filter { $0.hasPrefix("com.apple.") })
        return info
    }

    static func parse(_ data: Data) -> DiskInfo? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = plist["Containers"] as? [[String: Any]] else { return nil }
        func number(_ any: Any?) -> Int64 { (any as? NSNumber)?.int64Value ?? 0 }
        for c in containers {
            let volumes = (c["Volumes"] as? [[String: Any]] ?? []).map {
                APFSVolume(id: $0["DeviceIdentifier"] as? String ?? UUID().uuidString,
                           name: $0["Name"] as? String ?? "",
                           role: ($0["Roles"] as? [String])?.first ?? "",
                           used: number($0["CapacityInUse"]))
            }
            let roles = Set(volumes.map(\.role))
            if roles.contains("Data") && roles.contains("System") {
                return DiskInfo(capacity: number(c["CapacityCeiling"]), free: number(c["CapacityFree"]),
                                volumes: volumes, snapshots: [])
            }
        }
        return nil
    }

    private static func run(_ tool: String, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
}
