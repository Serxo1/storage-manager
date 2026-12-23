import StorageCore
import SwiftUI

struct Tile {
    let node: Node
    let rect: CGRect
    /// Pastas com espaço mostram os filhos dentro; as demais são um bloco único.
    let isGroup: Bool
    /// Soma dos arquivos pequenos demais para um bloco próprio.
    var rest: Int64?
    /// Partes de uma pasta fechada que têm cor diferente da dela.
    var mix: [(Verdict, Double)] = []
}

enum TileLayout {
    static func build(_ node: Node, in rect: CGRect) -> [Tile] {
        var out: [Tile] = []
        place(node, rect, 0, &out)
        return out
    }

    private static func mix(_ node: Node) -> [(Verdict, Double)] {
        guard node.isDirectory, node.size > 0 else { return [] }
        var sum: [Verdict: Int64] = [:]
        func walk(_ n: Node) {
            sum[n.verdict, default: 0] += n.unlistedSize
            for c in n.children { walk(c) }
        }
        walk(node)
        guard sum.keys.contains(where: { $0 != node.verdict }) else { return [] }
        return Verdict.allCases.compactMap { v in sum[v].map { (v, Double($0) / Double(node.size)) } }
    }

    private static func place(_ node: Node, _ rect: CGRect, _ depth: Int, _ out: inout [Tile]) {
        var kids = node.children.filter { $0.size > 0 }
        var rest = node.unlistedSize
        if kids.count > 120 { rest += kids[120...].reduce(0) { $0 + $1.size }; kids = Array(kids[..<120]) }
        var entries: [(Node?, Int64)] = kids.map { ($0, $0.size) }
        if rest > 0 { entries.append((nil, rest)); entries.sort { $0.1 > $1.1 } }
        for (entry, r) in zip(entries, Treemap.layout(entries.map { Double($0.1) }, in: rect)) where r.width > 3 && r.height > 3 {
            guard let c = entry.0 else { out.append(Tile(node: node, rect: r, isGroup: false, rest: rest)); continue }
            let roomy = depth < 2 ? r.width > 90 && r.height > 64 : r.width > 120 && r.height > 90
            if c.isDirectory, depth < 6, !c.children.isEmpty, roomy, !c.name.hasSuffix(".app") {
                out.append(Tile(node: c, rect: r, isGroup: true))
                place(c, CGRect(x: r.minX + 4, y: r.minY + 22, width: r.width - 8, height: r.height - 26), depth + 1, &out)
            } else {
                out.append(Tile(node: c, rect: r, isGroup: false, mix: mix(c)))
            }
        }
    }
}

struct TreemapView: View {
    @Environment(AppModel.self) private var model
    let node: Node
    @State private var tiles: [Tile] = []
    @State private var hover: Tile?
    @State private var point: CGPoint = .zero
    /// Fica com o último bloco sob o cursor enquanto o menu está aberto.
    @State private var target: Node?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in for t in tiles { draw(t, &ctx) } }
                if let h = hover {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(.primary, lineWidth: 2)
                        .frame(width: h.rect.width, height: h.rect.height)
                        .offset(x: h.rect.minX, y: h.rect.minY)
                        .allowsHitTesting(false)
                    tooltip(h, geo.size)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    point = p
                    hover = tiles.last { $0.rect.contains(p) }
                    target = hover.flatMap { $0.rest == nil ? $0.node : nil }
                case .ended: hover = nil
                }
            }
            .onTapGesture { p in
                guard let t = tiles.last(where: { $0.rect.contains(p) }), t.rest == nil, t.node.isDirectory, !t.node.children.isEmpty else { return }
                hover = nil
                model.current = t.node
            }
            .contextMenu { if let target { NodeMenu(node: target) } }
            .onChange(of: Key(id: node.id, size: geo.size, revision: model.revision), initial: true) {
                tiles = TileLayout.build(node, in: CGRect(origin: .zero, size: geo.size))
                hover = nil
                target = nil
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Mapa de \(node.parent == nil ? "todo o disco" : node.name). A lista ao lado traz os mesmos itens.")
    }

    private struct Key: Equatable { let id: ObjectIdentifier; let size: CGSize; let revision: Int }

    private func draw(_ t: Tile, _ ctx: inout GraphicsContext) {
        let r = t.rect.insetBy(dx: 1, dy: 1)
        let shape = Path(roundedRect: r, cornerRadius: min(4, r.width / 4, r.height / 4))
        if t.isGroup {
            ctx.fill(shape, with: .color(.primary.opacity(0.07)))
            label(t.node.name, t.node.size.gb, in: CGRect(x: r.minX + 6, y: r.minY + 3, width: r.width - 12, height: 16), .primary, &ctx, oneLine: true)
            return
        }
        ctx.fill(shape, with: .color(t.node.verdict.color.opacity(t.rest == nil ? 1 : 0.55)))
        if !t.mix.isEmpty, r.width > 12, r.height > 12 {
            var c = ctx
            c.clip(to: shape)
            var x = r.minX
            let h = min(8, r.height / 4)
            for (v, share) in t.mix {
                c.fill(Path(CGRect(x: x, y: r.maxY - h, width: r.width * share, height: h)), with: .color(v.color))
                x += r.width * share
            }
        }
        guard r.width > 54, r.height > 22, t.rest == nil || r.width > 90 else { return }
        label(t.rest == nil ? t.node.name : "Itens menores", (t.rest ?? t.node.size).gb,
              in: r.insetBy(dx: 6, dy: 4), t.rest == nil ? t.node.verdict.ink : .primary, &ctx, oneLine: r.height < 38)
    }

    private func label(_ name: String, _ size: String, in r: CGRect, _ ink: Color, _ ctx: inout GraphicsContext, oneLine: Bool) {
        var c = ctx
        c.clip(to: Path(r))
        let title = c.resolve(Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink))
        let value = c.resolve(Text(size).font(.system(size: 11)).foregroundStyle(ink))
        let limit = CGSize(width: r.width, height: 15)
        if !oneLine {
            c.draw(title, in: CGRect(origin: r.origin, size: limit))
            c.draw(value, in: CGRect(origin: CGPoint(x: r.minX, y: r.minY + 14), size: limit))
            return
        }
        let w = value.measure(in: limit).width
        let fits = r.width - w > 50
        c.draw(title, in: CGRect(x: r.minX, y: r.minY, width: fits ? r.width - w - 6 : r.width, height: 15))
        if fits { c.draw(value, at: CGPoint(x: r.maxX, y: r.minY), anchor: .topTrailing) }
    }

    private func tooltip(_ t: Tile, _ size: CGSize) -> some View {
        let left = point.x > size.width - 270, up = point.y > size.height - 100
        return VStack(alignment: .leading, spacing: 3) {
            Text(t.rest == nil ? t.node.name : "Itens menores em \(t.node.name.isEmpty ? "Disco" : t.node.name)").fontWeight(.semibold).lineLimit(2)
            Text((t.rest ?? t.node.size).gb).monospacedDigit()
            HStack(spacing: 5) {
                Circle().fill(t.node.verdict.color).frame(width: 8, height: 8)
                Text(t.mix.isEmpty ? t.node.verdict.label : "Conteúdo misto. Clique para abrir.").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(10)
        .frame(width: 240, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
        .offset(x: left ? max(0, point.x - 254) : point.x + 14, y: up ? max(0, point.y - 96) : point.y + 14)
        .allowsHitTesting(false)
    }
}

/// Menu do clique direito, igual no mapa e na lista.
struct NodeMenu: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        let refusal = model.refusal(node), noEmpty = model.emptyRefusal(node)
        Text("\(node.name), \(node.size.gb)")
        if node.isDirectory, !node.children.isEmpty { Button("Abrir no mapa") { model.current = node } }
        Button("Mostrar no Finder") { model.reveal(node.path) }
        Button("Copiar caminho") { model.copy(node.path) }
        Divider()
        if let refusal { Text(refusal) }
        Button("Mover para a Lixeira") { model.remove(node, mode: .trash) }.disabled(refusal != nil || model.busy != nil)
        if node.isDirectory {
            Button("Esvaziar pasta…") { model.pending = Pending(kind: .emptyNode(node)) }.disabled(noEmpty != nil || model.busy != nil)
        }
        Button("Apagar permanentemente…", role: .destructive) { model.pending = Pending(kind: .deleteNode(node)) }
            .disabled(refusal != nil || model.busy != nil)
    }
}
