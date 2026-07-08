import XCTest
@testable import EmailZeno

final class WaitForJobTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    private func makeClient() throws -> EmailZenoClient {
        try EmailZenoClient(apiKey: "ec_test_EXAMPLE", session: MockURLProtocol.makeSession())
    }

    func testResolvesWhenTheJobReachesCompleted() async throws {
        var calls = 0
        MockURLProtocol.requestHandler = { _ in
            calls += 1
            let status = calls < 3 ? "processing" : "completed"
            return try jsonResponse(200, ["job": ["id": 1, "status": status]])
        }
        let client = try makeClient()

        let job = try await client.waitForJob(jobId: "1", pollInterval: 0.005, timeout: 5)

        XCTAssertEqual(job.status, "completed")
        XCTAssertEqual(calls, 3)
    }

    func testThrowsWhenTheJobReachesFailed() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, ["job": ["id": 1, "status": "failed", "error_message": "boom"]])
        }
        let client = try makeClient()

        do {
            _ = try await client.waitForJob(jobId: "1", pollInterval: 0.005, timeout: 5)
            XCTFail("expected waitForJob to throw")
        } catch let error as EmailZenoError {
            XCTAssertTrue(error.message.contains("failed"))
        }
    }

    func testThrowsWhenTheJobReachesCancelled() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, ["job": ["id": 1, "status": "cancelled"]])
        }
        let client = try makeClient()

        do {
            _ = try await client.waitForJob(jobId: "1", pollInterval: 0.005, timeout: 5)
            XCTFail("expected waitForJob to throw")
        } catch let error as EmailZenoError {
            XCTAssertTrue(error.message.contains("cancelled"))
        }
    }

    func testHonorsTheMandatoryTimeoutInsteadOfPollingForever() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, ["job": ["id": 1, "status": "processing"]])
        }
        let client = try makeClient()

        do {
            _ = try await client.waitForJob(jobId: "1", pollInterval: 0.01, timeout: 0.035)
            XCTFail("expected waitForJob to throw")
        } catch let error as EmailZenoError {
            guard case .timeout = error else {
                return XCTFail("expected .timeout, got \(error)")
            }
        }
        // Bounded poll count: never an infinite loop for a job stuck non-terminal.
        XCTAssertLessThan(MockURLProtocol.requestCount, 10)
    }
}
