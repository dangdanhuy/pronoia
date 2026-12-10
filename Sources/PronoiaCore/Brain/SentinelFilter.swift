import Foundation

public let gistMarker = "[[GIST]]"

public struct GistSplit: Equatable {
    public var body: String
    public var gist: String?
}

/// Splits a trailing `[[GIST]] five to eight words` line from an answer. The
/// marker only counts at the start of a line. While streaming, a trailing
/// partial marker (`[[GI`) is hidden too.
public func splitGist(_ text: String) -> GistSplit {
    var searchStart = text.startIndex
    var found: Range<String.Index>?
    while let r = text.range(of: gistMarker, range: searchStart..<text.endIndex) {
        let atLineStart = r.lowerBound == text.startIndex || text[text.index(before: r.lowerBound)] == "\n"
        if atLineStart { found = r }
        searchStart = r.upperBound
    }
    if let r = found {
        let body = text[..<r.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let gist = text[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return GistSplit(body: body, gist: gist.isEmpty ? nil : gist)
    }
    // Hide a partial marker at the very end of the stream.
    if let nl = text.lastIndex(of: "\n") {
        let tail = String(text[text.index(after: nl)...])
        if !tail.isEmpty, gistMarker.hasPrefix(tail) {
            return GistSplit(body: String(text[..<nl]).trimmingCharacters(in: .whitespacesAndNewlines), gist: nil)
        }
    }
    return GistSplit(body: text, gist: nil)
}

/// Removes `<think>…</think>` blocks (also an unfinished one at the end).
public func stripReasoning(_ text: String) -> String {
    var out = text
    while let open = out.range(of: "<think>") {
        if let close = out.range(of: "</think>", range: open.upperBound..<out.endIndex) {
            out.removeSubrange(open.lowerBound..<close.upperBound)
        } else {
            out.removeSubrange(open.lowerBound..<out.endIndex)
        }
    }
    return out
}

let pointsMarker = "[[POINTS]]"
let answerMarker = "[[ANSWER]]"

public struct PointsSplit: Equatable {
    public var points: [String]
    public var body: String
}

/// Splits the key points the model writes first (`[[POINTS]]` lines, then
/// `[[ANSWER]]` and the full answer). Works on partial text while streaming:
/// points show as they arrive, and a half-written marker is hidden. An answer
/// without the markers is returned whole as the body.
public func splitPoints(_ text: String) -> PointsSplit {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || (pointsMarker.hasPrefix(trimmed) && trimmed.count < pointsMarker.count) {
        return PointsSplit(points: [], body: "")
    }
    guard trimmed.hasPrefix(pointsMarker) else { return PointsSplit(points: [], body: trimmed) }
    let rest = trimmed.dropFirst(pointsMarker.count)
    let head: Substring, body: String
    if let r = rest.range(of: answerMarker) {
        head = rest[..<r.lowerBound]
        body = rest[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
        // Still in the points: hide a partial "[[ANS" on the last line.
        var lines = rest.components(separatedBy: "\n")
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), !last.isEmpty, last.hasPrefix("[[") , answerMarker.hasPrefix(last) { lines.removeLast() }
        head = Substring(lines.joined(separator: "\n"))
        body = ""
    }
    let points = head.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .map { line -> String in
            var l = Substring(line)
            if let f = l.first, "-*•".contains(f) { l = l.dropFirst() }
            return l.trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }
    return PointsSplit(points: points, body: body)
}
