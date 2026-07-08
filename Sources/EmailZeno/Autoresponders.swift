/// Permission-gated autoresponder integration endpoints
/// (`autoresponders.view` / `autoresponders.push`; needs an OAuth-connected
/// ESP). See `sdks/CONTRACT.md` §2.
import Foundation

/// Namespace for `EmailZenoClient.autoresponders`. Accessed as
/// `client.autoresponders.listConnections()`, etc.
public final class AutorespondersNamespace: @unchecked Sendable {
    private weak var client: EmailZenoClient?

    init() {}

    /// Bound once by `EmailZenoClient.init` immediately after construction
    /// (two-phase init — the client cannot pass `self` to a stored property
    /// before its own initializer completes).
    func attach(client: EmailZenoClient) {
        self.client = client
    }

    private func requireClient() throws -> EmailZenoClient {
        guard let client else {
            throw EmailZenoError.api(message: "AutorespondersNamespace used without an attached client", status: nil, code: nil, body: nil)
        }
        return client
    }

    public func listConnections() async throws -> [AutoresponderConnection] {
        let client = try requireClient()
        return try await client.request(method: "GET", path: "/v1/autoresponders/connections", retryable: true)
    }

    public func listLists(connectionId: String) async throws -> [AutoresponderList] {
        guard !connectionId.isEmpty else {
            throw EmailZenoError.api(message: "connectionId is required", status: nil, code: nil, body: nil)
        }
        let client = try requireClient()
        return try await client.request(
            method: "GET",
            path: "/v1/autoresponders/connections/\(pathEscape(connectionId))/lists",
            retryable: true
        )
    }

    /// Never auto-retried — retrying would duplicate ESP writes (CONTRACT §5).
    public func pushJob(jobId: String, request: AutoresponderPushRequest) async throws -> AutoresponderPush {
        guard !jobId.isEmpty else {
            throw EmailZenoError.api(message: "jobId is required", status: nil, code: nil, body: nil)
        }
        let client = try requireClient()
        var body: [String: Any] = [
            "connection_id": request.connectionId,
            "list_id": request.listId,
        ]
        if let filters = request.filters {
            body["filters"] = filters.mapValues(jsonValueToAny)
        }
        if let tags = request.tags {
            body["tags"] = tags
        }
        return try await client.request(
            method: "POST",
            path: "/v1/autoresponders/jobs/\(pathEscape(jobId))/push",
            retryable: false,
            body: body
        )
    }

    public func getPush(id: String) async throws -> AutoresponderPush {
        guard !id.isEmpty else {
            throw EmailZenoError.api(message: "id is required", status: nil, code: nil, body: nil)
        }
        let client = try requireClient()
        return try await client.request(
            method: "GET",
            path: "/v1/autoresponders/pushes/\(pathEscape(id))",
            retryable: true
        )
    }
}

/// Unwraps a `JSONValue` into a plain `Any` for `JSONSerialization` request bodies.
private func jsonValueToAny(_ value: JSONValue) -> Any {
    switch value {
    case .string(let value): return value
    case .number(let value): return value
    case .bool(let value): return value
    case .object(let value): return value.mapValues(jsonValueToAny)
    case .array(let value): return value.map(jsonValueToAny)
    case .null: return NSNull()
    }
}
