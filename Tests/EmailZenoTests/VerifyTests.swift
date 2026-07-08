import XCTest
@testable import EmailZeno

final class VerifyTests: XCTestCase {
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

    func testReturnsAResultOnHappyPath() async throws {
        var capturedMethod: String?
        var capturedPath: String?
        MockURLProtocol.requestHandler = { request in
            capturedMethod = request.httpMethod
            capturedPath = request.url?.path
            return try jsonResponse(200, [
                "email": "someone@example.com",
                "status": "valid",
                "state": "deliverable",
                "flags": [],
                "credit_charged": 1,
            ])
        }
        let client = try makeClient()

        let result = try await client.verify(email: "someone@example.com")

        XCTAssertEqual(result.status, "valid")
        XCTAssertTrue(result.isValid)
        XCTAssertTrue(result.isDeliverable)
        XCTAssertFalse(result.isRisky)
        XCTAssertEqual(capturedMethod, "POST")
        XCTAssertEqual(capturedPath, "/api/v1/verify")
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    func testParsesReducedTestModeFieldsWithoutError() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, [
                "email": "someone@example.com",
                "status": "valid",
                "flags": [],
                "smtp_code": 250,
                "smtp_message": "OK",
                "mx_host": "mx.example.com",
                "duration_ms": 120,
                "test_mode": true,
                "credit_charged": 0,
                "credit_skip_reason": "test_mode",
            ])
        }
        let client = try makeClient()

        let result = try await client.verify(email: "someone@example.com")

        XCTAssertEqual(result.testMode, true)
        XCTAssertNil(result.qualityScore)
        XCTAssertNil(result.signals)
        // Emailable-compat aliases absent in test mode — still safe to access.
        XCTAssertNil(result.state)
        XCTAssertTrue(result.isValid)
    }

    func testRejectsAnEmptyEmailBeforeMakingARequest() async throws {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("should not perform a network request for an empty email")
            return try jsonResponse(200, [:])
        }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            XCTAssertTrue(error.message.lowercased().contains("non-empty"))
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testMapsHttp401ToAuthenticationError() async throws {
        MockURLProtocol.requestHandler = { _ in try jsonResponse(401, ["message": "invalid key"]) }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .authentication = error else {
                return XCTFail("expected .authentication, got \(error)")
            }
        }
    }

    func testMapsHttp402ToInsufficientCreditsErrorWithRequiredAndBalance() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(402, ["message": "no credits", "required": 5, "balance": 0])
        }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .insufficientCredits(_, _, _, _, let required, let balance) = error else {
                return XCTFail("expected .insufficientCredits, got \(error)")
            }
            XCTAssertEqual(required, 5)
            XCTAssertEqual(balance, 0)
        }
    }

    func testMapsHttp403ToPermissionErrorWithCode() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(403, ["message": "forbidden", "code": "missing_permission"])
        }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .permission = error else {
                return XCTFail("expected .permission, got \(error)")
            }
            XCTAssertEqual(error.code, "missing_permission")
        }
    }

    func testMapsHttp422ToValidationErrorWithFieldErrors() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(422, ["message": "invalid", "errors": ["email": ["not a valid email"]]])
        }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .validation(_, _, _, _, let errors) = error else {
                return XCTFail("expected .validation, got \(error)")
            }
            XCTAssertEqual(errors["email"], ["not a valid email"])
        }
    }

    func testMapsHttp429WithRetryAfter() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(429, ["message": "slow down"], headers: ["Retry-After": "3"])
        }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .rateLimit(_, _, _, _, let retryAfter) = error else {
                return XCTFail("expected .rateLimit, got \(error)")
            }
            XCTAssertEqual(retryAfter, 3)
        }
    }

    func testMapsHttp503ToServiceUnavailableError() async throws {
        MockURLProtocol.requestHandler = { _ in try jsonResponse(503, ["message": "engine down"]) }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .serviceUnavailable = error else {
                return XCTFail("expected .serviceUnavailable, got \(error)")
            }
        }
    }

    func testDoesNotRetryVerifyOn503CreditMutatingPost() async throws {
        MockURLProtocol.requestHandler = { _ in try jsonResponse(503, ["message": "engine down"]) }
        let client = try makeClient(maxRetries: 3)

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .serviceUnavailable = error else {
                return XCTFail("expected .serviceUnavailable, got \(error)")
            }
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    func testDoesNotRetryVerifyOnTransportTimeoutCreditMutatingPost() async throws {
        MockURLProtocol.requestHandler = { _ in throw URLError(.timedOut) }
        let client = try makeClient(maxRetries: 3)

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .timeout = error else {
                return XCTFail("expected .timeout, got \(error)")
            }
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    func testMapsANetworkFailureToConnectionError() async throws {
        MockURLProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
        let client = try makeClient()

        do {
            _ = try await client.verify(email: "someone@example.com")
            XCTFail("expected verify to throw")
        } catch let error as EmailZenoError {
            guard case .connection = error else {
                return XCTFail("expected .connection, got \(error)")
            }
        }
    }
}
