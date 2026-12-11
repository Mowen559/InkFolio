# client/app-diagnostics Specification

## Purpose
TBD - created by archiving change feat-app-info-and-feedback. Update Purpose after archive.

## Requirements

### Requirement: Application and Hardware Profile Introspection
The system SHALL extract runtime environment parameters including application name, semantic version, build number, host operating system version, device brand (manufacturer), hardware model, and CPU architecture without blocking the UI thread.

#### Scenario: Device Diagnostics in Settings Page
- **WHEN** user requests application information in settings
- **THEN** the system MUST resolve and display current client version, operating system release, device manufacturer/brand, and hardware model, providing a fallback introspection when native platform channels are unmocked or unavailable.

### Requirement: Cross-Platform Feedback Protocol Alignment
The system SHALL construct issue feedback payloads conforming to the platform-wide contract (`title`, `content`, `category`, `contact`, `clientVersion`, `osInfo`), submitting through direct API, relay gateways, or fallback browser redirect.

#### Scenario: Submitting Issue with GitHub Bot Token
- **WHEN** user submits feedback and a valid GitHub token is stored
- **THEN** the system directly invokes the GitHub Issues REST API on repository `Mowen559/deepcloud-releases` and returns the generated issue number and HTML URL.

#### Scenario: Fallback Issue Generation
- **WHEN** network gateways are unreachable or offline
- **THEN** the system MUST assemble a standard GitHub Issue creation URL with URL-encoded query parameters and prompt to launch the external system browser.
