# GitHub Copilot Instructions

Follow [AGENTS.md](../AGENTS.md) for all code changes in this repository:

- Keep every new/modified source file `<= 500` lines (`tool/file-size-baseline.json` files may only shrink). Verify with `node tool/check_file_size.mjs`.
- Keep the client 100% neutral: no hardcoded third-party domains, site whitelists, ad-blocker lists, placeholder URLs, or bundled rules/scripts.
- Do not modify `applicationId`, semver before `+`, or hand-edit `assets/shims/*.bundle.js` or generated files.
- Do not remove existing hooks or weaken auth/visibility/grid policies without explicit agreement.
- Keep PRs single-purpose, branched from latest `main`, with regression tests, `flutter analyze`, and `flutter test` passing.
