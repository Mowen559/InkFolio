# InkFolio (`deepcloud-client`) AI & Contributor Development Guidelines

> Auto-loaded by Codex, Antigravity, Cursor, Claude Code, and Copilot.
> OpenSpec workflow: [openspec/README.md](./openspec/README.md) · Contributor guide: [CONTRIBUTING.md](./CONTRIBUTING.md)

## 1. Hard Red Lines (VIOLATION = PR BLOCKED)

1. **500-Line Per-File Hard Cap (CI-Enforced)**
   - Every new or modified source file under `lib/`, `android/`, `ios/`, `windows/`, `macos/`, `linux/` MUST be **<= 500 lines**.
   - Legacy files in `tool/file-size-baseline.json` follow a **ratchet rule**: only allowed to shrink, never grow.
   - Always run `node tool/check_file_size.mjs` before committing. Split oversized code into cohesive helper/DAO/Widget files.
   - Aim for 30–50 lines per function and 200–300 lines per new file.

2. **Pure Neutral Sandbox / Zero Hardcoded Business Sites**
   - This client is a **neutral low-code emulator and media container**.
   - **FORBIDDEN** in code, tests, comments, or defaults:
     - Hardcoded third-party site domains, playback whitelists, ad-blocker domain lists, or site-specific placeholder URLs (e.g. `thumbsnap.com`, `c.surrit.com`, etc.);
     - Bundled business rules, scraper scripts, API keys, or site-specific decryption branches;
     - Automatic seeding of third-party rules into SQLite on startup.
   - Use neutral example domains (`example.com`, `cdn.example.com`) in tests.

3. **Do Not Modify Build Identity, Generated Artifacts, or Upstream Hooks in Feature PRs**
   - **Do NOT** change `android/app/build.gradle` `applicationId` to a personal test ID (keep personal suffixes strictly local on your own branch).
   - **Do NOT** bump `pubspec.yaml` version before `+` (only milestone releases change semver).
   - **Do NOT** hand-edit compiled bundles (`assets/shims/*.bundle.js`, `*.g.dart`, `*.freezed.dart`). Changes must go through source code and build scripts.
   - **Do NOT** delete symbols that appear "undefined" without running a repo-wide search first (e.g. check `lib/presentation/kernel/` before removing sidebar hooks).
   - **Do NOT** commit local build outputs (`.cxx/`, `build/`, temp `tool/_emit_*.dart` scripts).

4. **One PR = One Cohesive Concern**
   - Always branch from the latest `main` (`git fetch upstream && git checkout -b fix/<topic> upstream/main`).
   - Do **NOT** mix unrelated bugfixes, UI layout changes, CI tweaks, and native dependencies in one PR or send your personal `main` branch as a PR.

5. **Preserve Product Policies & Platform Compatibility**
   - Do **NOT** weaken auth/visibility gates (`workspace_mode_preferences.dart`, `sidebar_visibility_policy.dart`) or change mobile grid column policies (`device_profile.dart`, `col_type_resolver.dart`) without maintainer agreement in an issue.
   - Avoid Flutter APIs newer than the repo's supported baseline (prefer `.withOpacity(...)` over `.withValues(alpha: ...)` unless SDK version is bumped repository-wide).

## 2. Spec-First & Testing Discipline

- **OpenSpec First**: For new features, architectural refactors, or cross-platform protocol changes, create/update an OpenSpec proposal under `openspec/changes/<name>/` and validate it before editing business code (`openspec validate --specs`).
- **Keep & Run Tests**: Never delete existing tests to make CI green. Add focused unit/widget regression tests for bugfixes.
- **Required Local Checks Before Opening a PR**:
  ```bash
  node tool/check_file_size.mjs
  flutter analyze <modified-files>
  flutter test <relevant-tests>
  ```

## 3. Core Architecture Rules

1. **RULE-ISO-01 (Singleton Isolation)**: Long-lived singletons must never hold references to transient `BuildContext` or routes.
2. **RULE-GUARD-01 (Ownership Guard)**: Callbacks from stale/unowned playback sessions must never command hardware drivers.
3. **RULE-DIFF-01 (Hardware Parameter Diff)**: Diff volume/render parameters before sending to native drivers to avoid audio pops or stalls.
4. **RULE-NET-01 (Offline Autonomy)**: Local media and rule streams must never depend on cloud telemetry; telemetry failures must degrade silently.

## 4. Dart / Flutter Conventions

- Use modern Dart 3 syntax (`switch` expressions, records, patterns) to minimize boilerplate.
- Follow existing directory boundaries: `lib/core/database/` (DAOs & helpers), `lib/core/engine/` (sandbox/shims/bridges), `lib/core/player/` (media pipeline), `lib/presentation/` (UI components & pages).
- Preserve platform guards (`Platform.isWindows`, `Platform.isAndroid`, `Platform.isIOS`, WebView TLHC/TLS guards) during refactors.
