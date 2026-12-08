#if os(tvOS)
import Compression
import Foundation

/// Streams a gzip file through Apple's Compression framework one chunk at a
/// time, so a 250 MB `.xml.gz` guide never has to fit in memory or on disk
/// uncompressed. Handles the first gzip member (what providers serve).
final class GzipDecoder {
    enum Failure: Error { case notGzip, corrupt }

    static func isGzip(_ prefix: Data) -> Bool {
        prefix.count >= 2 && prefix[prefix.startIndex] == 0x1F && prefix[prefix.startIndex + 1] == 0x8B
    }

    private let stream: UnsafeMutablePointer<compression_stream>
    private var headerBuffer = Data()
    private var headerDone = false
    private(set) var isFinished = false
    private let outputSize = 256 * 1024
    private let output: UnsafeMutablePointer<UInt8>

    init() throws {
        stream = .allocate(capacity: 1)
        output = .allocate(capacity: outputSize)
        // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951): the gzip header and
        // trailer are handled here.
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            stream.deallocate()
            output.deallocate()
            throw Failure.corrupt
        }
    }

    deinit {
        compression_stream_destroy(stream)
        stream.deallocate()
        output.deallocate()
    }

    /// Decompresses `input`, handing each piece of output to `emit`.
    func decompress(_ input: Data, emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard !isFinished else { return }
        var payload = input
        if !headerDone {
            headerBuffer.append(input)
            guard let length = try Self.headerLength(headerBuffer) else { return }
            payload = headerBuffer.subdata(in: (headerBuffer.startIndex + length)..<headerBuffer.endIndex)
            headerBuffer = Data()
            headerDone = true
        }
        try process(payload, finalize: false, emit: emit)
    }

    /// Flushes what is left once the input is exhausted.
    func finish(emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard headerDone, !isFinished else { return }
        try process(Data(), finalize: true, emit: emit)
    }

    private func process(_ input: Data, finalize: Bool, emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.bindMemory(to: UInt8.self).baseAddress
            stream.pointee.src_ptr = UnsafePointer(base ?? UnsafePointer(output))
            stream.pointee.src_size = raw.count
            repeat {
                stream.pointee.dst_ptr = output
                stream.pointee.dst_size = outputSize
                let flags = finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                let status = compression_stream_process(stream, flags)
                let produced = outputSize - stream.pointee.dst_size
                if produced > 0 { try emit(UnsafeRawBufferPointer(start: output, count: produced)) }
                switch status {
                case COMPRESSION_STATUS_OK:
                    // Keep going while input remains or the output filled up.
                    if stream.pointee.src_size == 0 && stream.pointee.dst_size > 0 { return }
                case COMPRESSION_STATUS_END:
                    isFinished = true // the 8-byte trailer and anything after are ignored
                    return
                default:
                    throw Failure.corrupt
                }
            } while true
        }
    }

    /// The byte length of the gzip member header, nil if `data` doesn't hold
    /// all of it yet.
    static func headerLength(_ data: Data) throws -> Int? {
        let bytes = [UInt8](data.prefix(64 * 1024))
        guard bytes.count >= 10 else { return nil }
        guard bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { throw Failure.notGzip }
        let flags = bytes[3]
        var pos = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard bytes.count >= pos + 2 else { return nil }
            pos += 2 + (Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8))
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 { // FNAME, FCOMMENT
            guard let zero = bytes[min(pos, bytes.count)...].firstIndex(of: 0) else {
                if bytes.count >= 64 * 1024 { throw Failure.corrupt }
                return nil
            }
            pos = zero + 1
        }
        if flags & 0x02 != 0 { pos += 2 } // FHCRC
        return pos <= data.count ? pos : nil
    }
}
#endif
