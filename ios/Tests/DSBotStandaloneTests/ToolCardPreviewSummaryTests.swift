import Foundation
import XCTest
@testable import DSBotStandalone

final class ToolCardPreviewSummaryTests: XCTestCase {
    private func activity(arguments: String = "", result: String = "", fileSummary: String? = nil) -> DSHToolActivity {
        DSHToolActivity(id: "one", callId: "one", sessionId: "test", turnId: "test",
                        toolName: "workspace_write", phase: "completed", arguments: arguments,
                        result: result, fileSummary: fileSummary, timestamp: Date(),
                        sequence: nil, callSequence: nil)
    }

    func testClosedToolCardRetainsConciseOrdinaryResult() {
        let item = activity(arguments: #"{"path":"report.txt"}"#, result: #"{"message":"已保存"}"#)
        XCTAssertEqual(ToolCardPreviewSummary.action(item), "写入 report.txt")
        XCTAssertEqual(ToolCardPreviewSummary.result(item), "已保存")
    }

    func testClosedToolCardDoesNotParseOrRetainHugePayloadPreview() {
        let huge = String(repeating: "😀", count: ToolCardPreviewSummary.parseLimit)
        let item = activity(arguments: huge, result: huge, fileSummary: "report.txt")
        XCTAssertEqual(ToolCardPreviewSummary.action(item), "写入 report.txt")
        XCTAssertEqual(ToolCardPreviewSummary.result(item), "输出较长，展开后查看预览")
        XCTAssertEqual(item.result, huge)
    }
    func testClosedToolCardShowsExplicitPurposeBeforeItsFileAction() {
        let item = activity(arguments: #"{"purpose":"生成鉴权审计报告","path":"report.txt"}"#,
                            result: #"{"message":"已保存"}"#)
        XCTAssertEqual(ToolCardPreviewSummary.action(item), "生成鉴权审计报告")
        XCTAssertEqual(ToolIntentPresenter.present(item).targetPill, "report.txt")
    }

}
