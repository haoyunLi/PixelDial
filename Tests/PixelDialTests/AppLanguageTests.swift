import XCTest
@testable import PixelDial

final class AppLanguageTests: XCTestCase {
    func testEnglishAndChineseFormatting() {
        let key = "参照亮度  %@%%  ·  %@"
        XCTAssertEqual(AppLanguage.text(key,language:.english,values:[72,"DDC/CI"]), "Reference brightness  72%  ·  DDC/CI")
        XCTAssertEqual(AppLanguage.text(key,language:.chinese,values:[72,"DDC/CI"]), "参照亮度  72%  ·  DDC/CI")
    }
    func testPreferredAndExplicitLanguages() {
        XCTAssertEqual(AppLanguage.resolve(.english,preferred:["zh-Hans"]),.english)
        XCTAssertEqual(AppLanguage.resolve(.system,preferred:["fr-FR","zh-Hant"]),.chinese)
        XCTAssertEqual(AppLanguage.resolve(.system,preferred:["en-US","zh"]),.english)
    }
}
