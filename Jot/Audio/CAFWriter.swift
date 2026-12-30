import Foundation

/// Writes 16-bit mono audio to a .caf file, appending as it goes.
///
/// CAF is used because its header may say "audio data runs to the end of the file".
/// If the app or the Mac crashes, everything written so far is still a playable file.
final class CAFWriter {
    private let handle: FileHandle
    private(set) var framesWritten = 0
    private static let dataSizeOffset: UInt64 = 56
    static let headerSize: UInt64 = 68

    init(url: URL, sampleRate: Double) throws {
        try Data().write(to: url)
        handle = try FileHandle(forWritingTo: url)

        var header = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: Array("caff".utf8)); put(UInt16(1)); put(UInt16(0))
        header.append(contentsOf: Array("desc".utf8)); put(Int64(32))
        put(sampleRate.bitPattern)
        header.append(contentsOf: Array("lpcm".utf8))
        put(UInt32(2))          // format flags: little-endian integers
        put(UInt32(2))          // bytes per packet
        put(UInt32(1))          // frames per packet
        put(UInt32(1))          // channels
        put(UInt32(16))         // bits per sample
        header.append(contentsOf: Array("data".utf8))
        put(Int64(-1))          // unknown size: read to end of file
        put(UInt32(0))          // edit count
        try handle.write(contentsOf: header)
    }

    func append(_ samples: [Int16]) throws {
        guard !samples.isEmpty else { return }
        do {
            try samples.withUnsafeBytes { try handle.write(contentsOf: $0) }    // Apple silicon is little-endian
        } catch {
            // A full disk can take part of the block. Drop that part, or half a sample would garble everything after it.
            let end = Self.headerSize + UInt64(framesWritten) * 2
            try? handle.truncate(atOffset: end)
            _ = try? handle.seek(toOffset: end)
            throw error
        }
        framesWritten += samples.count
    }

    /// Fills in the real data size and closes the file.
    func finish() throws {
        try handle.seek(toOffset: Self.dataSizeOffset)
        try withUnsafeBytes(of: Int64(framesWritten * 2 + 4).bigEndian) { try handle.write(contentsOf: $0) }
        try handle.synchronize()
        try handle.close()
    }
}
