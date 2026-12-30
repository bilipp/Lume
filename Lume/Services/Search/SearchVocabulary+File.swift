//
//  SearchVocabulary+File.swift
//  Lume
//

import Foundation

/// One little-endian file:
///
///     magic "LSVW", version: u32, checksum: u64 (FNV-1a of every byte after it),
///     builtAt: f64, movies/series/liveStreams: u64,
///     wordCount, keyByteCount, spellingCount, spellingByteCount: u32,
///     keyOffsets: u32 × (wordCount + 1), occurrenceCounts: u32 × wordCount,
///     scalarCounts: u8 × wordCount, spellingStarts: u32 × (wordCount + 1),
///     spellingOffsets: u32 × (spellingCount + 1), keyBytes, spellingBytes
///
/// A file that is missing, truncated, of another version or fails any check
/// reads as no list; it is rebuilt, never repaired.
nonisolated extension SearchVocabulary {
    static let fileVersion: UInt32 = 1
    private static let magic: [UInt8] = Array("LSVW".utf8)
    private static let checksumEnd = 16
    private static let headerSize = 64

    /// Caches on tvOS, where the system may purge it; search then works
    /// without typo tolerance until the list is rebuilt.
    static var defaultFileURL: URL? {
        AppDataDirectory.url?.appendingPathComponent("SearchVocabulary/words.bin")
    }

    static func load(from url: URL) -> SearchVocabulary? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SearchVocabulary(fileData: data)
    }

    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileData().write(to: url, options: .atomic)
    }

    func fileData() -> Data {
        var body = [UInt8]()
        body.reserveCapacity(Self.headerSize + keyBytes.count + spellingBytes.count + wordCount * 13)
        body.appendLittleEndian(builtAt.timeIntervalSinceReferenceDate.bitPattern)
        body.appendLittleEndian(UInt64(clamping: rowCounts.movies))
        body.appendLittleEndian(UInt64(clamping: rowCounts.series))
        body.appendLittleEndian(UInt64(clamping: rowCounts.liveStreams))
        body.appendLittleEndian(UInt32(wordCount))
        body.appendLittleEndian(UInt32(keyBytes.count))
        body.appendLittleEndian(UInt32(spellingOffsets.count - 1))
        body.appendLittleEndian(UInt32(spellingBytes.count))
        keyOffsets.forEach { body.appendLittleEndian($0) }
        occurrenceCounts.forEach { body.appendLittleEndian($0) }
        body.append(contentsOf: scalarCounts)
        spellingStarts.forEach { body.appendLittleEndian($0) }
        spellingOffsets.forEach { body.appendLittleEndian($0) }
        body.append(contentsOf: keyBytes)
        body.append(contentsOf: spellingBytes)

        var file = Self.magic
        file.appendLittleEndian(Self.fileVersion)
        file.appendLittleEndian(Self.checksum(body[...]))
        file.append(contentsOf: body)
        return Data(file)
    }

    /// A stored list's header, after the magic, version, checksum and size
    /// checks `load(from:)` runs, without copying its words into memory.
    nonisolated struct Header {
        let builtAt: Date
        let rowCounts: RowCounts
        fileprivate let wordCount: Int
        fileprivate let keyByteCount: Int
        fileprivate let spellingCount: Int
        fileprivate let spellingByteCount: Int
    }

    static func header(at url: URL) -> Header? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return data.withUnsafeBytes { header(in: $0) }
    }

    init?(fileData data: Data) {
        let parsed = data.withUnsafeBytes { bytes -> SearchVocabulary? in
            guard let header = Self.header(in: bytes) else { return nil }
            var reader = ByteReader(bytes: bytes, position: Self.headerSize)
            guard let keyOffsets = reader.readArray(UInt32.self, count: header.wordCount + 1),
                  let occurrenceCounts = reader.readArray(UInt32.self, count: header.wordCount),
                  let scalarCounts = reader.readArray(UInt8.self, count: header.wordCount),
                  let spellingStarts = reader.readArray(UInt32.self, count: header.wordCount + 1),
                  let spellingOffsets = reader.readArray(UInt32.self, count: header.spellingCount + 1),
                  let keyBytes = reader.readArray(UInt8.self, count: header.keyByteCount),
                  let spellingBytes = reader.readArray(UInt8.self, count: header.spellingByteCount),
                  Self.isValidOffsets(keyOffsets, end: header.keyByteCount),
                  Self.isValidOffsets(spellingStarts, end: header.spellingCount),
                  Self.isValidOffsets(spellingOffsets, end: header.spellingByteCount)
            else { return nil }
            return SearchVocabulary(
                builtAt: header.builtAt,
                rowCounts: header.rowCounts,
                keyBytes: keyBytes,
                keyOffsets: keyOffsets,
                occurrenceCounts: occurrenceCounts,
                scalarCounts: scalarCounts,
                spellingStarts: spellingStarts,
                spellingBytes: spellingBytes,
                spellingOffsets: spellingOffsets
            )
        }
        guard let parsed else { return nil }
        self = parsed
    }
}

private nonisolated extension SearchVocabulary {
    static func isValidOffsets(_ offsets: [UInt32], end: Int) -> Bool {
        guard offsets.first == 0, offsets.last.map(Int.init) == end else { return false }
        return zip(offsets, offsets.dropFirst()).allSatisfy { $0 <= $1 }
    }

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt64 {
        M3UIdentity.hash64(bytes)
    }

    static func header(in bytes: UnsafeRawBufferPointer) -> Header? {
        guard bytes.count >= headerSize, bytes.prefix(4).elementsEqual(magic) else { return nil }
        var reader = ByteReader(bytes: bytes, position: 4)
        guard reader.read(UInt32.self) == fileVersion,
              reader.read(UInt64.self) == checksum(bytes[checksumEnd...]),
              let builtAtBits = reader.read(UInt64.self),
              let movies = reader.read(UInt64.self),
              let series = reader.read(UInt64.self),
              let liveStreams = reader.read(UInt64.self),
              let wordCount = reader.read(UInt32.self).map(Int.init),
              let keyByteCount = reader.read(UInt32.self).map(Int.init),
              let spellingCount = reader.read(UInt32.self).map(Int.init),
              let spellingByteCount = reader.read(UInt32.self).map(Int.init)
        else { return nil }

        let expectedSize = headerSize + (wordCount + 1) * 4 + wordCount * 4 + wordCount
            + (wordCount + 1) * 4 + (spellingCount + 1) * 4 + keyByteCount + spellingByteCount
        guard bytes.count == expectedSize else { return nil }
        return Header(
            builtAt: Date(timeIntervalSinceReferenceDate: Double(bitPattern: builtAtBits)),
            rowCounts: RowCounts(
                movies: Int(clamping: movies),
                series: Int(clamping: series),
                liveStreams: Int(clamping: liveStreams)
            ),
            wordCount: wordCount,
            keyByteCount: keyByteCount,
            spellingCount: spellingCount,
            spellingByteCount: spellingByteCount
        )
    }

    struct ByteReader {
        let bytes: UnsafeRawBufferPointer
        var position: Int

        mutating func read<Value: FixedWidthInteger>(_: Value.Type) -> Value? {
            let size = MemoryLayout<Value>.size
            guard position >= 0, bytes.count - position >= size else { return nil }
            defer { position += size }
            return Value(littleEndian: bytes.loadUnaligned(fromByteOffset: position, as: Value.self))
        }

        mutating func readArray<Value: FixedWidthInteger>(_: Value.Type, count: Int) -> [Value]? {
            guard count >= 0, (bytes.count - position) / MemoryLayout<Value>.size >= count else { return nil }
            let size = count * MemoryLayout<Value>.size
            defer { position += size }
            var values = [Value](repeating: 0, count: count)
            values.withUnsafeMutableBytes {
                $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: bytes[position ..< position + size]))
            }
            for index in values.indices {
                values[index] = Value(littleEndian: values[index])
            }
            return values
        }
    }
}

private nonisolated extension [UInt8] {
    mutating func appendLittleEndian(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
