## Summary
<!-- Briefly describe what this PR fixes or adds and why. One PR = one cohesive change. -->

## Linked Issue / OpenSpec
<!-- Required for new features or behavior/architecture changes: link the Issue or openspec/changes/<name>/ -->

## Mandatory Checklist (Required for Merge)
- [ ] Branched from latest `main` with a single focused concern (not a fork's accumulated `main` branch)
- [ ] `node tool/check_file_size.mjs` passes (every new/modified source file <= 500 lines; legacy baseline only shrinks)
- [ ] No hardcoded third-party site domains, playback whitelists, ad-blocker domain lists, placeholder URLs, or bundled rules/scripts
- [ ] Did NOT change `android/app/build.gradle` `applicationId`, semver before `+`, or hand-edit `assets/shims/*.bundle.js` / generated files
- [ ] Did NOT remove upstream hooks or alter auth/visibility/grid policies without prior Issue agreement
- [ ] Added/updated regression tests (using neutral domains like `example.com`)
- [ ] `flutter analyze` and relevant `flutter test` suites pass locally
- [ ] If generated with an AI assistant: verified it followed `AGENTS.md` and removed any unused imports/temp scripts

## Verification Output
```text
Paste check_file_size, flutter analyze, and flutter test summary here.
```
