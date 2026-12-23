import StorageCore
import SwiftUI

struct MapScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let node = model.current {
            VStack(alignment: .leading, spacing: 14) {
                DiskStrip()
                breadcrumb(node)
                HStack(spacing: 16) {
                    TreemapView(node: node).frame(maxWidth: .infinity, maxHeight: .infinity)
                    list(node).frame(width: 270)
                }
            }
            .padding(20)
        }
    }

    private func breadcrumb(_ node: Node) -> some View {
        var chain: [Node] = []
        var n: Node? = node
        while let c = n { chain.insert(c, at: 0); n = c.parent }
        return HStack(spacing: 4) {
            Button { if let p = node.parent { model.current = p } } label: { Image(systemName: "chevron.up") }
                .disabled(node.parent == nil).help("Pasta de cima").accessibilityLabel("Pasta de cima")
                .keyboardShortcut(.upArrow, modifiers: .command)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(chain) { c in
                        if c.parent != nil { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                        Button(c.parent == nil ? "Disco" : c.name) { model.current = c }
                            .buttonStyle(.plain).fontWeight(c === node ? .semibold : .regular)
                    }
                }
            }
            Spacer()
            Text(node.size.gb).monospacedDigit().fontWeight(.semibold)
        }
    }

    private func list(_ node: Node) -> some View {
        List {
            ForEach(node.children.prefix(200)) { c in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(c.verdict.color).frame(width: 4, height: 24)
                    Text(c.name).lineLimit(1).truncationMode(.middle).help(c.name)
                    Spacer(minLength: 4)
                    Text(c.size.gb).monospacedDigit().foregroundStyle(.secondary)
                    if c.isDirectory { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                }
                .contentShape(Rectangle())
                .onTapGesture { if c.isDirectory, !c.children.isEmpty { model.current = c } }
                .contextMenu { NodeMenu(node: c) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(c.isDirectory ? .isButton : [])
            }
            if node.unlistedSize > 0 {
                LabeledContent("Itens menores", value: node.unlistedSize.gb).foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .id(model.revision)
    }
}

/// O disco inteiro em uma barra. Serve de legenda para o mapa.
struct DiskStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let disk = model.disk {
            let parts = model.totals.map { ($0.0.label, $0.0.color, $0.1) } + [("Livre", Color.free, disk.free)]
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(disk.free.gb) livres").font(.title2.weight(.semibold))
                    Text("de \(disk.capacity.gb)").foregroundStyle(.secondary)
                }
                GeometryReader { g in
                    let width = g.size.width - CGFloat(parts.count - 1) * 2
                    HStack(spacing: 2) {
                        ForEach(parts, id: \.0) { p in
                            Rectangle().fill(p.1).frame(width: max(2, width * CGFloat(p.2) / CGFloat(max(1, disk.capacity))))
                                .help("\(p.0): \(p.2.gb)")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .frame(height: 18)
                HStack(spacing: 18) {
                    ForEach(parts, id: \.0) { p in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(p.1).frame(width: 10, height: 10)
                            Text(p.0).foregroundStyle(.secondary)
                            Text(p.2.gb).monospacedDigit()
                        }
                        .fixedSize()
                    }
                }
                .font(.callout)
            }
        }
    }
}
