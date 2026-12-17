import Foundation
import MelomanDomain

/// Imports absolute LRC timestamps without running speech recognition on the backing track.
public enum LRCLyricsImporter {
    public enum ImportError: LocalizedError, Equatable {
        case noLyrics
        case invalidLine(Int)
        case outsideTrack(Int)

        public var errorDescription: String? {
            switch self {
            case .noLyrics:
                "В LRC нет текста с метками времени вида [00:12.34]."
            case let .invalidLine(number):
                "Проверьте текст и порядок меток времени в строке \(number) файла LRC."
            case let .outsideTrack(number):
                "Метка в строке \(number) выходит за пределы трека. Проверьте длительность минусовки."
            }
        }
    }

    private struct Cue {
        let number: Int
        let offset: Int64
        let start: Int64
        let text: String
    }

    public static func parse(_ text: String, duration: Timecode) throws -> [LyricLine] {
        let cues = try readCues(text).sorted { $0.start < $1.start }
        var lines: [LyricLine] = []
        for (index, cue) in cues.enumerated() {
            let next = index + 1
            let end = next < cues.count ? cues[next].start : duration.microseconds
            guard cue.start >= 0, cue.start <= duration.microseconds,
                  cue.text.isEmpty || cue.start < duration.microseconds
            else {
                throw ImportError.outsideTrack(cue.number)
            }
            // An empty timestamp ends the preceding line and leaves a gap for the instrumental.
            guard !cue.text.isEmpty else { continue }
            let words = try timedWords(in: cue, end: end)
            guard !words.isEmpty else { throw ImportError.invalidLine(cue.number) }
            lines.append(LyricLine(words: words))
        }
        guard !lines.isEmpty else { throw ImportError.noLyrics }
        return lines
    }

    private static func readCues(_ text: String) throws -> [Cue] {
        var cues: [Cue] = []
        let rows = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let offset = try fileOffset(in: rows)
        for (index, row) in rows.enumerated() {
            let number = index + 1
            var body = row.trimmingCharacters(in: .whitespaces)[...]
            if body.isEmpty || body.wholeMatch(of: #/\[[A-Za-z]+:[^\]]*\]/#) != nil {
                continue
            }
            var starts: [Int64] = []
            while let tag = body.prefixMatch(of: #/\[([^\]]+)\]\s*/#) {
                try starts.append(timestamp(tag.1, number: number))
                body = body[tag.range.upperBound...]
            }
            guard !starts.isEmpty, starts.count == 1 || !body.contains("<") else {
                throw ImportError.invalidLine(number)
            }
            let content = String(body)
            for start in starts {
                cues.append(Cue(number: number, offset: offset, start: start - offset, text: content))
            }
        }
        return cues
    }

    /// LRC offsets are milliseconds. A positive offset shows the lyrics earlier.
    private static func fileOffset(in rows: [Substring]) throws -> Int64 {
        for (index, row) in rows.enumerated() {
            let tag = row.trimmingCharacters(in: .whitespaces)
            guard tag.lowercased().hasPrefix("[offset:") else { continue }
            guard let match = tag.wholeMatch(of: #/(?i)\[offset:\s*([+-]?[0-9]{1,9})\s*\]/#),
                  let milliseconds = Int64(match.1)
            else { throw ImportError.invalidLine(index + 1) }
            return milliseconds * 1000
        }
        return 0
    }

    private static func timestamp(_ value: Substring, number: Int) throws -> Int64 {
        guard let match = value.wholeMatch(of: #/([0-9]{1,6}):([0-5][0-9])(?:\.([0-9]{1,3}))?/#),
              let minutes = Int64(match.1), let seconds = Int64(match.2)
        else { throw ImportError.invalidLine(number) }
        let fraction = String(match.3 ?? "").padding(toLength: 3, withPad: "0", startingAt: 0)
        return (minutes * 60 + seconds) * 1_000_000 + (Int64(fraction) ?? 0) * 1000
    }

    /// Enhanced LRC uses absolute <mm:ss.xxx> boundaries within a line.
    private static func timedWords(in cue: Cue, end: Int64) throws -> [LyricWord] {
        var words: [LyricWord] = []
        var start = cue.start
        var remaining = cue.text[...]
        while let marker = remaining.firstIndex(of: "<") {
            guard let tag = remaining[marker...].prefixMatch(of: #/<([^>]+)>/#) else {
                throw ImportError.invalidLine(cue.number)
            }
            let time = try timestamp(tag.1, number: cue.number) - cue.offset
            guard time >= start, time <= end else { throw ImportError.invalidLine(cue.number) }
            words += try split(remaining[..<marker], from: start, to: time, number: cue.number)
            start = time
            remaining = remaining[tag.range.upperBound...]
        }
        words += try split(remaining, from: start, to: end, number: cue.number)
        return words
    }

    private static func split(_ text: Substring, from start: Int64, to end: Int64, number: Int) throws -> [LyricWord] {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return [] }
        let count = Int64(tokens.count)
        guard end - start >= count else { throw ImportError.invalidLine(number) }
        let step = (end - start) / count
        let remainder = (end - start) % count
        var cursor = start
        return try tokens.enumerated().map { index, token in
            let next = cursor + step + (Int64(index) < remainder ? 1 : 0)
            guard let lower = Timecode(microseconds: cursor),
                  let upper = Timecode(microseconds: next),
                  let word = LyricWord(text: String(token), start: lower, end: upper)
            else { throw ImportError.invalidLine(number) }
            cursor = next
            return word
        }
    }
}
