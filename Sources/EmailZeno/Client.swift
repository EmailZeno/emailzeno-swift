/// EmailZeno client — method surface per `sdks/CONTRACT.md` §2, retry
/// policy per §5 (GET-only, load-bearing — do not relax).
import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public let sdkVersion = "0.1.0"
public let defaultBaseURL = "https://app.emailzeno.com/api"
public let defaultTimeout: TimeInterval = 15
public let defaultBulkTimeout: TimeInterval = 60
public let defaultMaxRetries = 2
public let defaultBackoffBaseMs: UInt64 = 250

/// `waitForJob` polling defaults (CONTRACT §6 — mandatory timeout, never infinite).
public let defaultPollInterval: TimeInterval = 2
public let defaultWaitTimeout: TimeInterval = 300

private let terminalStatuses: Set<String> = ["completed", "failed", "cancelled"]

/// Splits a CSV/newline-delimited convenience string into a trimmed,
/// non-empty email array — SDK-side only; the server rejects a raw string.
func splitCSVEmails(_ csv: String) -> [String] {
    csv
        .split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "," })
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

/// Source of emails accepted by `verifyBulk` — an array (≤100000) or a CSV
/// string convenience, split client-side before sending (CONTRACT §2).
public enum EmailBulkInput: Sendable {
    case list([String])
    case csv(String)

    var emails: [String] {
        switch self {
        case .list(let emails): return emails
        case .csv(let csv): return splitCSVEmails(csv)
        }
    }
}

extension EmailBulkInput: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: String...) {
        self = .list(elements)
    }
}

extension EmailBulkInput: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self = .csv(value)
    }
}

/// Query parameters for `listJobs`.
public struct ListJobsParams: Sendable {
    public var status: String?
    public var since: String?
    public var page: Int
    public var perPage: Int

    public init(status: String? = nil, since: String? = nil, page: Int = 1, perPage: Int = 20) {
        self.status = status
        self.since = since
        self.page = page
        self.perPage = perPage
    }
}

/// Official EmailZeno client.
///
/// ```swift
/// let client = EmailZenoClient(apiKey: "ec_live_...")
/// let result = try await client.verify(email: "someone@example.com")
/// ```
public final class EmailZenoClient: @unchecked Sendable {
    private let apiKey: String
    private let baseURL: URL
    private let timeout: TimeInterval
    private let bulkTimeout: TimeInterval
    private let maxRetries: Int
    private let userAgent: String
    private let session: URLSession

    /// Namespace for permission-gated autoresponder integration endpoints.
    public let autoresponders: AutorespondersNamespace

    /// - Parameters:
    ///   - apiKey: Required. Prefix `ec_live_` (production) or `ec_test_` (test mode).
    ///   - baseURL: Default `https://app.emailzeno.com/api`. Must be `https://` unless `allowInsecure` is true.
    ///   - timeout: Per-request timeout in seconds. Default 15.
    ///   - bulkTimeout: Timeout in seconds for `verifyBulk` submits. Default 60.
    ///   - maxRetries: Max retry attempts for idempotent GETs only. Default 2.
    ///   - allowInsecure: Allow a non-https `baseURL`. Not recommended — the Bearer key would ride an insecure scheme.
    ///   - userAgent: Overrides the default `emailzeno-swift/<version>` User-Agent.
    ///   - session: Injectable `URLSession`, primarily for testing (e.g. with a mock `URLProtocol`).
    /// Throws `EmailZenoError.api` if `apiKey` is empty, `baseURL` is not a
    /// valid URL, or `baseURL` is non-https and `allowInsecure` is false.
    public init(
        apiKey: String,
        baseURL: String = defaultBaseURL,
        timeout: TimeInterval = defaultTimeout,
        bulkTimeout: TimeInterval = defaultBulkTimeout,
        maxRetries: Int = defaultMaxRetries,
        allowInsecure: Bool = false,
        userAgent: String? = nil,
        session: URLSession = .shared
    ) throws {
        guard !apiKey.isEmpty else {
            throw EmailZenoError.api(message: "apiKey is required", status: nil, code: nil, body: nil)
        }
        guard let url = URL(string: baseURL) else {
            throw EmailZenoError.api(message: "baseURL is not a valid URL: \(baseURL)", status: nil, code: nil, body: nil)
        }
        if url.scheme?.lowercased() != "https" && !allowInsecure {
            throw EmailZenoError.api(
                message: "Refusing to use non-https baseURL \"\(baseURL)\" — pass allowInsecure: true to override (not recommended, leaks the Bearer key over an insecure scheme).",
                status: nil,
                code: nil,
                body: nil
            )
        }
        self.apiKey = apiKey
        self.baseURL = url
        self.timeout = timeout
        self.bulkTimeout = bulkTimeout
        self.maxRetries = maxRetries
        self.userAgent = userAgent ?? "emailzeno-swift/\(sdkVersion)"
        self.session = session
        self.autoresponders = AutorespondersNamespace()
        self.autoresponders.attach(client: self)
    }

    // MARK: - Core methods

    /// Credit-mutating → never auto-retried (CONTRACT §5).
    public func verify(email: String, deepProbe: Bool = false) async throws -> VerifyResult {
        guard !email.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw EmailZenoError.api(message: "email must be a non-empty string", status: nil, code: nil, body: nil)
        }
        return try await request(
            method: "POST",
            path: "/v1/verify",
            retryable: false,
            body: ["email": email, "deep_probe": deepProbe]
        )
    }

    /// Submit a bulk verification job. `input` is an array (≤100000 entries)
    /// or a CSV string, split SDK-side before sending — the server rejects a
    /// raw string (422). Credit-mutating → never auto-retried.
    ///
    /// Returns a `BulkJob` handle in live mode (HTTP 202, no `results`), or an
    /// inlined completed result in test mode (`ec_test_` keys) — see CONTRACT §11.
    public func verifyBulk(_ input: EmailBulkInput, deepProbe: Bool = false) async throws -> VerifyBulkResponse {
        let emails = input.emails
        guard !emails.isEmpty else {
            throw EmailZenoError.api(message: "emails must not be empty", status: nil, code: nil, body: nil)
        }
        guard emails.count <= 100_000 else {
            throw EmailZenoError.api(message: "emails must not exceed 100000 entries", status: nil, code: nil, body: nil)
        }
        return try await request(
            method: "POST",
            path: "/v1/verify/bulk",
            retryable: false,
            body: ["emails": emails, "deep_probe": deepProbe],
            timeoutOverride: bulkTimeout
        )
    }

    public func getJob(id: String) async throws -> JobStatus {
        let envelope: JobStatusEnvelope = try await request(
            method: "GET",
            path: "/v1/jobs/\(pathEscape(id))",
            retryable: true
        )
        return envelope.job
    }

    public func listJobs(_ params: ListJobsParams = ListJobsParams()) async throws -> JobListResponse {
        var query: [String: String?] = [
            "page": String(params.page),
            "per_page": String(params.perPage),
        ]
        query["status"] = params.status
        query["since"] = params.since
        return try await request(method: "GET", path: "/v1/jobs", retryable: true, query: query)
    }

    public func getJobResults(id: String, page: Int = 1, perPage: Int = 50) async throws -> JobResultsResponse {
        try await request(
            method: "GET",
            path: "/v1/jobs/\(pathEscape(id))/results",
            retryable: true,
            query: ["page": String(page), "per_page": String(perPage)]
        )
    }

    /// Returns the raw CSV export body as a string.
    public func exportJobResults(id: String) async throws -> String {
        let data = try await requestRaw(
            method: "GET",
            path: "/v1/jobs/\(pathEscape(id))/results/export",
            retryable: true
        )
        return String(decoding: data, as: UTF8.self)
    }

    public func ping() async throws -> PingResult {
        try await request(method: "GET", path: "/v1/ping", retryable: true)
    }

    public func getUsage() async throws -> Usage {
        try await request(method: "GET", path: "/v1/usage", retryable: true)
    }

    public func getUsageSeries(days: Int = 30) async throws -> UsageSeries {
        try await request(method: "GET", path: "/v1/usage/series", retryable: true, query: ["days": String(days)])
    }

    /// Polls `getJob(id:)` until a terminal state. Exits on ANY terminal state
    /// (`completed`, `failed`, `cancelled`) — returns on `completed`, throws
    /// on `failed`/`cancelled`. Caps total polls via a mandatory `timeout`
    /// (a failed job never reaches `completed`, so this never polls forever).
    public func waitForJob(
        jobId: String,
        pollInterval: TimeInterval = defaultPollInterval,
        timeout: TimeInterval = defaultWaitTimeout
    ) async throws -> JobStatus {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let job = try await getJob(id: jobId)
            let status = job.status
            if terminalStatuses.contains(status) {
                if status == "failed" || status == "cancelled" {
                    let suffix = job.errorMessage.map { ": \($0)" } ?? ""
                    throw EmailZenoError.api(
                        message: "Job \(jobId) ended with status \"\(status)\"\(suffix)",
                        status: nil,
                        code: nil,
                        body: nil
                    )
                }
                return job
            }
            if Date().addingTimeInterval(pollInterval) > deadline {
                throw EmailZenoError.timeout(
                    message: "Timed out waiting for job \(jobId) after \(timeout)s (last status: \(status))"
                )
            }
            try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
    }

    // MARK: - Internal transport

    /// Generic decode wrapper around `requestRaw`. `T` must tolerate absent
    /// fields via optionals — see the model definitions in `Models.swift`.
    func request<T: Decodable>(
        method: String,
        path: String,
        retryable: Bool,
        query: [String: String?] = [:],
        body: [String: Any]? = nil,
        timeoutOverride: TimeInterval? = nil
    ) async throws -> T {
        let data = try await requestRaw(
            method: method,
            path: path,
            retryable: retryable,
            query: query,
            body: body,
            timeoutOverride: timeoutOverride
        )
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw EmailZenoError.api(
                message: "Failed to decode response for \(path): \(error)",
                status: nil,
                code: nil,
                body: nil
            )
        }
    }

    /// Performs the request with retry policy applied, returning the raw
    /// response body bytes. Retry is attempted only when `retryable` is true
    /// (idempotent GETs) — see CONTRACT §5.
    func requestRaw(
        method: String,
        path: String,
        retryable: Bool,
        query: [String: String?] = [:],
        body: [String: Any]? = nil,
        timeoutOverride: TimeInterval? = nil
    ) async throws -> Data {
        let attempts = retryable ? maxRetries + 1 : 1
        var lastError: Error?

        for attempt in 0..<attempts {
            do {
                return try await EmailZenoClient.performRequest(
                    session: session,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    userAgent: userAgent,
                    method: method,
                    path: path,
                    query: query,
                    body: body,
                    timeout: timeoutOverride ?? timeout
                )
            } catch {
                lastError = error
                guard retryable, EmailZenoClient.isRetryable(error), attempt < attempts - 1 else {
                    throw error
                }
                let delayMs = EmailZenoClient.computeDelayMs(error: error, attempt: attempt)
                try await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
        }

        // Unreachable in practice — attempts >= 1 always returns or throws above.
        throw lastError ?? EmailZenoError.api(message: "Request failed", status: nil, code: nil, body: nil)
    }

    private static func isRetryable(_ error: Error) -> Bool {
        guard let ezError = error as? EmailZenoError else { return false }
        switch ezError {
        case .rateLimit, .serviceUnavailable:
            return true
        case .api(_, let status, _, _):
            if let status, status >= 500 { return true }
            return false
        default:
            return false
        }
    }

    private static func computeDelayMs(error: Error, attempt: Int) -> UInt64 {
        if let ezError = error as? EmailZenoError, case .rateLimit(_, _, _, _, let retryAfter) = ezError,
            let retryAfter {
            return UInt64(max(0, retryAfter) * 1000)
        }
        return defaultBackoffBaseMs * UInt64(1 << attempt)
    }

    /// Builds and executes a single HTTP attempt, mapping transport/HTTP
    /// errors to `EmailZenoError`. Static + parameterized so the
    /// `AutorespondersNamespace` can reuse it without holding a strong
    /// reference cycle back to `EmailZenoClient`.
    static func performRequest(
        session: URLSession,
        baseURL: URL,
        apiKey: String,
        userAgent: String,
        method: String,
        path: String,
        query: [String: String?],
        body: [String: Any]?,
        timeout: TimeInterval
    ) async throws -> Data {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(String(path.dropFirst(path.hasPrefix("/") ? 1 : 0))),
            resolvingAgainstBaseURL: false
        )
        let queryItems = query.compactMap { key, value -> URLQueryItem? in
            guard let value else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let url = components?.url else {
            throw EmailZenoError.api(message: "Failed to build request URL for \(path)", status: nil, code: nil, body: nil)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            if urlError.code == .timedOut {
                throw EmailZenoError.timeout(message: "Request to \(path) timed out after \(timeout)s")
            }
            throw EmailZenoError.connection(message: "Failed to reach \(baseURL.absoluteString)", underlying: urlError)
        } catch {
            throw EmailZenoError.connection(message: "Failed to reach \(baseURL.absoluteString)", underlying: nil)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw EmailZenoError.connection(message: "Received a non-HTTP response from \(baseURL.absoluteString)", underlying: nil)
        }

        if (200..<300).contains(httpResponse.statusCode) {
            return data
        }

        let parsedBody = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        let message = parsedBody?["message"].flatMap { if case .string(let value) = $0 { return value } else { return nil } }
            ?? "Request failed with status \(httpResponse.statusCode)"
        let code = parsedBody?["code"].flatMap { if case .string(let value) = $0 { return value } else { return nil } }
        let retryAfter = parseRetryAfter(httpResponse.value(forHTTPHeaderField: "Retry-After"))

        throw mapErrorResponse(status: httpResponse.statusCode, message: message, code: code, body: parsedBody, retryAfter: retryAfter)
    }
}

/// Extracts a `Double` from a `JSONValue`, if it holds a number.
private func doubleValue(_ value: JSONValue?) -> Double? {
    guard case .number(let number) = value else { return nil }
    return number
}

/// Maps an HTTP error response to the appropriate `EmailZenoError` case (CONTRACT §4).
private func mapErrorResponse(status: Int, message: String, code: String?, body: [String: JSONValue]?, retryAfter: Double?) -> EmailZenoError {
    switch status {
    case 401:
        return .authentication(message: message, status: status, code: code, body: body)
    case 402:
        let required = doubleValue(body?["required"])
        let balance = doubleValue(body?["balance"])
        return .insufficientCredits(message: message, status: status, code: code, body: body, required: required, balance: balance)
    case 403:
        return .permission(message: message, status: status, code: code, body: body)
    case 422:
        var errors: [String: [String]] = [:]
        if case .object(let fieldErrors)? = body?["errors"] {
            for (field, value) in fieldErrors {
                if case .array(let messages) = value {
                    errors[field] = messages.compactMap { if case .string(let string) = $0 { return string } else { return nil } }
                }
            }
        }
        return .validation(message: message, status: status, code: code, body: body, errors: errors)
    case 429:
        return .rateLimit(message: message, status: status, code: code, body: body, retryAfter: retryAfter)
    case 503, 504:
        return .serviceUnavailable(message: message, status: status, code: code, body: body)
    default:
        return .api(message: message, status: status, code: code, body: body)
    }
}

private func parseRetryAfter(_ headerValue: String?) -> Double? {
    guard let headerValue else { return nil }
    if let seconds = Double(headerValue) { return seconds }
    return nil
}

/// URL path-segment escaping for job/connection/push identifiers.
func pathEscape(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
}
