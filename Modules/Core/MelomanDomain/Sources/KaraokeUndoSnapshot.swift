import Foundation

/// A snapshot of a lyric edit, including pronunciation entries that may be
/// pruned when the edit removes source words from K1.
public struct KaraokeUndoSnapshot: Sendable {
    public let mediaID: UUID
    private let lines: [LyricLine]
    private let pronunciationWords: [PronunciationWord]

    public init(mediaID: UUID, project: MelomanProject) {
        self.mediaID = mediaID
        lines = project.karaokeLines(for: mediaID)
        pronunciationWords = project.karaokePronunciation(for: mediaID).words
    }

    public func restore(in project: inout MelomanProject) {
        let currentIDs = Set(project.karaokeLines(for: mediaID).flatMap(\.words).map(\.id))
        let restoredIDs = Set(lines.flatMap(\.words).map(\.id)).subtracting(currentIDs)
        project.setKaraokeLines(lines, for: mediaID)

        // Recover K2 entries for words that reappeared, but keep independent
        // pronunciation edits and visibility settings made on surviving words.
        var track = project.karaokePronunciation(for: mediaID)
        let existingIDs = Set(track.words.map(\.sourceWordID))
        let restoredWords = pronunciationWords.filter {
            restoredIDs.contains($0.sourceWordID) && !existingIDs.contains($0.sourceWordID)
        }
        guard !restoredWords.isEmpty else { return }
        track.words.append(contentsOf: restoredWords)
        project.setKaraokePronunciation(track, for: mediaID)
    }
}
