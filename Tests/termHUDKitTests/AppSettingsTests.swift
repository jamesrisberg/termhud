import Foundation
import XCTest
import termHUDKit

final class AppSettingsTests: XCTestCase {
    func testDefaultsMatchSchemaExpectations() {
        let s = AppSettings()
        XCTAssertEqual(s.shell, "")
        XCTAssertEqual(s.fontName, "")
        XCTAssertEqual(s.fontSize, 13)
        XCTAssertEqual(s.opacity, 0.9)
        XCTAssertEqual(s.dropEdge, .top)
        XCTAssertEqual(s.keepSessionOnHide, true)
        XCTAssertEqual(Set(s.json.keys), AppSettings.keys)
    }

    func testApplyingValidValuesUpdatesAllSettings() throws {
        let updated = try AppSettings().applying([
            "shell": "/bin/zsh",
            "fontName": "Menlo",
            "fontSize": "15.5",
            "opacity": "0.85",
            "dropEdge": "bottom",
            "keepSessionOnHide": "false",
        ])
        XCTAssertEqual(updated.shell, "/bin/zsh")
        XCTAssertEqual(updated.fontName, "Menlo")
        XCTAssertEqual(updated.fontSize, 15.5)
        XCTAssertEqual(updated.opacity, 0.85)
        XCTAssertEqual(updated.dropEdge, .bottom)
        XCTAssertEqual(updated.keepSessionOnHide, false)
    }

    func testApplyingRejectsInvalidValuesAndUnknownKeys() {
        let base = AppSettings()
        XCTAssertThrowsError(try base.applying(["shell": "zsh"]))
        XCTAssertThrowsError(try base.applying(["shell": "/bin/zsh\nwhoami"]))
        XCTAssertThrowsError(try base.applying(["fontName": "Menlo\nBold"]))
        XCTAssertThrowsError(try base.applying(["fontSize": "5"]))
        XCTAssertThrowsError(try base.applying(["fontSize": "48"]))
        XCTAssertThrowsError(try base.applying(["fontSize": "nan"]))
        XCTAssertThrowsError(try base.applying(["opacity": "0.1"]))
        XCTAssertThrowsError(try base.applying(["opacity": "1.5"]))
        XCTAssertThrowsError(try base.applying(["dropEdge": "diagonal"]))
        XCTAssertThrowsError(try base.applying(["keepSessionOnHide": "maybe"]))
        XCTAssertThrowsError(try base.applying(["unknownKey": "1"]))
    }

    func testApplyingEmptyShellAndFontNameResetsToSystemDefaults() throws {
        var s = AppSettings(shell: "/bin/bash", fontName: "Menlo")
        s = try s.applying(["shell": "", "fontName": ""])
        XCTAssertEqual(s.shell, "")
        XCTAssertEqual(s.fontName, "")
    }

    func testResilientDecodeKeepsGoodFieldsAndFallsBackOnBadOnes() throws {
        let raw = """
        {
          "shell": "/bin/zsh",
          "fontSize": 999,
          "opacity": "not-a-number",
          "dropEdge": "left",
          "keepSessionOnHide": false
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(raw.utf8))
        XCTAssertEqual(decoded.shell, "/bin/zsh")
        XCTAssertEqual(decoded.fontSize, AppSettings.defaultFontSize)
        XCTAssertEqual(decoded.opacity, AppSettings.defaultOpacity)
        XCTAssertEqual(decoded.dropEdge, .left)
        XCTAssertEqual(decoded.keepSessionOnHide, false)
    }

    func testSaveAndLoadRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("termhud-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("preferences.json")
        let original = AppSettings(shell: "/bin/bash", fontName: "JetBrains Mono", fontSize: 14, opacity: 0.75, dropEdge: .right, keepSessionOnHide: false)
        try original.save(to: url)
        XCTAssertEqual(AppSettings.load(from: url), original)
    }
}
