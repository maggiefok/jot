import CoreAudio
import Foundation
import os

private let log = Logger(subsystem: "local.jot.app", category: "capture")

/// Captures one stream, either the microphone or everything the Mac is playing, into a TrackWriter.
///
/// Twice a second it checks that the stream is healthy and rebuilds it if the audio device changed
/// (headphones plugged in or removed), stopped delivering, or went suspiciously silent.
final class CaptureSource: @unchecked Sendable {        // safe: all mutable state is used only on `queue`
    enum Kind: String, Sendable { case microphone, systemAudio }

    struct Status: Sendable {
        var deviceName = ""
        var error: String?
        var restarts = 0
    }

    let kind: Kind
    let writer: TrackWriter
    private let queue: DispatchQueue
    private let ioQueue: DispatchQueue
    private let sharedStatus = OSAllocatedUnfairLock(initialState: Status())

    private var deviceID = AudioObjectID(kAudioObjectUnknown)       // what we read from
    private var procID: AudioDeviceIOProcID?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var watchedDevice: AudioObjectID?                       // the user's current mic or speakers
    private var rate = 0.0
    private var openedAt = 0.0
    private var silenceRetryDelay = 5.0
    private var timer: DispatchSourceTimer?
    private var active = false

    init(kind: Kind, writer: TrackWriter) {
        self.kind = kind
        self.writer = writer
        queue = DispatchQueue(label: "jot.capture.\(kind.rawValue)")
        ioQueue = DispatchQueue(label: "jot.io.\(kind.rawValue)", qos: .userInteractive)
    }

    var status: Status { sharedStatus.withLock { $0 } }

    func start() {
        queue.async { [self] in
            guard !active else { return }
            active = true
            silenceRetryDelay = 5
            reopen(reason: nil)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
            timer.setEventHandler { [weak self] in self?.checkHealth() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Stops the device completely. For the mic this really turns it off; it isn't just ignored.
    func stop() {
        queue.sync {
            active = false
            timer?.cancel()
            timer = nil
            close()
        }
        ioQueue.sync {}     // let any in-flight buffer reach the writer
    }

    // MARK: - On `queue`

    private func reopen(reason: String?) {
        if let reason {
            log.notice("Restarting \(self.kind.rawValue, privacy: .public): \(reason, privacy: .public)")
            sharedStatus.withLock { $0.restarts += 1 }
        }
        close()
        writer.markDiscontinuity()
        openedAt = HAL.nowSeconds
        do {
            try open()
            sharedStatus.withLock { $0.error = nil }
        } catch {
            close()
            log.error("\(self.kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            sharedStatus.withLock { $0.error = error.localizedDescription }
        }
    }

    private func open() throws {
        switch kind {
        case .microphone:
            guard let mic = HAL.defaultInput() else { throw HALError(action: "Finding a microphone", status: 0) }
            deviceID = mic
            watchedDevice = mic
        case .systemAudio:
            watchedDevice = HAL.defaultOutput()
            deviceID = try makeTapDevice()
        }
        let name = watchedDevice.map(HAL.name) ?? "Unknown device"
        sharedStatus.withLock { $0.deviceName = name }

        guard let rate = HAL.sampleRate(deviceID) else { throw HALError(action: "Reading the sample rate", status: 0) }
        self.rate = rate

        let writer = writer
        try halCheck(AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, ioQueue) { _, input, inputTime, _, _ in
            let samples = Self.mixToMono(input)
            guard !samples.isEmpty else { return }
            let time = inputTime.pointee.mFlags.contains(.hostTimeValid) ? HAL.seconds(inputTime.pointee.mHostTime) : HAL.nowSeconds
            writer.append(samples, sampleRate: rate, at: time)
        }, "Attaching to \(name)")
        try halCheck(AudioDeviceStart(deviceID, procID), "Starting \(name)")
        log.notice("Capturing \(self.kind.rawValue, privacy: .public) at \(rate) Hz")
    }

    /// A tap copies what apps send to the speakers. macOS only lets you read it through an "aggregate"
    /// (virtual) device. That device holds just the tap and no speakers: Apple says including a
    /// Bluetooth output there adds delay.
    private func makeTapDevice() throws -> AudioObjectID {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "Jot system audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try halCheck(AudioHardwareCreateProcessTap(description, &tapID), "Creating the system audio tap")

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Jot system audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try halCheck(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregateID), "Creating the system audio device")
        return aggregateID
    }

    private func close() {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        deviceID = AudioObjectID(kAudioObjectUnknown)
    }

    private func checkHealth() {
        guard active else { return }
        let now = HAL.nowSeconds
        let openFor = now - openedAt

        if procID == nil {
            if openFor > 2 { reopen(reason: "retrying after an error") }
            return
        }
        let current = kind == .microphone ? HAL.defaultInput() : HAL.defaultOutput()
        if current != watchedDevice {
            return reopen(reason: "audio device changed")
        }
        if HAL.sampleRate(deviceID) != rate {
            return reopen(reason: "sample rate changed")
        }
        let stats = writer.snapshot
        if openFor > 3, now - max(stats.lastBufferAt ?? 0, openedAt) > 3 {
            return reopen(reason: "no audio arriving")
        }
        // A broken tap delivers perfect silence and no error. If other apps are playing but we've heard
        // nothing, rebuild it, backing off so a genuinely quiet call isn't rebuilt constantly.
        if kind == .systemAudio {
            if let heard = stats.lastSoundAt, heard > openedAt { silenceRetryDelay = 5 }
            if now - max(stats.lastSoundAt ?? 0, openedAt) > silenceRetryDelay, stats.level == 0, HAL.otherAppIsPlaying() {
                silenceRetryDelay = min(silenceRetryDelay * 2, 60)
                reopen(reason: "silent while another app is playing")
            }
        }
    }

    private static func mixToMono(_ list: UnsafePointer<AudioBufferList>) -> [Float] {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        var mono: [Float] = []
        var channels = 0
        for buffer in buffers {
            let count = Int(buffer.mNumberChannels)
            guard count > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / count
            if mono.isEmpty { mono = [Float](repeating: 0, count: frames) }
            for frame in 0..<min(frames, mono.count) {
                for channel in 0..<count { mono[frame] += data[frame * count + channel] }
            }
            channels += count
        }
        if channels > 1 { for i in mono.indices { mono[i] /= Float(channels) } }
        return mono
    }
}
