import AppKit
import AVFoundation
import KaraokeEngine
import MelomanDomain
import UniformTypeIdentifiers

@MainActor
extension WorkspaceViewController {
    @objc func showLyricsInput(_: Any?) {
        guard !isBusy else { return }
        guard let selected = project.media.first(where: { $0.id == selectedMediaID }) else {
            showError("Сначала импортируйте песню и выберите её.")
            return
        }

        let old = project.karaokeLines(for: selected.id)
        do {
            guard let input = try requestLyrics(existing: old) else { return }
            let generated = input.timed
                ? try LRCLyricsImporter.parse(input.text, duration: selected.duration)
                : LyricsDraftBuilder.build(text: input.text, duration: selected.duration)
            guard !generated.isEmpty else {
                showError("Укажите хотя бы одно слово в тексте.")
                return
            }
            guard old.isEmpty || confirmLyricsReplacement() else { return }
            editLyrics(generated, for: selected.id)
            statusLabel.stringValue = input.timed
                ? "LRC импортирован. Строк — \(generated.count). Проверьте подсветку и сохраните проект."
                : "Черновые таймкоды созданы. Синхронизируйте слова вручную."
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func requestLyrics(existing old: [LyricLine]) throws -> (text: String, timed: Bool)? {
        let alert = NSAlert()
        alert.messageText = "Текст караоке"
        alert.informativeText = "Вставьте обычный текст для приблизительной разметки " +
            "или импортируйте LRC с готовыми таймкодами строк и слов."
        alert.addButton(withTitle: "Создать разметку")
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Импорт LRC…")

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 230))
        scroll.hasVerticalScroller = true
        let textView = NSTextView(frame: scroll.bounds)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 14)
        textView.string = old
            .map { $0.words.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
        scroll.documentView = textView
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = textView

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let text = textView.string
            return (text, text.contains(#/(?m)^\h*\[[0-9]+:/#))
        case .alertThirdButtonReturn:
            let panel = NSOpenPanel()
            panel.title = "Импорт текста с таймкодами"
            panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            return try (String(contentsOf: url, encoding: .utf8), true)
        default:
            return nil
        }
    }

    private func confirmLyricsReplacement() -> Bool {
        let confirm = NSAlert()
        confirm.messageText = "Заменить существующую разметку?"
        confirm.informativeText = "Текст, таймкоды и произношение этого трека будут заменены. Отмена через ⌘Z."
        confirm.addButton(withTitle: "Заменить")
        confirm.addButton(withTitle: "Отмена")
        return confirm.runModal() == .alertFirstButtonReturn
    }

    func editLyrics(_ lines: [LyricLine], for mediaID: UUID) {
        undoHistory.append(KaraokeUndoSnapshot(mediaID: mediaID, project: project))
        redoHistory.removeAll()
        project.setKaraokeLines(lines, for: mediaID)
        refreshKaraoke()
    }

    @objc func applyLyricWord(_: Any?) {
        guard let mediaID = selectedMediaID,
              let selected = project.media.first(where: { $0.id == mediaID }),
              let wordID = selectedWordID
        else { return }

        let text = lyricTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let startSeconds = Double(lyricStartField.stringValue.replacingOccurrences(of: ",", with: "."))
        let endSeconds = Double(lyricEndField.stringValue.replacingOccurrences(of: ",", with: "."))

        guard !text.isEmpty,
              let startSeconds, let endSeconds,
              startSeconds.isFinite, endSeconds.isFinite,
              startSeconds >= 0, startSeconds < endSeconds,
              endSeconds * 1_000_000 <= Double(selected.duration.microseconds),
              let start = Timecode(microseconds: Int64((startSeconds * 1_000_000).rounded())),
              let end = Timecode(microseconds: Int64((endSeconds * 1_000_000).rounded())),
              start < end
        else {
            showError("Введите слово и корректные таймкоды в секундах внутри длительности трека.")
            return
        }

        var lines = project.karaokeLines(for: mediaID)
        for lineIndex in lines.indices {
            guard let wordIndex = lines[lineIndex].words.firstIndex(where: { $0.id == wordID }) else { continue }
            guard let edited = LyricWord(
                id: wordID,
                text: text,
                start: start,
                end: end,
                isHidden: lyricHiddenCheck.state == .on
            ) else { return }
            lines[lineIndex].words[wordIndex] = edited
            editLyrics(lines, for: mediaID)
            statusLabel.stringValue = "Слово обновлено (не забудьте сохранить проект)"
            return
        }
    }

    @objc func removeSelectedLyricWord(_: Any?) {
        guard let wordID = selectedWordID else { return }
        removeLyricWord(wordID)
    }

    func removeLyricWord(_ wordID: UUID) {
        guard !isBusy, let mediaID = selectedMediaID else { return }
        let lines = project.karaokeLines(for: mediaID)
        guard let index = lines.flatMap(\.words).firstIndex(where: { $0.id == wordID }),
              let edited = LyricTimingEditor.removingWord(wordID, in: lines)
        else { return }

        let remaining = edited.flatMap(\.words)
        selectedWordID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        editLyrics(edited, for: mediaID)
        statusLabel.stringValue = "Слово удалено из K1/K2. ⌘Z — отмена, сохраните проект."
    }

    @objc func previousLyricWord(_: Any?) {
        moveLyricSelection(by: -1)
    }

    @objc func nextLyricWord(_: Any?) {
        moveLyricSelection(by: 1)
    }

    func moveLyricSelection(by shift: Int) {
        guard let mediaID = selectedMediaID else { return }
        let words = project.karaokeLines(for: mediaID).flatMap(\.words)
        guard let index = words.firstIndex(where: { $0.id == selectedWordID }) else { return }
        let next = index + shift
        guard words.indices.contains(next) else { return }
        selectLyricWord(words[next].id, seekTo: words[next].start)
    }

    func selectLyricWord(_ id: UUID, seekTo time: Timecode) {
        selectedWordID = id
        let seconds = Double(time.microseconds) / 1_000_000
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1_000_000))
        refreshKaraoke()
    }

    @objc func undoLyricChange(_: Any?) {
        guard !isBusy, let last = undoHistory.popLast() else { return }
        redoHistory.append(KaraokeUndoSnapshot(mediaID: last.mediaID, project: project))
        last.restore(in: &project)
        selectedMediaID = last.mediaID
        loadSelectedMedia()
        statusLabel.stringValue = "Изменение караоке отменено. Сохраните проект."
    }

    @objc func redoLyricChange(_: Any?) {
        guard !isBusy, let last = redoHistory.popLast() else { return }
        undoHistory.append(KaraokeUndoSnapshot(mediaID: last.mediaID, project: project))
        last.restore(in: &project)
        selectedMediaID = last.mediaID
        loadSelectedMedia()
        statusLabel.stringValue = "Изменение караоке повторено. Сохраните проект."
    }
}
