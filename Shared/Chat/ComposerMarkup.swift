import Foundation

/// A plain-text edit and the UTF-16 selection to restore after applying it in either editor.
struct ComposerMarkup {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    static func toggle(_ marker: String, in text: NSString, selection: NSRange) -> Self? {
        let range = trimmed(selection, in: text)
        guard range.length > 0 else { return nil }
        return toggle(open: marker, close: marker, in: text, range: range)
    }

    static func code(in text: NSString, selection: NSRange) -> Self? {
        guard selection.length > 0, Range(selection, in: text as String) != nil else { return nil }
        let edit = toggle(open: "```\n", close: "\n```", in: text, range: selection)
        guard edit.replacement.utf16.count > edit.range.length else { return edit }
        let before = selection.location > 0 && text.character(at: selection.location - 1) != 10 ? "\n" : ""
        let after = NSMaxRange(selection) < text.length && text.character(at: NSMaxRange(selection)) != 10 ? "\n" : ""
        return Self(
            range: edit.range, replacement: before + edit.replacement + after,
            selection: NSRange(location: edit.selection.location + before.utf16.count, length: edit.selection.length))
    }

    static func trimmed(_ selection: NSRange, in text: NSString) -> NSRange {
        var range = selection
        guard Range(range, in: text as String) != nil else { return NSRange(location: 0, length: 0) }
        while range.length > 0, [32, 10, 9].contains(text.character(at: range.location)) {
            range.location += 1; range.length -= 1
        }
        while range.length > 0, [32, 10, 9].contains(text.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }
        return range
    }

    private static func toggle(open: String, close: String, in text: NSString, range: NSRange) -> Self {
        let body = text.substring(with: range)
        let left = open.utf16.count, right = close.utf16.count
        if range.location >= left, NSMaxRange(range) + right <= text.length {
            let outer = NSRange(location: range.location - left, length: range.length + left + right)
            if text.substring(with: outer) == open + body + close {
                return Self(range: outer, replacement: body, selection: NSRange(location: outer.location, length: range.length))
            }
        }
        if range.length > left + right, body.hasPrefix(open), body.hasSuffix(close) {
            let inner = NSRange(location: range.location + left, length: range.length - left - right)
            return Self(
                range: range, replacement: text.substring(with: inner),
                selection: NSRange(location: range.location, length: inner.length))
        }
        return Self(
            range: range, replacement: open + body + close,
            selection: NSRange(location: range.location + left, length: range.length))
    }
}
