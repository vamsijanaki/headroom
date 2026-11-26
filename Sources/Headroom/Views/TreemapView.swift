import SwiftUI

struct TreemapTile: Identifiable {
    var id: String
    var label: String
    var value: Double
    var color: Color
    var symbol: String?
}

/// Squarified treemap (Bruls, Huizing, van Wijk). Tiles are laid out to keep aspect ratios close to 1.
enum Treemap {
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { $0 * scale }
        var result = Array(repeating: CGRect.zero, count: values.count)
        var remaining = rect
        var row: [Int] = []
        var i = 0

        func worst(_ row: [Int], _ side: Double) -> Double {
            let s = row.reduce(0) { $0 + areas[$1] }
            guard s > 0 else { return .infinity }
            let mx = row.map { areas[$0] }.max()!, mn = row.map { areas[$0] }.min()!
            return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
        }
        func place(_ row: [Int]) {
            let s = row.reduce(0) { $0 + areas[$1] }
            if remaining.width >= remaining.height {
                let w = s / Double(remaining.height)
                var y = remaining.minY
                for idx in row {
                    let h = areas[idx] / w
                    result[idx] = CGRect(x: remaining.minX, y: y, width: w, height: h)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + w, y: remaining.minY, width: remaining.width - w, height: remaining.height)
            } else {
                let h = s / Double(remaining.width)
                var x = remaining.minX
                for idx in row {
                    let w = areas[idx] / h
                    result[idx] = CGRect(x: x, y: remaining.minY, width: w, height: h)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + h, width: remaining.width, height: remaining.height - h)
            }
        }
        while i < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            if row.isEmpty || worst(row + [i], side) <= worst(row, side) {
                row.append(i); i += 1
            } else {
                place(row); row = []
            }
        }
        if !row.isEmpty { place(row) }
        return result
    }
}

struct TreemapView: View {
    var tiles: [TreemapTile]
    var valueText: (Double) -> String
    var onTap: ((TreemapTile) -> Void)?
    @State private var hovered: String?

    var body: some View {
        GeometryReader { geo in
            let sorted = tiles.filter { $0.value > 0 }.sorted { $0.value > $1.value }
            let rects = Treemap.layout(sorted.map(\.value), in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { index, tile in
                    let r = rects[index].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 2 && r.height > 2 {
                        tileView(tile, size: r.size)
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                    }
                }
            }
        }
    }

    @ViewBuilder
    func tileView(_ tile: TreemapTile, size: CGSize) -> some View {
        let isHovered = hovered == tile.id
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(tile.color.gradient.opacity(isHovered ? 1 : 0.85))
            .overlay(alignment: .topLeading) {
                if size.width > 70 && size.height > 34 {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            if let s = tile.symbol { Image(systemName: s).font(.caption2.weight(.bold)) }
                            Text(tile.label).font(.caption.weight(.semibold)).lineLimit(1)
                        }
                        if size.height > 48 {
                            Text(valueText(tile.value)).font(.caption2).opacity(0.85).monospacedDigit()
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(7)
                }
            }
            .shadow(color: .black.opacity(isHovered ? 0.2 : 0), radius: 4, y: 2)
            .onHover { hovered = $0 ? tile.id : (hovered == tile.id ? nil : hovered) }
            .onTapGesture { onTap?(tile) }
            .help("\(tile.label): \(valueText(tile.value))")
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}
