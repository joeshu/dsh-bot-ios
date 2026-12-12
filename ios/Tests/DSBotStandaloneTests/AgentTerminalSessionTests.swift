import Foundation
import XCTest
@testable import DSBotStandalone

final class AgentTerminalSessionTests: XCTestCase {
    func testWebTerminalCancelledBeforeOpenDoesNotReserveSlot() async throws {
        let terminal = ARM64GuestPTYWebTerminal(runtime: AgentTerminalFakeRuntime())
        let request = UUID().uuidString
        await terminal.cancelOpen(requestID: request)
        do {
            _ = try await terminal.open(requestID: request)
            XCTFail("Cancelled open reserved a PTY")
        } catch is CancellationError {}
        let id = try await terminal.open(requestID: UUID().uuidString)
        await terminal.close(sessionID: id)
    }

    func testWebPushWaitsForCreditAndDeliversTailBeforeExit() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let terminal = ARM64GuestPTYWebTerminal(runtime: runtime)
        let events = AsyncStream<String>.makeStream()
        await terminal.setPushHandler { method, payload in
            let count = payload["byteLength"] as? Int ?? 0
            events.continuation.yield("\(method):\(count)")
            if method == "native.web_terminal.exit" { events.continuation.finish() }
        }
        let id = try await terminal.open()
        let completed = expectation(description: "Ordered push frames")
        let receiver = Task {
            var frames: [String] = []
            for await event in events.stream {
                frames.append(event)
                if frames.count == 1 { await terminal.acknowledge(sessionID: id, bytes: 32768) }
            }
            completed.fulfill()
            return frames
        }
        await runtime.finishWithOutput(Data(repeating: 65, count: 40000))
        await terminal.acknowledge(sessionID: id, bytes: 32768)
        await fulfillment(of: [completed], timeout: 3)
        events.continuation.finish()
        let frames = await receiver.value
        XCTAssertEqual(frames, ["native.web_terminal.data:32768", "native.web_terminal.data:7232",
                                "native.web_terminal.exit:0"])
        await terminal.close(sessionID: id)
    }

    func testWebTerminalDrainsEveryPageBeforeExit() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let terminal = ARM64GuestPTYWebTerminal(runtime: runtime)
        let id = try await terminal.open()
        let expected = Data(repeating: 65, count: 80_000)
        await runtime.finishWithOutput(expected)
        var received = Data()
        var status: Int?
        for _ in 0..<4 {
            let page = try await terminal.read(sessionID: id)
            let encoded = try XCTUnwrap(page["output"] as? String)
            received.append(try XCTUnwrap(Data(base64Encoded: encoded)))
            if page["done"] as? Bool == true {
                status = page["exitCode"] as? Int
                break
            }
        }
        XCTAssertEqual(received, expected)
        XCTAssertEqual(status, 17)
        await terminal.close(sessionID: id)
    }

    func testFailedInitializationClosesOpenedPTY() async throws {
        let runtime = AgentTerminalFakeRuntime(failInitialization: true)
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)

        do {
            _ = try await sessions.open(sessionID: "bot-a")
            XCTFail("A failed initialization must not return a terminal ID")
        } catch {}

        let closeCount = await runtime.closeCount
        let remaining = await sessions.list()
        XCTAssertEqual(closeCount, 1)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testExitBeforeReadinessClosesPTY() async throws {
        let runtime = AgentTerminalFakeRuntime(exitDuringInitialization: true)
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)

        do {
            _ = try await sessions.open(sessionID: "bot-a")
            XCTFail("An exited shell must not be returned as ready")
        } catch {}

        let closeCount = await runtime.closeCount
        let remaining = await sessions.list()
        XCTAssertEqual(closeCount, 1)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testTerminalOperationsAreScopedToOwner() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)
        let terminalID = try await sessions.open(sessionID: "bot-a")

        do {
            _ = try await sessions.read(terminalID: terminalID, sessionID: "bot-b")
            XCTFail("Another owner must not read terminal output")
        } catch {}
        do {
            _ = try await sessions.exec(terminalID: terminalID, sessionID: "bot-b", command: "true")
            XCTFail("Another owner must not execute in the terminal")
        } catch {}
        do {
            _ = try await sessions.send(terminalID: terminalID, sessionID: "bot-b", input: "hello")
            XCTFail("Another owner must not send input")
        } catch {}

        let otherSessions = await sessions.list(sessionID: "bot-b")
        let deniedClose = await sessions.close(terminalID: terminalID, sessionID: "bot-b")
        let otherClosed = await sessions.closeAll(sessionID: "bot-b")
        let ownerSessions = await sessions.list(sessionID: "bot-a")
        XCTAssertTrue(otherSessions.isEmpty)
        XCTAssertFalse(deniedClose)
        XCTAssertEqual(otherClosed, 0)
        XCTAssertEqual(ownerSessions.count, 1)
        _ = await sessions.closeAll(sessionID: "bot-a")
    }

    func testCancellationClosesOnlyMatchingOwnerAndTurn() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)
        let first = try await sessions.open(sessionID: "bot-a")
        let second = try await sessions.open(sessionID: "bot-b")
        let command = Task {
            try await sessions.exec(terminalID: first, sessionID: "bot-a", command: "false", turnID: "turn-a")
        }
        for _ in 0..<100 {
            if await runtime.commandStarted { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        await sessions.cancel(sessionID: "bot-b", turnID: "turn-a")
        let beforeCancellation = await sessions.list(sessionID: "bot-a")
        XCTAssertEqual(beforeCancellation.count, 1)
        await sessions.cancel(sessionID: "bot-a", turnID: "turn-a")
        do {
            _ = try await command.value
            XCTFail("Cancelled command must not complete")
        } catch is CancellationError {} catch {
            XCTFail("Expected cancellation, got \(error)")
        }
        let remaining = await sessions.list(sessionID: "bot-b")
        XCTAssertEqual(remaining.map(\.terminalID), [second])
        _ = await sessions.closeAll()
    }

    func testCancellationBeforeExecPreventsDispatch() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)
        let terminalID = try await sessions.open(sessionID: "bot-a")
        await sessions.cancel(sessionID: "bot-a", turnID: "turn-a")
        do {
            _ = try await sessions.exec(terminalID: terminalID, sessionID: "bot-a", command: "false", turnID: "turn-a")
            XCTFail("A previously cancelled turn must not dispatch")
        } catch is CancellationError {} catch {
            XCTFail("Expected cancellation, got \(error)")
        }
        let started = await runtime.commandStarted
        XCTAssertFalse(started)
        _ = await sessions.closeAll()
    }

    func testExecWaitsForCompleteExitCodeAndExcludesConcurrentReads() async throws {
        let runtime = AgentTerminalFakeRuntime()
        let sessions = ARM64GuestPTYAgentSessions(runtime: runtime)
        let terminalID = try await sessions.open(sessionID: "bot-a")
        let command = Task {
            try await sessions.exec(terminalID: terminalID, sessionID: "bot-a", command: "false")
        }
        for _ in 0..<100 {
            if await runtime.commandStarted { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let started = await runtime.commandStarted
        XCTAssertTrue(started)
        do {
            _ = try await sessions.read(terminalID: terminalID, sessionID: "bot-a")
            XCTFail("Reading while a command owns the output must fail")
        } catch {}

        let result = try await command.value
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.exitCode, 17)
        XCTAssertTrue(result.output.contains("partial output"))
        _ = await sessions.closeAll(sessionID: "bot-a")
    }
}

private actor AgentTerminalFakeRuntime: LinuxPTYRuntime {
    private let failInitialization: Bool
    private let exitDuringInitialization: Bool
    private var continuations: [ARM64GuestPTYOwner: AsyncThrowingStream<ARM64GuestPTYEvent, Error>.Continuation] = [:]
    private(set) var closeCount = 0
    private(set) var commandStarted = false

    init(failInitialization: Bool = false, exitDuringInitialization: Bool = false) {
        self.failInitialization = failInitialization
        self.exitDuringInitialization = exitDuringInitialization
    }

    func finishWithOutput(_ bytes: Data) {
        for continuation in continuations.values {
            continuation.yield(.output(bytes))
            continuation.yield(.exited(17))
            continuation.finish()
        }
    }

    func validateBundledResources() async throws {}

    func openPTY(owner: ARM64GuestPTYOwner, rows: UInt16, columns: UInt16, timeoutSeconds: UInt64) async throws -> AsyncThrowingStream<ARM64GuestPTYEvent, Error> {
        let pair = AsyncThrowingStream<ARM64GuestPTYEvent, Error>.makeStream()
        continuations[owner] = pair.continuation
        return pair.stream
    }

    func sendInput(_ data: Data, owner: ARM64GuestPTYOwner) async throws {
        let text = String(decoding: data, as: UTF8.self)
        if let marker = match("DSBOT_READY_[A-Za-z0-9-]+", in: text) {
            if failInitialization { throw ARM64GuestPTYProtocolError.transportClosed }
            if exitDuringInitialization {
                continuations[owner]?.yield(.exited(2))
                continuations[owner]?.finish()
                return
            }
            continuations[owner]?.yield(.output(Data("\r\n\(marker)\r\n".utf8)))
        } else if let marker = match("DSBOT_DONE_[A-Za-z0-9-]+", in: text) {
            commandStarted = true
            continuations[owner]?.yield(.output(Data("partial output\n\(marker):".utf8)))
            let continuation = continuations[owner]
            Task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                continuation?.yield(.output(Data("17\r\n".utf8)))
            }
        }
    }

    func resize(owner: ARM64GuestPTYOwner, rows: UInt16, columns: UInt16) async throws {}

    func closePTY(owner: ARM64GuestPTYOwner) async {
        closeCount += 1
        continuations.removeValue(forKey: owner)?.finish()
    }

    func stop() async {}

    private func match(_ pattern: String, in text: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }
}
