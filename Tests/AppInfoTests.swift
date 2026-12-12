import XCTest
@testable import Multitab

final class AppInfoTests: XCTestCase {
    func testReadsValues() {
        let info = AppInfo(info: [
            "CFBundleShortVersionString": "0.0.1",
            "CFBundleVersion": "12",
            "MTBuildDate": "2026-12-12 14:00",
        ])
        XCTAssertEqual(info.version, "0.0.1")
        XCTAssertEqual(info.build, "12")
        XCTAssertEqual(info.buildDate, "2026-12-12 14:00")
        XCTAssertEqual(info.label, "0.0.1 (12)")
    }

    func testMissingValuesShowQuestionMark() {
        let info = AppInfo(info: ["CFBundleVersion": "  "])
        XCTAssertEqual(info.version, "?")
        XCTAssertEqual(info.build, "?")
        XCTAssertEqual(info.buildDate, "?")
    }

    func testBundleHasVersion() {
        XCTAssertNotEqual(AppInfo.current.version, "?")
    }
}
