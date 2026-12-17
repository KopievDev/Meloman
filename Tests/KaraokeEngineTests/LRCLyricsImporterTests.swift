import KaraokeEngine
import MelomanDomain
import XCTest

final class LRCLyricsImporterTests: XCTestCase {
    private func parse(_ text: String) throws -> [LyricLine] {
        let duration = try XCTUnwrap(Timecode(microseconds: 90_000_000))
        return try LRCLyricsImporter.parse(text, duration: duration)
    }

    func testKeepsIntroAndPausesAndSortsRepeatedTimestamps() throws {
        let lyrics = "\u{FEFF}[ti:Тест]\r\n[ar:Хор]\r\n[01:10.123][00:06.62]Привет мир!\r\n[00:08.5]\r\n"
        let lines = try parse(lyrics)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].words.map(\.text), ["Привет", "мир!"])
        XCTAssertEqual(lines[0].words.map(\.start.microseconds), [6_620_000, 7_560_000])
        XCTAssertEqual(lines[0].words.last?.end.microseconds, 8_500_000)
        XCTAssertEqual(lines[1].words.first?.start.microseconds, 70_123_000)
        XCTAssertEqual(lines[1].words.last?.end.microseconds, 90_000_000)
        XCTAssertNotEqual(lines[0].words.first?.id, lines[1].words.first?.id)
    }

    func testEnhancedLyricsKeepWordBoundariesAndGaps() throws {
        let lines = try parse("[00:02]<00:02.30>Раз <00:02.71>два!<00:03>\n[00:04]Три!\n[01:30]")
        XCTAssertEqual(lines[0].words.map(\.text), ["Раз", "два!"])
        XCTAssertEqual(lines[0].words.map(\.start.microseconds), [2_300_000, 2_710_000])
        XCTAssertEqual(lines[0].words.map(\.end.microseconds), [2_710_000, 3_000_000])
        XCTAssertEqual(lines[1].words.first?.start.microseconds, 4_000_000)
    }

    func testOffsetMovesLineAndWordTimestampsTogether() throws {
        let lines = try parse("[00:02]Раз <00:03>два!<00:04>\n[offset:+250]")
        XCTAssertEqual(lines[0].words.map(\.start.microseconds), [1_750_000, 2_750_000])
        XCTAssertEqual(lines[0].words.last?.end.microseconds, 3_750_000)
        let delayed = try parse("[offset:-100]\n[00:00]Старт")
        XCTAssertEqual(delayed.first?.words.first?.start.microseconds, 100_000)
    }

    func testRejectsBrokenFilesInsteadOfReplacingPartOfTheTrack() {
        for text in [
            "", "[ti:Title]", "[00:05]", "Plain text", "[00:61]Invalid",
            "[00:03]One\n[00:03]Two", "[00:03]One\nMissing time",
            "[00:05]One <00:04>two", "[00:02]One <00:04>two\n[00:03]Three",
            "[offset:+500]\n[00:00]Too early", "[offset:bad]", "[01:30]Too late", "[999999999999999999999:00]Overflow",
        ] {
            XCTAssertThrowsError(try parse(text), text)
        }
    }
}
