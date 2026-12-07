import Foundation

public struct SubtitleCue: Hashable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String
}

/// Parses SubRip (.srt) and WebVTT (.vtt) subtitle files.
public enum SubtitleParser {
    public static func decodeText(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    public static func parse(_ data: Data) -> [SubtitleCue] {
        parse(text: decodeText(data))
    }

    public static func parse(text raw: String) -> [SubtitleCue] {
        let text = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = parseTime(timing[0]),
                  let end = parseTime(timing[1]) else { continue }
            let body = lines[(timingIndex + 1)...]
                .filter { !$0.isEmpty }
                .map(cleanLine)
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            guard !body.isEmpty else { continue }
            cues.append(SubtitleCue(start: start, end: max(end, start), text: body))
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "01:02:03,456", "02:03.456", "01:02:03.456 align:start" → seconds.
    static func parseTime(_ string: String) -> Double? {
        let token = string.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let normalized = token.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// Strips HTML-like tags (<i>, <font>, <c.yellow>) and ASS override blocks ({\an8}).
    static func cleanLine(_ line: String) -> String {
        var result = line.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Binary search for the cue showing at `time`.
    public static func cue(at time: Double, in cues: [SubtitleCue]) -> SubtitleCue? {
        var low = 0
        var high = cues.count - 1
        var candidate: Int?
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= time {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let index = candidate else { return nil }
        // Overlapping cues: walk back a little to find one that still covers `time`.
        var i = index
        while i >= 0 && i >= index - 5 {
            if cues[i].end >= time { return cues[i] }
            i -= 1
        }
        return nil
    }
}
