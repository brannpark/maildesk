import Foundation
import Testing

/// The app's languages (Resources/Localizations, copied into the bundle by build-app.sh): every
/// language has exactly English's keys, each value keeps its key's format specifiers, and the
/// keys the code looks up with `String(localized:)` exist.
struct LocalizationTests {
    private static let folder = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/Localizations")
    private static let sources = folder.deletingLastPathComponent().deletingLastPathComponent().appending(
        path: "Sources")

    private static func strings(_ language: String) throws -> [String: String] {
        let data = try Data(contentsOf: folder.appending(path: "\(language).lproj/Localizable.strings"))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    private static var languages: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path())) ?? []
        return names.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }.sorted()
    }

    /// `%@`, `%lld`, positional or not, as a sorted list of types.
    private static func specifiers(_ text: String) -> [String] {
        let regex = try! Regex(#"%(?:\d+\$)?(@|lld|ld|d)"#)
        return text.matches(of: regex).compactMap { $0.output[1].substring.map(String.init) }.sorted()
    }

    @Test func thereAreTheLanguagesDeclared() {
        #expect(Self.languages == ["de", "en", "es", "fr", "it", "ja", "ko", "pt-BR", "ru", "zh-Hans", "zh-Hant"])
    }

    @Test(arguments: languages)
    func everyLanguageHasEveryKeyWithItsSpecifiers(language: String) throws {
        let english = try Self.strings("en")
        let other = try Self.strings(language)
        #expect(Set(other.keys) == Set(english.keys))
        for (key, value) in other {
            #expect(Self.specifiers(value) == Self.specifiers(key), "\(language): \(key)")
            #expect(!value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language): \(key)")
        }
    }

    @Test func englishValuesAreTheirKeys() throws {
        for (key, value) in try Self.strings("en") { #expect(key == value) }
    }

    @Test func keysTheCodeLooksUpExist() throws {
        let english = try Self.strings("en")
        let files = FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        var looked = 0
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: try Regex(#"String\(localized: "((?:[^"\\]|\\.)*)"\)"#)) {
                let key = String(match.output[1].substring ?? "")
                guard !key.contains("\\(") else { continue }  // interpolated: checked by hand
                looked += 1
                #expect(
                    english[key.replacingOccurrences(of: "\\\"", with: "\"")] != nil,
                    "\(file.lastPathComponent): \(key)")
            }
        }
        #expect(looked > 50)
    }
}
