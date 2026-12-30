import AVFoundation
import CoreMedia
import Speech

/// Apple's built-in SpeechAnalyzer. It runs entirely on this Mac; the only download is
/// Apple's language model, if it isn't installed yet.
struct AppleSpeechEngine: TranscriptionEngine {
    var locale = Locale(identifier: "en_US")
    let name = "Apple SpeechAnalyzer"

    func transcribe(_ file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        // A crash in the first moments leaves only the header, which AVAudioFile refuses to open.
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
        guard size > CAFWriter.headerSize else { return [] }
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriptionError("Apple's transcription isn't available for this language on this Mac.")
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }

        let audio = try AVAudioFile(forReading: file)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard duration > 0 else { return [] }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        // Results arrive on their own stream, so read them in one task while the file is analysed.
        async let words = collect(transcriber, duration: duration, progress: progress)
        do {
            if let end = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()     // ends the results stream, so `collect` can't hang
            _ = try? await words
            throw error
        }
        let result = try await words
        progress(1)
        return result
    }

    private func collect(_ transcriber: SpeechTranscriber, duration: Double, progress: @Sendable (Double) -> Void) async throws -> [Word] {
        var words: [Word] = []
        for try await result in transcriber.results {
            for run in result.text.runs {
                guard let range = run.audioTimeRange else { continue }
                let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { words.append(Word(text: text, start: range.start.seconds, end: range.end.seconds)) }
            }
            progress(min(1, result.range.end.seconds / duration))
        }
        return words
    }
}
