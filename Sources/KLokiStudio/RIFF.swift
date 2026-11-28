import Foundation

/// A minimal reader for RIFF files (WAV, SoundFont 2, DLS).
/// Only reads what the app needs: chunk headers and small chunk bodies.
struct RIFFChunk {
    /// Four-character code, e.g. "fmt ", "LIST", "phdr".
    let id: String
    /// For RIFF and LIST chunks: the form type, e.g. "WAVE", "sfbk", "pdta".
    let listType: String?
    /// Byte range of the chunk body (after the 8-byte header, and after the
    /// form type for RIFF and LIST chunks).
    let body: Range<Int>
}

enum RIFFError: LocalizedError {
    case notRIFF
    case truncated

    var errorDescription: String? {
        switch self {
        case .notRIFF: return "The file is not a RIFF file."
        case .truncated: return "The file is truncated or damaged."
        }
    }
}

struct RIFFReader {
    let data: Data

    init(url: URL) throws {
        // Memory-mapped, so large sound banks are not read into RAM.
        data = try Data(contentsOf: url, options: .alwaysMapped)
    }

    init(data: Data) {
        self.data = data
    }

    /// The top-level RIFF chunk.
    func root() throws -> RIFFChunk {
        let chunks = try children(in: 0..<data.count)
        guard let first = chunks.first, first.id == "RIFF" else { throw RIFFError.notRIFF }
        return first
    }

    /// The chunks directly inside `range`.
    func children(in range: Range<Int>) throws -> [RIFFChunk] {
        var result: [RIFFChunk] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            let id = fourCC(at: offset)
            let size = Int(uint32(at: offset + 4))
            let bodyStart = offset + 8
            // Some writers store a slightly wrong size for the last chunk: clamp it.
            let bodyEnd = min(bodyStart + size, range.upperBound)
            if id == "RIFF" || id == "LIST" {
                guard bodyStart + 4 <= bodyEnd else { throw RIFFError.truncated }
                result.append(RIFFChunk(id: id, listType: fourCC(at: bodyStart), body: (bodyStart + 4)..<bodyEnd))
            } else {
                result.append(RIFFChunk(id: id, listType: nil, body: bodyStart..<bodyEnd))
            }
            // Chunks are padded to an even size.
            offset = bodyStart + size + (size & 1)
        }
        return result
    }

    func children(of chunk: RIFFChunk) throws -> [RIFFChunk] {
        try children(in: chunk.body)
    }

    func fourCC(at offset: Int) -> String {
        let bytes = data[data.startIndex + offset ..< data.startIndex + offset + 4]
        return String(decoding: bytes, as: UTF8.self)
    }

    func uint16(at offset: Int) -> UInt16 {
        let i = data.startIndex + offset
        return UInt16(data[i]) | UInt16(data[i + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        let i = data.startIndex + offset
        return UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24
    }

    /// A zero-terminated (or fixed-length) ASCII string.
    func string(in range: Range<Int>) -> String {
        let bytes = data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
        let text = bytes.prefix { $0 != 0 }
        return String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
