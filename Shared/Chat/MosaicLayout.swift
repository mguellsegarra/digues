import CoreGraphics

/// Places 2 to 10 pictures in rows and columns that keep their shapes close to the originals.
nonisolated enum MosaicLayout {
    struct Edges: OptionSet, Equatable {
        let rawValue: Int
        static let top = Edges(rawValue: 1)
        static let bottom = Edges(rawValue: 2)
        static let left = Edges(rawValue: 4)
        static let right = Edges(rawValue: 8)
    }

    struct Tile: Equatable {
        var frame: CGRect
        /// The outer edges of the mosaic this tile touches.
        var edges: Edges
    }

    static func tiles(for sizes: [CGSize], maxSize: CGSize, spacing: CGFloat, minWidth: CGFloat = 68) -> [Tile] {
        let ratios = sizes.map { $0.width > 0 && $0.height > 0 ? $0.width / $0.height : 1 }
        guard ratios.count > 1 else {
            return ratios.isEmpty
                ? [] : [Tile(frame: CGRect(origin: .zero, size: maxSize), edges: [.top, .bottom, .left, .right])]
        }
        // w: wide, n: narrow, q: about square.
        let shapes = String(ratios.map { $0 > 1.2 ? "w" : $0 < 0.8 ? "n" : "q" })
        let average = ratios.reduce(0, +) / CGFloat(ratios.count)
        if ratios.count <= 4, !ratios.contains(where: { $0 > 2 }) {
            return small(ratios, shapes: shapes, average: average, maxSize: maxSize, spacing: spacing, minWidth: minWidth)
        }
        return rows(ratios, average: average, maxSize: maxSize, spacing: spacing, minWidth: minWidth)
    }

    /// Hand-tuned arrangements for two, three and four pictures.
    private static func small(
        _ r: [CGFloat], shapes: String, average: CGFloat, maxSize: CGSize, spacing s: CGFloat, minWidth: CGFloat
    ) -> [Tile] {
        let width = maxSize.width, height = maxSize.height
        func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ edges: Edges) -> Tile {
            Tile(frame: CGRect(x: x, y: y, width: w, height: h), edges: edges)
        }
        switch r.count {
        case 2:
            if shapes == "ww" && average > 1.4 * (width / height) && r[1] - r[0] < 0.2 {
                // Two wide pictures stacked.
                let h = (min(width / r[0], width / r[1], (height - s) / 2)).rounded(.down)
                return [tile(0, 0, width, h, [.top, .left, .right]), tile(0, h + s, width, h, [.bottom, .left, .right])]
            }
            if shapes == "ww" || shapes == "qq" {
                let w = (width - s) / 2
                let h = (min(w / r[0], w / r[1], height)).rounded(.down)
                return [tile(0, 0, w, h, [.top, .left, .bottom]), tile(w + s, 0, w, h, [.top, .right, .bottom])]
            }
            let second = min(0.5 * (width - s), ((width - s) / r[0] / (1 / r[0] + 1 / r[1])).rounded()).rounded(.down)
            let first = width - second - s
            let h = min(height, min(first / r[0], second / r[1]).rounded()).rounded(.down)
            return [tile(0, 0, first, h, [.top, .left, .bottom]), tile(first + s, 0, second, h, [.top, .right, .bottom])]
        case 3:
            if shapes.hasPrefix("n") {
                // A tall picture on the left, two stacked on the right.
                let third = min((height - s) * 0.5, (r[1] * (width - s) / (r[2] + r[1])).rounded())
                let second = height - third - s
                let right = max(minWidth, min((width - s) * 0.5, min(third * r[2], second * r[1]).rounded()))
                let left = min(height * r[0], width - s - right).rounded()
                return [
                    tile(0, 0, left, height, [.top, .left, .bottom]),
                    tile(left + s, 0, right, second, [.top, .right]),
                    tile(left + s, second + s, right, third, [.bottom, .right]),
                ]
            }
            // One across the top, two below.
            let top = min(width / r[0], (height - s) * 0.66).rounded(.down)
            let w = (width - s) / 2
            let bottom = min(height - top - s, min(w / r[1], w / r[2]).rounded())
            return [
                tile(0, 0, width, top, [.top, .left, .right]),
                tile(0, top + s, w, bottom, [.bottom, .left]),
                tile(w + s, top + s, w, bottom, [.bottom, .right]),
            ]
        default:
            if shapes.hasPrefix("w") {
                // One across the top, three below.
                let top = min(width / r[0], (height - s) * 0.66).rounded()
                var h = ((width - 2 * s) / (r[1] + r[2] + r[3])).rounded()
                let w0 = max(minWidth, min((width - 2 * s) * 0.4, h * r[1]))
                let w2 = max(max(minWidth, (width - 2 * s) * 0.33), h * r[3])
                let w1 = width - w0 - w2 - 2 * s
                h = min(height - top - s, h)
                return [
                    tile(0, 0, width, top, [.top, .left, .right]),
                    tile(0, top + s, w0, h, [.bottom, .left]),
                    tile(w0 + s, top + s, w1, h, [.bottom]),
                    tile(w0 + w1 + 2 * s, top + s, w2, h, [.bottom, .right]),
                ]
            }
            // One tall on the left, three stacked on the right.
            let left = min(height * r[0], (width - s) * 0.6).rounded()
            var w = ((height - 2 * s) / (1 / r[1] + 1 / r[2] + 1 / r[3])).rounded()
            let h0 = (w / r[1]).rounded(.down)
            let h1 = (w / r[2]).rounded(.down)
            let h2 = height - h0 - h1 - 2 * s
            w = max(minWidth, min(width - left - s, w))
            return [
                tile(0, 0, left, height, [.top, .left, .bottom]),
                tile(left + s, 0, w, h0, [.top, .right]),
                tile(left + s, h0 + s, w, h1, [.right]),
                tile(left + s, h0 + h1 + 2 * s, w, h2, [.bottom, .right]),
            ]
        }
    }

    /// Five or more pictures (or very wide ones): tries every split into two to four rows of up to three or four and
    /// keeps the one whose height is closest to 4:3 of the width.
    private static func rows(
        _ ratios: [CGFloat], average: CGFloat, maxSize: CGSize, spacing s: CGFloat, minWidth: CGFloat
    ) -> [Tile] {
        let width = maxSize.width
        let cropped = ratios.map { max(0.66667, min(1.7, average > 1.1 ? max(1, $0) : min(1, $0))) }
        let n = cropped.count
        func height(_ range: Range<Int>) -> CGFloat {
            (width - CGFloat(range.count - 1) * s) / cropped[range].reduce(0, +)
        }
        var attempts: [[Int]] = []
        for a in 1..<n where a <= 3 && n - a <= 3 { attempts.append([a, n - a]) }
        if n > 2 {
            for a in 1..<(n - 1) {
                for b in 1..<(n - a) where a <= 3 && b <= (average < 0.85 ? 4 : 3) && n - a - b <= 3 {
                    attempts.append([a, b, n - a - b])
                }
            }
        }
        if n > 3 {
            for a in 1..<(n - 2) {
                for b in 1..<(n - a) {
                    for c in 1..<max(1, n - a - b) where a <= 3 && b <= 3 && c <= 3 && n - a - b - c <= 3 {
                        attempts.append([a, b, c, n - a - b - c])
                    }
                }
            }
        }
        let target = width / 3 * 4
        func heights(_ counts: [Int]) -> [CGFloat] {
            var start = 0
            return counts.map { count in
                defer { start += count }
                return height(start..<(start + count))
            }
        }
        func score(_ counts: [Int]) -> CGFloat {
            let lines = heights(counts)
            var diff = abs(lines.reduce(0, +) + s * CGFloat(lines.count - 1) - target)
            // Prefer rows that don't get fuller towards the top, and no row too short to see.
            if zip(counts, counts.dropFirst()).contains(where: { $0 > $1 }) { diff *= 1.5 }
            if (lines.min() ?? 0) < minWidth { diff *= 1.5 }
            return diff
        }
        let best = attempts.min { score($0) < score($1) } ?? [n]
        var tiles: [Tile] = []
        var index = 0
        var y: CGFloat = 0
        for (line, (count, h)) in zip(best, heights(best)).enumerated() {
            let h = h.rounded(.up)
            var edges: Edges = []
            if line == 0 { edges.insert(.top) }
            if line == best.count - 1 { edges.insert(.bottom) }
            // Each row fills the width exactly; its widths keep the cropped ratios.
            let widths = cropped[index..<(index + count)].map { $0 * h }
            let scale = (width - CGFloat(count - 1) * s) / widths.reduce(0, +)
            var x: CGFloat = 0
            for (k, natural) in widths.enumerated() {
                var tileEdges = edges
                if k == 0 { tileEdges.insert(.left) }
                if k == count - 1 { tileEdges.insert(.right) }
                let w = k == count - 1 ? width - x : (natural * scale).rounded()
                tiles.append(Tile(frame: CGRect(x: x, y: y, width: w, height: h), edges: tileEdges))
                x += w + s
            }
            index += count
            y += h + s
        }
        return tiles
    }
}
