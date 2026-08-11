import Foundation

public enum ClipCodec {
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Encodes clips inside a versioned envelope.
    public static func encode(_ clips: [Clip]) throws -> Data {
        try makeEncoder().encode(ClipIndexDocument(clips: clips))
    }

    /// Decodes a versioned envelope, or a legacy bare `[Clip]` array for backward compatibility.
    public static func decode(_ data: Data) throws -> [Clip] {
        let decoder = makeDecoder()
        if let document = try? decoder.decode(ClipIndexDocument.self, from: data) {
            return document.clips
        }
        return try decoder.decode([Clip].self, from: data)
    }
}
