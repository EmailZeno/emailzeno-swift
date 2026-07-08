import XCTest
@testable import EmailZeno

final class BulkAndJobsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    private func makeClient(maxRetries: Int = 2) throws -> EmailZenoClient {
        try EmailZenoClient(
            apiKey: "ec_test_EXAMPLE",
            maxRetries: maxRetries,
            session: MockURLProtocol.makeSession()
        )
    }

    // MARK: verifyBulk

    func testSplitsACsvStringIntoAnArrayBeforeSending() async throws {
        var capturedEmails: [String]?
        MockURLProtocol.requestHandler = { request in
            let body = try JSONSerialization.jsonObject(with: request.readableHTTPBody ?? Data()) as? [String: Any]
            capturedEmails = body?["emails"] as? [String]
            return try jsonResponse(202, ["job_id": 1, "id": "1", "email_count": 2, "status": "queued"])
        }
        let client = try makeClient()

        _ = try await client.verifyBulk("a@example.com\nb@example.com,c@example.com")

        XCTAssertEqual(capturedEmails, ["a@example.com", "b@example.com", "c@example.com"])
    }

    func testAcceptsAnArrayDirectly() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(202, ["job_id": 1, "id": "1", "email_count": 2, "status": "queued"])
        }
        let client = try makeClient()

        let result = try await client.verifyBulk(.list(["a@example.com", "b@example.com"]))

        XCTAssertEqual(result.bulkJob?.jobId, 1)
    }

    func testRejectsEmptyEmailListsClientSide() async throws {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("should not perform a network request for an empty list")
            return try jsonResponse(202, [:])
        }
        let client = try makeClient()

        do {
            _ = try await client.verifyBulk(.list([]))
            XCTFail("expected verifyBulk to throw")
        } catch let error as EmailZenoError {
            XCTAssertTrue(error.message.contains("must not be empty"))
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testRejectsMoreThan100000EmailsClientSide() async throws {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("should not perform a network request for an oversized list")
            return try jsonResponse(202, [:])
        }
        let client = try makeClient()
        let emails = (0..<100_001).map { "user\($0)@example.com" }

        do {
            _ = try await client.verifyBulk(.list(emails))
            XCTFail("expected verifyBulk to throw")
        } catch let error as EmailZenoError {
            XCTAssertTrue(error.message.contains("100000"))
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testParsesTheTestModeInlinedResultShape() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, [
                "status": "completed",
                "email_count": 1,
                "results": [["email": "a@example.com", "status": "valid", "flags": [], "test_mode": true]],
                "test_mode": true,
            ])
        }
        let client = try makeClient()

        let result = try await client.verifyBulk(.list(["a@example.com"]))

        XCTAssertTrue(result.isTestMode)
        XCTAssertEqual(result.testModeResult?.results.first?.isValid, true)
    }

    func testDoesNotRetryVerifyBulkOn503CreditMutatingPost() async throws {
        MockURLProtocol.requestHandler = { _ in try jsonResponse(503, ["message": "engine down"]) }
        let client = try makeClient(maxRetries: 3)

        do {
            _ = try await client.verifyBulk(.list(["a@example.com"]))
            XCTFail("expected verifyBulk to throw")
        } catch let error as EmailZenoError {
            guard case .serviceUnavailable = error else {
                return XCTFail("expected .serviceUnavailable, got \(error)")
            }
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    // MARK: getJob / listJobs / getJobResults

    func testUnwrapsTheJobEnvelope() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, ["job": ["id": 42, "status": "processing", "total_emails": 10, "processed_emails": 3]])
        }
        let client = try makeClient()

        let job = try await client.getJob(id: "42")

        XCTAssertEqual(job.id.stringValue, "42")
        XCTAssertEqual(job.status, "processing")
    }

    func testRetriesGetJobOnATransient503UpToMaxRetries() async throws {
        var calls = 0
        MockURLProtocol.requestHandler = { _ in
            calls += 1
            if calls < 3 { return try jsonResponse(503, ["message": "engine down"]) }
            return try jsonResponse(200, ["job": ["id": 1, "status": "completed"]])
        }
        let client = try makeClient(maxRetries: 3)

        let job = try await client.getJob(id: "1")

        XCTAssertEqual(job.status, "completed")
        XCTAssertEqual(calls, 3)
    }

    func testGetJobResultsRowsDecodeAndExposeHelpers() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, [
                "data": [["email": "a@example.com", "status": "valid", "state": "deliverable", "flags": []]],
                "meta": ["current_page": 1, "total": 1],
            ])
        }
        let client = try makeClient()

        let page = try await client.getJobResults(id: "1")

        XCTAssertEqual(page.data.first?.isDeliverable, true)
    }

    // MARK: exportJobResults

    func testExportJobResultsReturnsTheRawCsvBodyAsAString() async throws {
        let csv = "email,status\na@example.com,valid\n"
        MockURLProtocol.requestHandler = { _ in
            (200, ["Content-Type": "text/csv"], Data(csv.utf8))
        }
        let client = try makeClient()

        let body = try await client.exportJobResults(id: "1")

        XCTAssertEqual(body, csv)
    }
}

extension URLRequest {
    /// `httpBody` is nil for requests routed through `URLProtocol` in some
    /// URLSession versions; the body instead arrives via `httpBodyStream`.
    /// This reads either.
    var readableHTTPBody: Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
