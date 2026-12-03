import Foundation
import XCTest
@testable import DSBotStandalone

final class PluginPinsContractTests: XCTestCase {
    func testValidTypedCatalogDecodesWithoutNormalizingAuthoritativeVersion() {
        let file = #"{"ds-bot":{"version":"0.3.8","repository":"Fei2411/DS-Bot","builtin":true}}"#
        let parsed = PluginPins.parse(Data(file.utf8))
        XCTAssertEqual(parsed?["ds-bot"]?.version, "0.3.8")
        XCTAssertEqual(parsed?["ds-bot"]?.repository, "Fei2411/DS-Bot")
        XCTAssertEqual(parsed?["ds-bot"]?.builtin, true)
    }

    func testCatalogRejectsMalformedVersionsAndCaseInsensitiveRepositoryCollisions() {
        let literals = [
            #"{}"#,
            #"{"one":{"version":"v1.2.3","repository":"acme/one","builtin":true}}"#,
            #"{"one":{"version":"1.02.3","repository":"acme/one","builtin":true}}"#,
            #"{"one":{"version":"1.2.3","repository":"acme/one","builtin":"true"}}"#,
            #"{"one":{"version":"1.2.3","repository":"acme/one","builtin":true},"two":{"version":"1.2.3","repository":"ACME/ONE","builtin":false}}"#,
        ]
        for literal in literals {
            XCTAssertNil(PluginPins.parse(Data(literal.utf8)), literal)
        }
        XCTAssertNil(PluginPins.parse(Data(repeating: 0x20, count: 16 * 1024 + 1)))
    }
}
