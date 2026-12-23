import CoreGraphics

public enum Treemap {
    /// Squarified treemap. `values` deve vir em ordem decrescente.
    public static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { $0 * scale }
        var out: [CGRect] = []
        out.reserveCapacity(values.count)
        var free = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(free.width, free.height))
            guard side > 0, areas[i] > 0 else { out.append(.zero); i += 1; continue }
            var end = i + 1
            var sum = areas[i]
            var worst = ratio(areas[i], areas[i], sum, side)
            while end < areas.count, areas[end] > 0 {
                let next = ratio(areas[i], areas[end], sum + areas[end], side)
                if next > worst { break }
                worst = next
                sum += areas[end]
                end += 1
            }
            let thick = CGFloat(sum / side)
            var offset: CGFloat = 0
            for a in areas[i..<end] {
                let len = CGFloat(a) / thick
                out.append(free.width >= free.height
                    ? CGRect(x: free.minX, y: free.minY + offset, width: thick, height: len)
                    : CGRect(x: free.minX + offset, y: free.minY, width: len, height: thick))
                offset += len
            }
            if free.width >= free.height {
                free = CGRect(x: free.minX + thick, y: free.minY, width: max(0, free.width - thick), height: free.height)
            } else {
                free = CGRect(x: free.minX, y: free.minY + thick, width: free.width, height: max(0, free.height - thick))
            }
            i = end
        }
        return out
    }

    private static func ratio(_ biggest: Double, _ smallest: Double, _ sum: Double, _ side: Double) -> Double {
        let s2 = sum * sum, w2 = side * side
        return max(w2 * biggest / s2, s2 / (w2 * smallest))
    }
}
