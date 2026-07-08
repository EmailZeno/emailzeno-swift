# EmailZeno Swift SDK

Official Swift client for the [EmailZeno](https://emailzeno.com) real-time SMTP email verification API.
Every probe uses `EHLO → MAIL FROM → RCPT TO → QUIT` — no `DATA` is ever sent, so your sender reputation stays clean.

![Swift](https://img.shields.io/badge/swift-5.9%2B-orange) ![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20iOS%20%7C%20tvOS%20%7C%20watchOS-lightgrey) ![License](https://img.shields.io/badge/license-MIT-blue)

## Install

Swift Package Manager — add to `Package.swift`:

```swift
.package(url: "https://github.com/emailzeno/emailzeno-swift", from: "0.1.0")
```

Then add `"EmailZeno"` to your target's `dependencies`.

## Quickstart

```swift
import EmailZeno

let client = try EmailZenoClient(apiKey: "ec_live_xxx")

let result = try await client.verify(email: "someone@example.com")
print(result.status, result.state ?? "", result.qualityScore ?? 0)
```

`result` exposes both EmailZeno fields (`status`, `qualityScore`, `signals`, …) and Emailable-compatible
aliases (`state`, `reason`, `score`, …). Use `result.isDeliverable` for a quick boolean.

## Bulk verification

Bulk is asynchronous: submit returns a **job handle** (not results). Poll for results.

```swift
import EmailZeno

let client = try EmailZenoClient(apiKey: "ec_live_xxx")

// .list([...]) or a CSV string convenience, e.g. "a@example.com\nb@example.com"
let response = try await client.verifyBulk(.list(["a@example.com", "b@example.com"]))

guard let job = response.bulkJob else {
    // A test-mode (`ec_test_`) key returns results inline instead of a job handle.
    print("test-mode results:", response.testModeResult?.results ?? [])
    return
}

// Poll until the job reaches a terminal state (throws on failed/cancelled, bounded by timeout).
let status = try await client.waitForJob(jobId: String(job.jobId), pollInterval: 2, timeout: 300)

let page = try await client.getJobResults(id: String(job.jobId), page: 1, perPage: 50)
for row in page.data {
    print(row.email, row.status)
}

// Or fetch the full result set as CSV:
let csvText = try await client.exportJobResults(id: String(job.jobId))
```

## Error handling

```swift
import EmailZeno

let client = try EmailZenoClient(apiKey: "ec_live_xxx")

do {
    let result = try await client.verify(email: "someone@example.com")
} catch let error as EmailZenoError {
    switch error {
    case .insufficientCredits(_, _, _, _, let required, let balance):
        print("Need \(required ?? 0) credits, have \(balance ?? 0)")
    case .rateLimit(_, _, _, _, let retryAfter):
        print("Rate limited, retry after \(retryAfter ?? 0)s")
    case .validation(_, _, _, _, let errors):
        print(errors)
    default:
        print("Verification failed: \(error.message)")
    }
}
```

Cases: `.authentication` (401), `.insufficientCredits` (402), `.permission` (403), `.validation` (422),
`.rateLimit` (429, exposes `retryAfter`), `.serviceUnavailable` (503/504), `.timeout`, `.connection` — all
part of the single `EmailZenoError` enum, so a plain `catch let error as EmailZenoError` always matches.

> **Retry note:** the SDK auto-retries only idempotent GETs. `verify` / `verifyBulk` / `autoresponders.pushJob`
> are never auto-retried (they charge credits / write to third parties) — handle their failures yourself.

## Migrating from Emailable

Change `baseURL` to `https://app.emailzeno.com/api` (the default — no need to set it) and use an `ec_live_`
key. The response includes Emailable-style `state` / `reason` / `score` fields, so most code needs no other change.

## Get an API key

Sign up at [emailzeno.com](https://emailzeno.com) → **API & Usage**. Keys are prefixed `ec_live_`
(production) or `ec_test_` (test mode — synthetic results, no credits used).

## Links

- API docs: https://emailzeno.com/docs
- All SDKs: https://emailzeno.com/docs/sdks
- OpenAPI spec: https://emailzeno.com/openapi.yaml

## License

MIT — see [LICENSE](./LICENSE).
