import XCTest
@testable import EmailZeno

final class ClientConstructionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    func testRequiresAnApiKey() {
        XCTAssertThrowsError(try EmailZenoClient(apiKey: "")) { error in
            guard let ezError = error as? EmailZenoError else {
                return XCTFail("expected EmailZenoError, got \(error)")
            }
            XCTAssertTrue(ezError.message.contains("apiKey"))
        }
    }

    func testRejectsANonHttpsBaseUrlByDefault() {
        XCTAssertThrowsError(
            try EmailZenoClient(apiKey: "ec_test_EXAMPLE", baseURL: "http://app.emailzeno.com/api")
        ) { error in
            guard let ezError = error as? EmailZenoError else {
                return XCTFail("expected EmailZenoError, got \(error)")
            }
            XCTAssertTrue(ezError.message.lowercased().contains("https"))
        }
    }

    func testAllowsANonHttpsBaseUrlWhenAllowInsecureIsSet() async throws {
        MockURLProtocol.requestHandler = { _ in
            try jsonResponse(200, ["ok": true, "account_email": "a@example.com"])
        }
        let client = try EmailZenoClient(
            apiKey: "ec_test_EXAMPLE",
            baseURL: "http://localhost:8000/api",
            allowInsecure: true,
            session: MockURLProtocol.makeSession()
        )

        let result = try await client.ping()
        XCTAssertTrue(result.ok)
    }

    func testSendsTheBearerAuthHeaderOnEveryRequest() async throws {
        var capturedAuth: String?
        MockURLProtocol.requestHandler = { request in
            capturedAuth = request.value(forHTTPHeaderField: "Authorization")
            return try jsonResponse(200, ["credits_balance": 100])
        }
        let client = try EmailZenoClient(apiKey: "ec_test_EXAMPLE", session: MockURLProtocol.makeSession())

        _ = try await client.getUsage()

        XCTAssertEqual(capturedAuth, "Bearer ec_test_EXAMPLE")
    }
}
