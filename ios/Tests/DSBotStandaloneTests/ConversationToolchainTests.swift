import XCTest
@testable import DSBotStandalone

final class ConversationToolchainTests: XCTestCase {
    private func receipt(_ text: String, tool: String = "terminal_exec", phase: String = "failed") -> DSHToolActivity {
        DSHToolActivity(id: "1", callId: "1", sessionId: "a", turnId: "b", toolName: tool,
                        phase: phase, arguments: "", result: text, timestamp: Date(),
                        sequence: nil, callSequence: nil)
    }

    func testSuggestionsAreLimitedToKnownToolsAndFailures() {
        XCTAssertEqual(EnvironmentTool.suggested(receipt("/bin/ash: python3: not found")), ["python"])
        XCTAssertEqual(EnvironmentTool.suggested(receipt("rg: command not found\nunknown: not found")), ["rg"])
        XCTAssertEqual(EnvironmentTool.suggested(receipt("No module named 'et_xmlfile'", tool: "python_exec")), ["openpyxl"])
        XCTAssertTrue(EnvironmentTool.suggested(receipt("rg: not found", phase: "completed")).isEmpty)
        XCTAssertTrue(EnvironmentTool.suggested(receipt("rg: not found", tool: "workspace_read")).isEmpty)
        XCTAssertTrue(EnvironmentTool.suggested(receipt("PermissionError: '/tmp'")).isEmpty)
    }

    func testBinaryToolsUseSeparateRuntimes() throws {
        let macho = try XCTUnwrap(EnvironmentTool.catalog.first { $0.id == "macholib" })
        let r2 = try XCTUnwrap(EnvironmentTool.catalog.first { $0.id == "r2" })
        XCTAssertEqual(macho.wheelNames, ["altgraph", "macholib"])
        XCTAssertEqual(r2.package, "radare2")
        XCTAssertTrue(r2.wheelNames.isEmpty)
        XCTAssertEqual(EnvironmentTool.suggested(receipt("/bin/ash: otool: not found")), ["macholib"])
        XCTAssertEqual(EnvironmentTool.suggested(receipt("radare2: not found")), ["r2"])
        XCTAssertTrue(r2.acceptsOutput("void fcn.00000000 (int64_t arg1) { x0 += 1\n return x0; }"))
        XCTAssertFalse(r2.acceptsOutput("void f() { x0 += 12; return x0; }"))
        XCTAssertFalse(r2.acceptsOutput("radare2 6.0.7"))
        XCTAssertFalse(r2.acceptsOutput("ERROR: Unknown command pdc"))
        XCTAssertTrue(r2.acceptsOutput("int f() { x0 = x0 + 1; return; }"))
    }
}
