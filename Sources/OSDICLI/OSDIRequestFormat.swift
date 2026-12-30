import Foundation

/// The schema version of a request, read before every other field.
///
/// A request of another version then fails for that reason and not for a missing field.
struct OSDIRequestFormat: Decodable {
    struct Unsupported: Error {
        let schemaVersion: Int
        let supported: Int
    }

    private let schemaVersion: Int

    /// Decodes a request of exactly the supported version.
    static func decode<Request: Decodable>(_ type: Request.Type, from data: Data, supporting version: Int) throws -> Request {
        let decoder = JSONDecoder()
        let format = try decoder.decode(Self.self, from: data)
        guard format.schemaVersion == version else {
            throw Unsupported(schemaVersion: format.schemaVersion, supported: version)
        }
        return try decoder.decode(type, from: data)
    }
}
