import Foundation
import Testing

/// Compares the pinned OSDI header with the coverage table (COV-1, COV-2).
@Suite struct ABICoverageTests {
    private struct Entry: Decodable {
        let item: String
        let `class`: String
        let requirement: String?
        let reason: String?
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The symbols that a compiled library can export. The header does not list them.
    private static let symbols = [
        "OSDI_VERSION_MAJOR", "OSDI_VERSION_MINOR", "OSDI_NUM_DESCRIPTORS", "OSDI_DESCRIPTORS",
        "OSDI_DESCRIPTOR_SIZE", "OSDI_LIM_TABLE", "OSDI_LIM_TABLE_LEN", "OSDI_NATURES",
        "OSDI_NATURES_LEN", "OSDI_DISCIPLINES", "OSDI_DISCIPLINES_LEN", "OSDI_ATTRIBUTES",
        "OSDI_ATTRIBUTES_LEN", "osdi_log",
        // The compiler extension that the precision profiles read.
        "OSDI_PRECISION_V1", "OSDI_PRECISION_V1_COUNT"
    ]

    private static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Returns every macro and structure field of the header, in header order.
    private static func headerItems(_ source: String) throws -> [String] {
        let code = source.replacing(/\/\*[\s\S]*?\*\//, with: "").replacing(/\/\/[^\n]*/, with: "")
        var items = code.matches(of: /#define\s+(\w+)/).map { "macro \($0.1)" }
        let records = code.matches(of: /typedef\s+(?:struct|union)\s+\w+\s*\{([^}]*)\}\s*(\w+)\s*;/)
        #expect(records.count == code.matches(of: /typedef\s/).count, "Every type must be a parsed record")
        for record in records {
            for declaration in record.1.split(separator: ";") {
                let field = declaration.trimmingCharacters(in: .whitespacesAndNewlines)
                if field.isEmpty { continue }
                if let function = field.firstMatch(of: /\(\s*\*\s*(\w+)\s*\)/) {
                    items.append("field \(record.2).\(function.1)")
                } else {
                    let name = try #require(field.firstMatch(of: /(\w+)$/), "Unnamed field: \(field)")
                    items.append("field \(record.2).\(name.1)")
                }
            }
        }
        return items
    }

    @Test func everyABIItemHasExactlyOneClass() throws {
        let items = try Self.headerItems(Self.text("Sources/COSDI/ABI/osdi_0_4.h"))
            + Self.symbols.map { "symbol \($0)" }
        let entries = try JSONDecoder().decode(
            [Entry].self, from: Data(Self.text("Sources/COSDI/ABI/Coverage.json").utf8))
        let classified = entries.map(\.item)
        #expect(Set(classified).count == classified.count, "An item has two classes")
        #expect(Set(items).subtracting(classified).sorted() == [], "Unclassified items")
        #expect(Set(classified).subtracting(items).sorted() == [], "Entries without an ABI item")
    }

    @Test func everyClassHasARequirementOrAReason() throws {
        let specification = try Self.text("SPEC.md")
        let requirements = Set(specification.matches(of: /\*\*([A-Z]{3}-\d+)\*\*/).map { String($0.1) })
        let entries = try JSONDecoder().decode(
            [Entry].self, from: Data(Self.text("Sources/COSDI/ABI/Coverage.json").utf8))
        for entry in entries {
            switch entry.class {
            case "supported":
                let requirement = try #require(entry.requirement, "\(entry.item) names no requirement")
                #expect(requirements.contains(requirement), "\(entry.item) names \(requirement)")
            case "derived", "internal":
                #expect(entry.reason?.isEmpty == false, "\(entry.item) gives no reason")
            default:
                Issue.record("\(entry.item) has the unknown class \(entry.class)")
            }
        }
    }

    /// Every requirement needs an acceptance row, and every named test or tool must exist.
    @Test func everyRequirementHasExistingEvidence() throws {
        let specification = try Self.text("SPEC.md")
        let requirements = specification.matches(of: /\*\*([A-Z]{3}-\d+)\*\*/).map { String($0.1) }
        let rows = specification.matches(of: /\n\| ([A-Z]{3}-\d+) \| ([^|\n]+) \|/)
        #expect(Set(requirements).count == requirements.count, "A requirement is defined twice")
        #expect(rows.map { String($0.1) }.sorted() == requirements.sorted(), "Requirements and rows differ")
        var testSources = "", tools: Set<String> = []
        for directory in ["Tests", "Tools"] {
            let files = try #require(FileManager.default.enumerator(at: Self.root.appendingPathComponent(directory),
                                                                    includingPropertiesForKeys: nil))
            for case let file as URL in files {
                if file.pathExtension == "py" { tools.insert(file.lastPathComponent) }
                if directory == "Tests", file.pathExtension == "swift" {
                    testSources += try String(contentsOf: file, encoding: .utf8)
                }
            }
        }
        for row in rows {
            let names = row.2.matches(of: /`([^`]+)`/).map { String($0.1) }
            #expect(!names.isEmpty, "\(row.1) names no evidence")
            for name in names {
                let exists = name.hasSuffix(".py") ? tools.contains(name)
                    : testSources.contains("func \(name)(") || testSources.contains("struct \(name) {")
                #expect(exists, "\(row.1) names the missing evidence \(name)")
            }
        }
    }
}
