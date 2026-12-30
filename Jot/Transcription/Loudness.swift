import AVFoundation

/// How loud a file is over time, in 20 ms steps.
struct Loudness: Sendable {
    static let step = 0.02
    var values: [Float]         // RMS, 0...1

    init(values: [Float]) { self.values = values }

    init(file: URL) throws {
        let audio = try AVAudioFile(forReading: file)
        let window = Int(audio.processingFormat.sampleRate * Self.step)
        values = []
        values.reserveCapacity(Int(audio.length) / window + 1)
        // Read a few seconds at a time so a long meeting never sits in memory.
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(window * 500)) else { return }
        while audio.framePosition < audio.length {
            try audio.read(into: buffer)
            let count = Int(buffer.frameLength)
            guard count > 0, let samples = buffer.floatChannelData?[0] else { break }
            for start in stride(from: 0, to: count, by: window) {
                let end = min(start + window, count)
                var sum: Float = 0
                for i in start..<end { sum += samples[i] * samples[i] }
                values.append((sum / Float(end - start)).squareRoot())
            }
        }
    }

    func average(from start: Double, to end: Double) -> Float {
        let first = max(0, Int(start / Self.step)), last = min(values.count, Int(end / Self.step) + 1)
        guard first < last else { return 0 }
        let sum = values[first..<last].reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(last - first)).squareRoot()
    }
}
