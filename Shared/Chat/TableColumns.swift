import CoreGraphics

/// Column widths for a message table, shared by both apps; each app measures its cells with its own fonts.
enum TableColumns {
    /// Below this a column is too narrow to read, so the table scrolls instead of squeezing it further.
    nonisolated static let minimumWidth: CGFloat = 60

    /// Widths for columns of `natural` width (the widest cell on one line) and `unbreakable` width (the widest word),
    /// cell padding included in both. Columns that fit keep their natural width; otherwise they shrink in proportion,
    /// none below its floor. `scrolls` is true when even the floors overflow `available`.
    nonisolated static func widths(natural: [CGFloat], unbreakable: [CGFloat], available: CGFloat)
        -> (widths: [CGFloat], scrolls: Bool)
    {
        guard !natural.isEmpty else { return ([], false) }
        if natural.reduce(0, +) <= available { return (natural, false) }
        // One long word (a URL) wraps rather than taking more than half the width, and a narrow column is never padded.
        let floors = natural.indices.map { i in
            min(natural[i], max(minimumWidth, min(unbreakable[i], (available / 2).rounded(.down))).rounded(.up))
        }
        if floors.reduce(0, +) > available { return (floors, true) }
        var pinned = Set<Int>()
        while true {
            let fixed = pinned.reduce(CGFloat(0)) { $0 + floors[$1] }
            let scalable = natural.indices.filter { !pinned.contains($0) }.reduce(CGFloat(0)) { $0 + natural[$1] }
            let scale = scalable > 0 ? (available - fixed) / scalable : 0
            let newlyPinned = natural.indices.filter { !pinned.contains($0) && natural[$0] * scale < floors[$0] }
            if newlyPinned.isEmpty {
                var widths = natural.indices.map { pinned.contains($0) ? floors[$0] : (natural[$0] * scale).rounded(.down) }
                // Rounding down leaves a few points; the last shrinking column takes them so the sum is exact.
                if let last = natural.indices.last(where: { !pinned.contains($0) }) {
                    widths[last] += available - widths.reduce(0, +)
                }
                return (widths, false)
            }
            pinned.formUnion(newlyPinned)
        }
    }
}
