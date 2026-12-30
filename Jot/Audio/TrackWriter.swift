import AVFoundation
import os

/// What the UI and the watchdog need to know about one track.
struct TrackStats: Sendable {
    var lastBufferAt: Double?       // host time, seconds
    var lastSoundAt: Double?
    var level: Float = 0            // loudest sample in the most recent buffer, 0...1
    var peak: Float = 0             // loudest sample in the whole recording
    var soundSeconds: Double = 0
    var secondsWritten: Double = 0
    var writeError: String?
}

/// Converts one stream to 16 kHz mono and writes it to disk, keeping it lined up with the clock.
///
/// Both tracks share the same start time. If a device disappears for two seconds, two seconds of
/// silence go into the file, so "Me" and "Them" timestamps stay comparable.
final class TrackWriter: @unchecked Sendable {      // safe: all mutable state is used only on `queue` or behind `stats`
    static let sampleRate = 16_000.0
    /// About -60 dBFS. Quieter than speech, louder than an idle or muted input.
    static let soundThreshold: Float = 0.001
    private static let maxDrift = 0.1               // seconds off the clock before correcting

    private let queue = DispatchQueue(label: "jot.writer", qos: .userInitiated)
    private let file: CAFWriter
    private let start: Double
    private let stats = OSAllocatedUnfairLock(initialState: TrackStats())
    private var converter: AVAudioConverter?
    private var needsAlignment = true
    private var finished = false
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TrackWriter.sampleRate, channels: 1, interleaved: false)!

    init(url: URL, start: Double) throws {
        file = try CAFWriter(url: url, sampleRate: Self.sampleRate)
        self.start = start
    }

    var snapshot: TrackStats { stats.withLock { $0 } }

    /// Call when capture (re)starts, so the next buffer is placed exactly by its timestamp.
    func markDiscontinuity() {
        queue.async { self.needsAlignment = true; self.converter = nil }
    }

    /// Called from the audio thread. Hands off immediately; disk work happens on `queue`.
    func append(_ samples: [Float], sampleRate: Double, at time: Double) {
        queue.async { self.write(samples, sampleRate: sampleRate, at: time) }
    }

    /// Pads to `end` so both tracks have the same length, then closes the file.
    func finish(at end: Double) -> TrackStats {
        queue.sync {
            guard !finished else { return }
            finished = true
            attempt {
                try padWithSilence(to: Int((end - start) * Self.sampleRate))
                try file.finish()
            }
        }
        return snapshot
    }

    // MARK: - On `queue`

    private func write(_ samples: [Float], sampleRate: Double, at time: Double) {
        guard !finished, !samples.isEmpty else { return }
        var samples = samples

        let expected = Int((time - start) * Self.sampleRate)
        let drift = expected - file.framesWritten
        attempt {
            if needsAlignment || drift > Int(Self.maxDrift * Self.sampleRate) {
                try padWithSilence(to: expected)
            }
        }
        if drift < 0, needsAlignment || -drift > Int(Self.maxDrift * Self.sampleRate) {
            // This audio overlaps what's already on disk: skip the overlap.
            samples.removeFirst(min(samples.count, Int(Double(-drift) / Self.sampleRate * sampleRate)))
            if samples.isEmpty { return }
        }
        needsAlignment = false

        let level = samples.reduce(Float(0)) { max($0, abs($1)) }
        let duration = Double(samples.count) / sampleRate
        stats.withLock {
            $0.lastBufferAt = time
            $0.level = level
            $0.peak = max($0.peak, level)
            if level > Self.soundThreshold { $0.lastSoundAt = time; $0.soundSeconds += duration }
        }

        attempt {
            try file.append(try resample(samples, from: sampleRate))
            stats.withLock { $0.writeError = nil }      // working again, for example after space was freed
        }
        stats.withLock { $0.secondsWritten = Double(file.framesWritten) / Self.sampleRate }
    }

    private func resample(_ samples: [Float], from rate: Double) throws -> [Int16] {
        if converter?.inputFormat.sampleRate != rate {
            guard let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { return [] }
            converter = AVAudioConverter(from: input, to: outputFormat)
        }
        guard let converter,
              let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * Self.sampleRate / rate) + 64)
        else { throw HALError(action: "Preparing audio conversion", status: -1) }

        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }

        // The converter pulls input through this callback: give it our one buffer, then say "no more yet".
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        if let error { throw error }
        return UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            .map { Int16(max(-1, min(1, $0)) * 32767) }
    }

    private func padWithSilence(to frame: Int) throws {
        while file.framesWritten < frame {
            try file.append([Int16](repeating: 0, count: min(frame - file.framesWritten, 160_000)))
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch {
            stats.withLock { $0.writeError = error.localizedDescription }
        }
    }
}
