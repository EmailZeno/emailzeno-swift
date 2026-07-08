/// Error taxonomy for the EmailZeno SDK.
///
/// Every API error is *thrown*, never returned. All cases carry at least a
/// `message`; some carry a server `code`. See `sdks/CONTRACT.md` section 4
/// for the canonical mapping this module implements.
import Foundation

/// Errors thrown by the EmailZeno SDK.
public enum EmailZenoError: Error, CustomStringConvertible, Sendable {
    /// HTTP 401 — invalid or missing API key.
    case authentication(message: String, status: Int?, code: String?, body: [String: JSONValue]?)
    /// HTTP 402 — account lacks credits for the request.
    case insufficientCredits(message: String, status: Int?, code: String?, body: [String: JSONValue]?, required: Double?, balance: Double?)
    /// HTTP 403 — the API key lacks a required permission.
    case permission(message: String, status: Int?, code: String?, body: [String: JSONValue]?)
    /// HTTP 422 — request failed server-side validation.
    case validation(message: String, status: Int?, code: String?, body: [String: JSONValue]?, errors: [String: [String]])
    /// HTTP 429 — rate limit exceeded. `retryAfter` from the `Retry-After` header, if present.
    case rateLimit(message: String, status: Int?, code: String?, body: [String: JSONValue]?, retryAfter: Double?)
    /// HTTP 503/504 — engine/SMTP unavailable, or upstream timeout mapped from 504.
    case serviceUnavailable(message: String, status: Int?, code: String?, body: [String: JSONValue]?)
    /// Client-side request timeout (transport/read timeout).
    case timeout(message: String)
    /// Transport/connection failure (DNS, TCP refused, TLS, etc).
    case connection(message: String, underlying: (any Error & Sendable)?)
    /// Any other 4xx/5xx status, or a client-side validation error raised before the request is sent.
    case api(message: String, status: Int?, code: String?, body: [String: JSONValue]?)

    /// Human-readable message, common to every case.
    public var message: String {
        switch self {
        case .authentication(let message, _, _, _): return message
        case .insufficientCredits(let message, _, _, _, _, _): return message
        case .permission(let message, _, _, _): return message
        case .validation(let message, _, _, _, _): return message
        case .rateLimit(let message, _, _, _, _): return message
        case .serviceUnavailable(let message, _, _, _): return message
        case .timeout(let message): return message
        case .connection(let message, _): return message
        case .api(let message, _, _, _): return message
        }
    }

    /// HTTP status code, if the error originated from an API response.
    public var status: Int? {
        switch self {
        case .authentication(_, let status, _, _): return status
        case .insufficientCredits(_, let status, _, _, _, _): return status
        case .permission(_, let status, _, _): return status
        case .validation(_, let status, _, _, _): return status
        case .rateLimit(_, let status, _, _, _): return status
        case .serviceUnavailable(_, let status, _, _): return status
        case .timeout: return nil
        case .connection: return nil
        case .api(_, let status, _, _): return status
        }
    }

    /// Server-provided error code, if present (e.g. `missing_permission`).
    public var code: String? {
        switch self {
        case .authentication(_, _, let code, _): return code
        case .insufficientCredits(_, _, let code, _, _, _): return code
        case .permission(_, _, let code, _): return code
        case .validation(_, _, let code, _, _): return code
        case .rateLimit(_, _, let code, _, _): return code
        case .serviceUnavailable(_, _, let code, _): return code
        case .timeout: return nil
        case .connection: return nil
        case .api(_, _, let code, _): return code
        }
    }

    public var description: String { message }
}
