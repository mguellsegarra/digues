import Foundation

/// Computes table-view diff steps (removals, moves, insertions) from an old list of row IDs to a new list.
nonisolated enum ChatListDiff {
    enum Step: Equatable, Sendable {
        case remove(Int)
        case move(from: Int, to: Int)
        case insert(Int)
    }

    /// Returns ordered steps that transform `oldIds` into `newIds`, or nil if `oldIds` and `newIds` are equal.
    /// Applying each step sequentially to a mutable copy of `oldIds` produces `newIds`.
    static func steps(from oldIds: [String], to newIds: [String]) -> [Step]? {
        guard oldIds != newIds else { return nil }
        var current = oldIds
        var result: [Step] = []
        for change in newIds.difference(from: oldIds).inferringMoves() {
            switch change {
            case .remove(let offset, _, let movedTo):
                guard movedTo == nil else { continue }
                current.remove(at: offset)
                result.append(.remove(offset))
            case .insert(let offset, let id, let movedFrom):
                if movedFrom != nil, let from = current.firstIndex(of: id) {
                    current.remove(at: from)
                    current.insert(id, at: offset)
                    if from != offset { result.append(.move(from: from, to: offset)) }
                } else {
                    current.insert(id, at: offset)
                    result.append(.insert(offset))
                }
            }
        }
        return current == newIds ? result : nil
    }
}
