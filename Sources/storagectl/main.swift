import Foundation
import StorageCore

let home = NSHomeDirectory()
let base = CommandLine.arguments.dropFirst().first ?? "/System/Volumes/Data"
func gb(_ b: Int64) -> String { String(format: "%6.2f GB", Double(b) / 1e9) }
guard let r = DiskScanner(base: base).run() else { fatalError("varredura falhou: \(base)") }
print("\(r.root.fileCount) arquivos, \(gb(r.root.size)), exclusivo \(gb(r.root.privateSize)), \(String(format: "%.1f", r.duration))s, sem acesso: \(r.deniedPaths.count)")
for c in r.root.children.prefix(12) { print(gb(c.size), gb(c.privateSize), c.name) }
if base == "/System/Volumes/Data" {
    let recs = Classifier(root: r.root).run()
    for cat in Kind.allCases {
        let list = recs.filter { $0.category == cat }
        print("\n## \(cat.rawValue): \(list.count) itens, \(gb(list.reduce(0) { $0 + $1.size }))")
        for i in list.prefix(12) { print(gb(i.size), gb(i.privateSize), i.safe ? "seguro " : "revisar", i.title, "|", i.reason) }
    }
    print("\n## system data")
    for i in SystemData.build(root: r.root, disk: DiskInfo.load(), denied: r.deniedPaths.count).items { print(gb(i.size), i.title) }
    let groups = Dictionary(grouping: r.deniedPaths) { $0.split(separator: "/").prefix(3).joined(separator: "/") }
    print("\n## sem acesso")
    for (k, v) in groups.sorted(by: { $0.value.count > $1.value.count }).prefix(12) { print(v.count, k) }
}
