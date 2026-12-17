import Foundation
import MelomanDomain
import XCTest

final class LyricDeletionTests: XCTestCase {
    func testDeletingWordKeepsRemainingLineIDsAndTimings() throws {
        let first = try makeWord("one", start: 0, end: 500_000)
        let middle = try makeWord("two", start: 600_000, end: 900_000)
        let last = try makeWord("three", start: 1_000_000, end: 1_400_000)
        let next = LyricLine(words: [try makeWord("four", start: 2_000_000, end: 2_500_000)])
        let line = LyricLine(words: [first, middle, last])
        let lines = [line, next]

        let edited = try XCTUnwrap(LyricTimingEditor.removingWord(middle.id, in: lines))
        XCTAssertEqual(edited, [LyricLine(id: line.id, words: [first, last]), next])
        XCTAssertNil(LyricTimingEditor.removingWord(middle.id, in: edited))
        XCTAssertEqual(lines[0].words, [first, middle, last])
    }

    func testDeletingLastWordRemovesEmptyLineAndAllowsEmptyLyrics() throws {
        let first = try makeWord("one", start: 0, end: 500_000)
        let second = try makeWord("two", start: 1_000_000, end: 1_500_000)
        let line = LyricLine(words: [second])
        let edited = try XCTUnwrap(LyricTimingEditor.removingWord(
            first.id, in: [LyricLine(words: [first]), line]
        ))
        XCTAssertEqual(edited, [line])
        XCTAssertEqual(LyricTimingEditor.removingWord(second.id, in: edited), [])
        XCTAssertNil(LyricTimingEditor.removingWord(second.id, in: []))
    }

    func testDeletionUndoAndRedoRestorePronunciationWithoutOverwritingSurvivingEdits() throws {
        let mediaID = UUID()
        let otherMediaID = UUID()
        let first = try makeWord("one", start: 0, end: 500_000)
        let second = try makeWord("two", start: 600_000, end: 900_000)
        let lines = [LyricLine(words: [first, second])]
        var project = MelomanProject(name: "Deletion")
        project.setKaraokeLines(lines, for: mediaID)
        project.setKaraokeLines(lines, for: otherMediaID)
        var track = KaraokePronunciationTrack(isEnabled: true)
        track.setText("уан", for: first.id)
        track.setText("ту", for: second.id)
        project.setKaraokePronunciation(track, for: mediaID)
        project.setKaraokePronunciation(track, for: otherMediaID)

        let undo = KaraokeUndoSnapshot(mediaID: mediaID, project: project)
        let edited = try XCTUnwrap(LyricTimingEditor.removingWord(first.id, in: lines))
        project.setKaraokeLines(edited, for: mediaID)

        XCTAssertNil(project.karaokePronunciation(for: mediaID).text(for: first.id))
        XCTAssertEqual(project.karaokePronunciation(for: mediaID).text(for: second.id), "ту")
        let decoded = try JSONDecoder().decode(MelomanProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.karaokeLines(for: mediaID), edited)
        XCTAssertNil(decoded.karaokePronunciation(for: mediaID).text(for: first.id))

        track = project.karaokePronunciation(for: mediaID)
        track.setText("туу", for: second.id)
        track.isEnabled = false
        project.setKaraokePronunciation(track, for: mediaID)

        let redo = KaraokeUndoSnapshot(mediaID: mediaID, project: project)
        undo.restore(in: &project)
        XCTAssertEqual(project.karaokeLines(for: mediaID), lines)
        XCTAssertEqual(project.karaokePronunciation(for: mediaID).text(for: first.id), "уан")
        XCTAssertEqual(project.karaokePronunciation(for: mediaID).text(for: second.id), "туу")
        XCTAssertFalse(project.karaokePronunciation(for: mediaID).isEnabled)

        redo.restore(in: &project)
        XCTAssertEqual(project.karaokeLines(for: mediaID), edited)
        XCTAssertNil(project.karaokePronunciation(for: mediaID).text(for: first.id))
        XCTAssertEqual(project.karaokePronunciation(for: mediaID).text(for: second.id), "туу")
        XCTAssertEqual(project.karaokeLines(for: otherMediaID), lines)
        XCTAssertEqual(project.karaokePronunciation(for: otherMediaID).text(for: first.id), "уан")
    }

    private func makeWord(_ text: String, start: Int64, end: Int64) throws -> LyricWord {
        try XCTUnwrap(LyricWord(
            text: text,
            start: XCTUnwrap(Timecode(microseconds: start)),
            end: XCTUnwrap(Timecode(microseconds: end))
        ))
    }
}
