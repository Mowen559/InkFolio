# Contributing to InkFolio

Welcome! Whether you code by hand or with an AI assistant (Cursor, Claude Code, Codex, Copilot, Antigravity), please follow these rules so your PR can be reviewed and merged cleanly without conflicts.

> **Using an AI coding tool?** Tell it to read [AGENTS.md](./AGENTS.md) first (most modern tools auto-load `AGENTS.md`, `CLAUDE.md`, `.cursor/rules/`, or `.github/copilot-instructions.md`).

## Workflow (Avoid Fork Conflicts)

1. Always branch from the latest `upstream/main`:
   ```bash
   git fetch upstream
   git checkout -b fix/short-description upstream/main
   ```
2. **One PR = One cohesive change.** Avoid sending your Fork's accumulated `main` branch.
3. Keep personal test overrides (like a custom Android `applicationId` or local signing setup) on a separate local branch — never inside a PR.

## Mandatory Quality & Red-Line Rules

1. **500-Line Hard Limit (CI-Blocked)**: Every source file under `lib/`, `android/`, `ios/`, `windows/`, `macos/`, `linux/` must be **<= 500 lines**. Legacy files listed in `tool/file-size-baseline.json` may only shrink.
2. **Zero Hardcoded Sites / Pure Neutral Sandbox**: Do not add hardcoded third-party domains, playback whitelists, ad-blocker domain lists, site placeholder URLs, or bundled rules.
3. **No Hand-Edited Bundles or Build Outputs**: Do not edit `assets/shims/*.bundle.js`, `*.g.dart`, `*.freezed.dart`, or commit `.cxx/`, `build/`, or scratch scripts.
4. **OpenSpec for Features/Refactors**: For new features or behavior changes, include an OpenSpec proposal under `openspec/changes/<change-name>/`.
5. **Discuss Policy/Architecture Changes First**: Open an Issue before changing auth/visibility gates, mobile grid column counts, or adding new native dependencies/player kernels.

## Required Local Verification

```bash
node tool/check_file_size.mjs
flutter analyze <changed-files>
flutter test <relevant-tests>
```

CI automatically enforces both **`File Size Gate (<= 500 lines)`** and **`Flutter Analyze (Errors Gate)`** on PRs targeting `main`.
