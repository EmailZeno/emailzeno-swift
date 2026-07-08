/// Response models for the EmailZeno SDK.
///
/// Status/state/quality vocabularies are modeled as plain `String` (not
/// closed enums) so an unrecognized value never fails decoding —
/// forward-compat per `sdks/CONTRACT.md` §3. Fields beyond the test-mode
/// reduced core are `Optional` so `ec_test_` responses (§11) decode cleanly.
import Foundation

/// One entry in `VerifyResult.signals[]` — always an array, never a flat object.
public struct VerifySignal: Codable, Sendable {
    public let key: String
    public let label: String
    public let kind: String
    public let detail: String?

    public init(key: String, label: String, kind: String, detail: String? = nil) {
        self.key = key
        self.label = label
        self.kind = kind
        self.detail = detail
    }
}

/// Mirrors the single-verify **live-mode** response (both v1 core and
/// Emailable-compat aliases). Test mode (`ec_test_` keys) returns only the
/// reduced core set (`email, status, flags, smtp_code, smtp_message,
/// mx_host, duration_ms, credit_charged, credit_skip_reason`) plus
/// `test_mode: true` — every field beyond that core is optional here.
public struct VerifyResult: Codable, Sendable {
    // --- v1 core ---
    public let email: String
    /// `valid | catch_all | role_based | disposable | invalid | no_mx | bad_syntax | unknown | greylisted | deferred`
    public let status: String
    public let flags: [String]
    public let smtpCode: Int?
    public let smtpMessage: String?
    public let mxHost: String?
    public let durationMs: Double?
    public let qualityScore: Double?
    /// `excellent | good | risky | poor`
    public let qualityBand: String?
    public let mxProvider: String?
    public let isFreeMailbox: Bool?
    public let signals: [VerifySignal]?
    public let creditCharged: Double?
    public let creditSkipReason: String?

    // --- Emailable-compat aliases (additive) ---
    /// `deliverable | undeliverable | risky | unknown`
    public let state: String?
    public let reason: String?
    public let score: Double?
    public let free: Bool?
    public let role: Bool?
    public let disposable: Bool?
    public let acceptAll: Bool?
    public let mailboxFull: Bool?
    public let smtpProvider: String?
    public let didYouMean: String?
    public let domain: String?
    public let user: String?
    public let mxRecord: String?
    public let duration: Double?

    // --- test-mode discriminator ---
    public let testMode: Bool?

    enum CodingKeys: String, CodingKey {
        case email, status, flags
        case smtpCode = "smtp_code"
        case smtpMessage = "smtp_message"
        case mxHost = "mx_host"
        case durationMs = "duration_ms"
        case qualityScore = "quality_score"
        case qualityBand = "quality_band"
        case mxProvider = "mx_provider"
        case isFreeMailbox = "is_free_mailbox"
        case signals
        case creditCharged = "credit_charged"
        case creditSkipReason = "credit_skip_reason"
        case state, reason, score, free, role, disposable
        case acceptAll = "accept_all"
        case mailboxFull = "mailbox_full"
        case smtpProvider = "smtp_provider"
        case didYouMean = "did_you_mean"
        case domain, user
        case mxRecord = "mx_record"
        case duration
        case testMode = "test_mode"
    }

    /// `state == "deliverable"`
    public var isDeliverable: Bool { state == "deliverable" }
    /// `state == "risky"`
    public var isRisky: Bool { state == "risky" }
    /// `status == "valid"`
    public var isValid: Bool { status == "valid" }
}

/// Canonical SDK job status vocabulary. Non-terminal: `queued`, `pending`, `processing`.
public enum JobStatusValue: String, Sendable {
    case queued, pending, processing, completed, failed, cancelled
}

/// Terminal job statuses per CONTRACT §2 — a value outside these three is non-terminal.
private let terminalJobStatuses: Set<String> = ["completed", "failed", "cancelled"]

/// True when `status` is one of the terminal job states.
public func isTerminalJobStatus(_ status: String) -> Bool {
    terminalJobStatuses.contains(status)
}

/// `BulkJob` — HTTP 202 submit response (live mode). No `results`.
/// The 202 body hardcodes `status: "queued"`, but the first `getJob` poll
/// may return `pending` (the persisted row status) — both are non-terminal.
public struct BulkJob: Codable, Sendable {
    public let jobId: Int
    /// String alias of `jobId`.
    public let id: String
    public let emailCount: Int
    public let status: String
    public let message: String?
    public let creditsUsed: Double?

    enum CodingKeys: String, CodingKey {
        case jobId = "job_id"
        case id
        case emailCount = "email_count"
        case status, message
        case creditsUsed = "credits_used"
    }
}

/// Inlined completed-bulk shape returned by test-mode keys instead of a
/// `BulkJob` handle: `{ status: "completed", email_count, results, test_mode: true }`.
/// No `job_id`, not a 202.
public struct BulkJobTestModeResult: Codable, Sendable {
    public let status: String
    public let emailCount: Int
    public let results: [VerifyResult]
    public let testMode: Bool

    enum CodingKeys: String, CodingKey {
        case status
        case emailCount = "email_count"
        case results
        case testMode = "test_mode"
    }
}

/// Either a live 202 job handle or an inlined test-mode completed result
/// (CONTRACT §11). Discriminate with `isTestMode` / `bulkJob` / `testModeResult`.
public enum VerifyBulkResponse: Codable, Sendable {
    case job(BulkJob)
    case testMode(BulkJobTestModeResult)

    public init(from decoder: Decoder) throws {
        // Discriminate on `test_mode: true` — present only on the inlined
        // test-mode shape, never on the live 202 job handle (CONTRACT §11).
        let container = try decoder.singleValueContainer()
        if let testModeResult = try? container.decode(BulkJobTestModeResult.self), testModeResult.testMode {
            self = .testMode(testModeResult)
            return
        }
        let job = try container.decode(BulkJob.self)
        self = .job(job)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .job(let job): try container.encode(job)
        case .testMode(let result): try container.encode(result)
        }
    }

    public var isTestMode: Bool {
        if case .testMode = self { return true }
        return false
    }

    /// The `BulkJob` handle, if this is a live-mode response.
    public var bulkJob: BulkJob? {
        if case .job(let job) = self { return job }
        return nil
    }

    /// The inlined test-mode result, if this is a test-mode response.
    public var testModeResult: BulkJobTestModeResult? {
        if case .testMode(let result) = self { return result }
        return nil
    }
}

/// `getJob(id)` result — server envelopes as `{ job: {...} }`; the client
/// unwraps this so callers receive the inner object directly.
public struct JobStatus: Codable, Sendable {
    public let id: JSONValue
    public let status: String
    public let totalEmails: Int?
    public let processedEmails: Int?
    public let progressPct: Double?
    public let summary: [String: JSONValue]?
    public let queuedAt: String?
    public let startedAt: String?
    public let completedAt: String?
    public let durationSeconds: Double?
    public let creditsConsumed: Double?
    public let errorMessage: String?
    public let createdAt: String?
    public let fileUpload: JSONValue?

    enum CodingKeys: String, CodingKey {
        case id, status
        case totalEmails = "total_emails"
        case processedEmails = "processed_emails"
        case progressPct = "progress_pct"
        case summary
        case queuedAt = "queued_at"
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case durationSeconds = "duration_seconds"
        case creditsConsumed = "credits_consumed"
        case errorMessage = "error_message"
        case createdAt = "created_at"
        case fileUpload = "file_upload"
    }
}

/// Raw envelope shape returned by `GET /v1/jobs/{id}` before unwrapping.
struct JobStatusEnvelope: Codable {
    let job: JobStatus
}

public struct PaginationMeta: Codable, Sendable {
    public let currentPage: Int?
    public let perPage: Int?
    public let total: Int?
    public let lastPage: Int?

    enum CodingKeys: String, CodingKey {
        case currentPage = "current_page"
        case perPage = "per_page"
        case total
        case lastPage = "last_page"
    }
}

/// Paginated list of jobs from `listJobs`.
public struct JobListResponse: Codable, Sendable {
    public let data: [JobStatus]
    public let meta: PaginationMeta?
}

/// Per-email row from `getJobResults` — same field vocabulary as `VerifyResult`.
public typealias JobResultRow = VerifyResult

/// Paginated list of job result rows from `getJobResults`.
public struct JobResultsResponse: Codable, Sendable {
    public let data: [JobResultRow]
    public let meta: PaginationMeta?
}

/// `ping()` response.
public struct PingResult: Codable, Sendable {
    public let ok: Bool
    public let accountEmail: String?
    public let accountName: String?
    public let creditsBalance: Double?
    public let apiKeyLabel: String?
    public let apiKeyIsPublic: Bool?

    enum CodingKeys: String, CodingKey {
        case ok
        case accountEmail = "account_email"
        case accountName = "account_name"
        case creditsBalance = "credits_balance"
        case apiKeyLabel = "api_key_label"
        case apiKeyIsPublic = "api_key_is_public"
    }
}

public struct UsagePlan: Codable, Sendable {
    public let name: String
    public let code: String
    public let billingPeriod: String?

    enum CodingKeys: String, CodingKey {
        case name, code
        case billingPeriod = "billing_period"
    }
}

public struct UsageDailyQuota: Codable, Sendable {
    public let limit: Int?
    public let used: Int
    public let remaining: Int?
}

/// `getUsage()` response.
public struct Usage: Codable, Sendable {
    public let creditsBalance: Double
    public let plan: UsagePlan?
    public let dailyQuota: UsageDailyQuota?

    enum CodingKeys: String, CodingKey {
        case creditsBalance = "credits_balance"
        case plan
        case dailyQuota = "daily_quota"
    }
}

/// `getUsageSeries()` daily point.
public struct UsageSeriesPoint: Codable, Sendable {
    public let date: String
    public let verifications: Int?
    public let pushes: Int?
}

/// Wire response for `getUsageSeries` — a bare JSON array of daily points.
public typealias UsageSeries = [UsageSeriesPoint]

// --- Autoresponders ---

public struct AutoresponderConnection: Codable, Sendable {
    public let id: JSONValue
    public let provider: String?
    public let name: String?
    public let status: String?
}

public struct AutoresponderList: Codable, Sendable {
    public let id: JSONValue
    public let name: String?
    public let subscriberCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name
        case subscriberCount = "subscriber_count"
    }
}

public struct AutoresponderPush: Codable, Sendable {
    public let id: JSONValue
    public let jobId: JSONValue?
    public let connectionId: JSONValue?
    public let listId: JSONValue?
    public let status: String?

    enum CodingKeys: String, CodingKey {
        case id
        case jobId = "job_id"
        case connectionId = "connection_id"
        case listId = "list_id"
        case status
    }
}

/// Request parameters for `autoresponders.pushJob`. `filters`/`tags` are a
/// documented no-op passthrough for Emailable copy-paste compat where unused.
public struct AutoresponderPushRequest: Sendable {
    public let connectionId: String
    public let listId: String
    public let filters: [String: JSONValue]?
    public let tags: [String]?

    public init(connectionId: String, listId: String, filters: [String: JSONValue]? = nil, tags: [String]? = nil) {
        self.connectionId = connectionId
        self.listId = listId
        self.filters = filters
        self.tags = tags
    }
}

// --- JSON passthrough helper ---

/// A minimal `Codable` box for JSON values whose shape isn't modeled
/// (e.g. `file_upload`, autoresponder ids that may be int or string).
/// Used only where the server contract is intentionally loose.
public enum JSONValue: Codable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// String representation regardless of the underlying JSON type
    /// (useful for path segments, since job/connection ids may be int or string).
    public var stringValue: String {
        switch self {
        case .string(let value): return value
        case .number(let value):
            return value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
        case .bool(let value): return String(value)
        case .object, .array, .null: return ""
        }
    }
}
