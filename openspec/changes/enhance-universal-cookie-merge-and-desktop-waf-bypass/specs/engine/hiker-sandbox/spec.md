# hiker-sandbox Delta Specification

## ADDED Requirements

### Requirement: Universal Cookie Augmentation and Merging
When the rule sandbox executes HTTP requests (`request()`, `fetch()`, `batchFetch()`) with an explicitly provided `Cookie` header:
- The network bridge MUST NOT discard the domain's ambient shield and security credentials.
- The network bridge MUST merge the explicitly supplied cookie with the host's active credentials retrieved from `HybridCookieBridge`.
- Explicitly specified keys MUST take precedence, while missing shield tokens (such as `captcha_login_sign`, `cf_clearance`, `__cf_bm`) MUST be augmented and appended.

### Requirement: Desktop Anti-Scraper Fingerprint Emulation & 404 Guard
When rendering captcha and WAF modals in the embedded webview:
- The webview MUST inject platform emulation scripts at `AT_DOCUMENT_START` to override `navigator.platform` to `'Linux armv8l'` and `navigator.maxTouchPoints` to 5.
- The webview MUST intercept malicious redirects attempting to navigate to `*404*` or fake error pages.

### Requirement: Strict Pass Credential Validation
- Plain session identifiers like `PHPSESSID` MUST NOT be treated as proof of captcha or shield completion.
- Only verified challenge tokens (`cf_clearance`, `captcha_login_sign`, `verify_back_url`, or non-shield rich DOM) shall trigger automatic verification clearance.
