# CLAUDE.md

Read and strictly follow [AGENTS.md](./AGENTS.md) and [CONTRIBUTING.md](./CONTRIBUTING.md) before making any changes in this repository.

## Quick Non-Negotiable Checklist
- Every new/modified source file MUST be **<= 500 lines** (`tool/file-size-baseline.json` legacy files may only shrink). Run `node tool/check_file_size.mjs`.
- **Zero hardcoded third-party sites/domains/rules/ad-lists/placeholders** — keep the client a 100% neutral sandbox.
- Never change `applicationId`, semver version before `+`, or hand-edit `assets/shims/*.bundle.js` / generated files.
- Never delete symbols without searching the entire repo first; keep existing platform guards & auth/grid policies unless agreed in an issue.
- Prefer `.withOpacity(...)` over `.withValues(alpha: ...)` for SDK compatibility.
- Branch from latest `main`, **one PR = one focused change**, add regression tests, and run `flutter analyze` + `flutter test` on affected files.
