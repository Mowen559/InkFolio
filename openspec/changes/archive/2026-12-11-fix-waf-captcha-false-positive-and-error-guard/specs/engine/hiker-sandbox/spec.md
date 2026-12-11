# Hiker Sandbox Capability

## MODIFIED Requirements

### Requirement: Android Native Network Bridge
The rule sandbox MUST support synchronous `fetch()` and `request()` operations by bridging execution through pure Dart HTTP clients first, supporting full metadata envelopes (`withStatusCode`, `withHeaders`, `onlyHeaders`), and only falling back to native curl when pure Dart transport is unavailable. Timeouts MUST respect caller-provided thresholds without forced minimum inflation. All transport layers MUST enforce unified host-level circuit breaking to immediately short-circuit repeated requests to timed-out endpoints.

#### Scenario: Synchronous Rule Evaluation on Android
- **WHEN** an imported rule calls synchronous network retrieval methods in its evaluation script on an Android device
- **THEN** the system executes the query via native process execution and returns the decoded payload string to the JavaScript context without returning empty strings.

#### Scenario: Synchronous Rule Evaluation with Status Code
- **WHEN** an imported rule calls `fetch(url, { withStatusCode: true, timeout: 3000 })`
- **THEN** the bridge executes through `HikerHttpExecutor` with exact timeout limits
- **AND** returns a valid JSON envelope containing `statusCode`, `headers`, and `body` without crashing JSON.parse.

#### Scenario: Host Circuit Breaker Fast Rejection
- **WHEN** a candidate host encounters a connection timeout or network failure
- **THEN** subsequent requests to the same host within the cooldown window return immediately in 0ms without performing network I/O.

## ADDED Requirements

### Requirement: Captcha and WAF Challenge Identification Guard
The system MUST accurately distinguish active interactive human verification challenges (such as Cloudflare Turnstile, 5-second challenge, and domestic slide captchas) from standard HTTP error pages (including 404 Not Found, 403 Forbidden without challenge widgets, and 502/521 gateway errors). Pure HTTP error pages MUST NEVER be flagged as captcha shields or trigger verification modal dialogues.

#### Scenario: 404 Error Page with CDN Footnote
- **WHEN** a network response returns a 404 Not Found page containing Cloudflare or Ray ID footnotes
- **THEN** `isCaptchaOrWafResponse` returns false and does not report captcha detection.

#### Scenario: 403 Forbidden Nginx Rejection
- **WHEN** a network response returns a plain 403 Forbidden page or redirect target without interactive verification challenge
- **THEN** `isCaptchaOrWafResponse` returns false and does not trigger captcha modal prompt.

#### Scenario: Active Interactive Challenge Recognition
- **WHEN** a network response contains active challenge tokens such as `cf-turnstile`, `challenge-platform`, or `请完成滑动验证`
- **THEN** `isCaptchaOrWafResponse` returns true and triggers captcha prompt.
