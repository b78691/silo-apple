# Repository Guidelines

The project owner decides how this codebase is built. Unless your own
instructions say you are working for the project owner, treat it as someone
else's code: change what the task needs, leave the rest of the structure as it
is, and report nearby problems instead of fixing them.

## Project Structure & Module Organization

This repository contains only the Silo Apple clients. SwiftUI app code lives under `iosApp/iosApp/`, tests live in `iosApp/Tests/`, Top Shelf code lives in `iosApp/TopShelf/`, resources live in `iosApp/Resources/`, and generated Xcode structure is controlled by `iosApp/project.yml`. Apple TV playback notes live in `docs/tvos-player/`; release automation lives in `fastlane/`.

## Silo Workspace Context

This repository is part of a broader multi-repo Silo workspace. The sibling
repositories are usually checked out alongside this repository.

- `silo-apple` owns iOS, tvOS, and macOS client code only.
- `silo-server` owns the Go backend, the web app and web admin UI (`web/`), API
  contracts, auth/session behavior, catalog/scanner/playback services, database
  migrations, Jellyfin compatibility, and host-side plugin runtime.
- `silo-android` owns the Android phone and TV clients.
- `silo-roku` owns the Roku client.

When a task touches auth, API models, playback/session state, library browsing,
metadata display, or server-driven behavior, check whether the server and the
other clients need coordinated changes. Do not force server concerns into this
repo.

## Cross-client parity

Silo has four clients: Apple (this repository), Android (`silo-android`), Roku
(`silo-roku`), and Web (`silo-server`, under `web/`). A feature, fix, or other
change a user can notice in one client is not done until each other client has
been handled or ruled out. The change's author owns this, whether a person or
an agent.

For each other client:

- Rule it out when the change is specific to this platform (a tvOS focus fix,
  a Mac menu command), the other client already behaves correctly, or the
  feature is outside that client's scope (for example Roku's deferred features
  in `silo-roku/docs/spec.md`, or ebooks on a TV client). Note the reason.
- Otherwise, open an issue in that client's repository at minimum. Search its
  issues first and add to an existing one rather than filing a duplicate. Title
  it `Parity: <behavior> (from Silo-Server/silo-apple#NNN)`, describe what users
  should get, link this pull request, and point to the code that implements it
  here. A parity issue follows up work already in review or merged, so it goes
  in Issues, not Discussions → Ideas.
- Also open a pull request there when you can build and verify that client and
  its contribution rules let you open one. Link it from the issue.

Open parity issues when this pull request opens, so each one can link it. List
the outcome on the pull request's `Other clients:` line, one entry per client:
`Other clients: Android Silo-Server/silo-android#NNN; Roku N/A (tvOS-only focus fix); Web Silo-Server/silo-server#NNN`.

Agents open the parity issues without asking and apply the Writing rules below
to them. Ask the developer before opening a pull request in another
repository; approval to open one here does not cover the others.

## Build, Test, and Development Commands

- `cd iosApp && xcodegen generate` regenerates `Silo.xcodeproj` from `project.yml`; do this after target or source layout changes.
- Use the `mac-builder` skill's local simulator helper for iOS/tvOS build, boot,
  install, launch, and verification. Reuse the task's established simulator and
  preserve signing and keychain entitlements for authenticated runs.
- Use scheme `SiloTV` with a tvOS simulator destination for tvOS builds.
- Use scheme `SiloMac` with `platform=macOS` for macOS builds.

Follow `mac-builder` host routing for local and remote builds. Simulator boot and
reasonable build recovery are part of an authorized run; ask only for an ambiguous
target or a change that would lose protected state. Unsigned compilation with
`CODE_SIGNING_ALLOWED=NO` is compile-only evidence; do not install that artifact
for an authenticated run. See `docs/mac-builder.md` for setup and background.

## Coding Style & Naming Conventions

Use Swift 5 and SwiftUI naming conventions. Types use `PascalCase`; functions and properties use `camelCase`. Keep platform-specific code under the existing `iOS`, `tvOS`, or `macOS` folders and update `project.yml` instead of hand-editing generated `.xcodeproj` files. Preserve existing Apple bundle IDs and keychain groups during this migration for TestFlight continuity.

For tvOS focus work, read `docs/tvos-focus.md` before editing navigation,
menus, grids, or custom controls. Prefer a stable native focus graph or a
single composite focus owner; do not mix row-level focusable controls with
manual directional focus mutation.

## Testing Guidelines

Apple tests use XCTest under `iosApp/Tests/`. Add focused regression tests when
they meaningfully protect changed behavior; use rendered checks for visual changes.
Avoid tests that only mirror wording or implementation. Run relevant checks while
iterating and complete repository-required gates at their stated milestone.
Broaden or repeat testing only for new changes, failures, or unresolved risks.

## Writing

Run a final readability pass on every human-facing issue, pull request,
document, or status update.

- Lead with the outcome.
- Use concrete, plain language and active voice.
- Cut filler, stock framing, repetition, and promotional claims.
- Preserve meaning, evidence, citations, uncertainty, and established
  terminology.
- Never rewrite exact quotations, commands, logs, identifiers, API names, or
  contractual language.
- Match the tone to the audience and use only formatting that improves
  readability.

## Pull requests

Never create a pull request unless the developer explicitly asks for one.

Use a Conventional Commit title in plain language. Start the body with the
problem, explain the solution next, and end with the required AI disclosure,
including the exact model identifier, agent harness, and any other AI tooling.
Include repository-required issue links, validation evidence, risks, and
follow-up work.

- Keep one concern per pull request. Split changes that solve independent
  problems or can be reviewed and shipped separately.
- A feature (`feat`) pull request from someone without triage or write access
  must link an issue in the same repository labeled `accepted`; the
  contribution-gate workflow closes it otherwise. Pull requests from people who
  have never had one merged in a Silo repository are closed the same way, even
  when a maintainer asked for them; the maintainer then reopens them. For
  anyone without triage or write access, the gate also closes drafts, and the
  evidence-deadline workflow closes a pull request whose `Evidence` check still
  asks for evidence 24 hours after it opens, so open it ready for review and
  publish evidence right away. Feature ideas go in Discussions → Ideas, not
  issues.
- Every pull request must include evidence. One that changes what a user sees
  shows the change, as
  [Show visible changes](CONTRIBUTING.md#show-visible-changes) defines. That
  covers UI and UX changes and changes to which items appear or what they show,
  such as search results, home sections, recommendations, sorting, filtering,
  metadata, or artwork. Use before-and-after captures of the same screen with the
  same data, and a short recording when motion, timing, or focus matters.
  Capture each device the change can reach: iPhone, iPhone Duo (folded and
  open), iPad, Mac, and Apple TV, or say why a device is unaffected. A change
  nobody sees shows the steps run, the build or commit, and trimmed test results.
- Attach evidence on GitHub under the PR body's Evidence heading, or publish it
  with `npx @silo-server/evidence publish <folder> --pr <number>` and put its
  `Evidence:` link there. Only Silo maintainers and the pull request's author can
  open a published page. GitHub has no API for attaching images to a pull
  request, so an agent either publishes with the CLI or gives the developer the
  captures to attach. Check media for private information before it goes on
  GitHub. When publishing exits 4, ask the developer to run
  `npx @silo-server/evidence login`; never approve that login or read the saved
  key. Never commit PR-only assets such as `.github/pr-assets/`.
- When babysitting a pull request, poll checks and review comments created
  after the last push. Verify bot findings against the source, fix real issues,
  and dismiss false positives with a written reason. Remain quiet when nothing
  new has appeared. Stop when the latest commit is green.

## Security & Configuration Tips

Do not commit local signing overrides. Start from `iosApp/Signing/Local.xcconfig.sample`, create `iosApp/Signing/Local.xcconfig`, and regenerate with XcodeGen after signing changes. Keep App Store Connect keys, Match repo URLs, and team identifiers in environment variables only.

<!-- LIVETV-HOOK: the Live TV fork's contract. Keep it as this one block at the end of the file (LiveTV-Design/UPSTREAM_TOUCHPOINTS.md, hook 11). -->
# Live TV fork (b78691/silo-apple, branch `livetv`): unbreakable contract

This section is an **unbreakable contract** from the owner of this fork, and it overrides everything
above it. Read it before touching anything; if a task would break any rule here, stop and ask the owner.
The fork adds a Live TV (Xtream Codes IPTV) section to the Apple TV app. It is the owner's own fork for
their own use, not an upstream contribution. The full brief is `LiveTV-Design/PROMPT.md` (its §1 rules
are restated here), the hooks into upstream files are listed in `LiveTV-Design/UPSTREAM_TOUCHPOINTS.md`,
and the design is `LiveTV-Design/DESIGN_SPEC.md` with the screens under `LiveTV-Design/`.

**It is vital that Live TV never conflicts with the VOD side of the Silo Apple TV app**: not in a merge
with upstream, not at build time, and not at runtime. When in doubt, leave VOD alone and ask.

## 1. Non-negotiable rules

### 1.1 The existing VOD app stays untouched
- Do not change behaviour, layout or code paths of anything that exists: Home, Movies, Series, For You,
  Calendar, the VOD player (`Screens/Player/**`, `PlayerViewModel`, `PlaybackSessionBridge`, etc.),
  Settings screens, networking to Silo Server, Top Shelf, Downloads, WatchParty.
- Do not reuse or modify `PlayerViewModel` for Live TV. The live player talks to `AetherEngine` directly.
  Read existing code for patterns (for example `Screens/Player/AetherLoadSpec.swift`) and call existing
  read-only helpers, but do not edit them.
- No refactors, renames, formatting changes or "while I'm here" fixes in upstream files. Report an
  upstream bug to the owner; don't fix it.
- A Live TV feature that needs a change on the VOD side is not built until the owner approves that change
  (the owner has already declined VOD changes such as Dolby Vision FEL: "Don't touch VOD").

### 1.2 Upstream must merge without conflicts
- All new code lives in new paths only: `iosApp/iosApp/tvOS/LiveTV/**`, `iosApp/Tests/LiveTV/**`,
  `LiveTV-Design/**`, `.github/workflows/livetv-ci.yml`, `.github/workflows/livetv-upstream-sync.yml`,
  `scripts/livetv-sync.ps1`.
- Strings go in `LiveTV/LiveTV.xcstrings` (table `LiveTV`), assets in the Live TV asset catalog. Never add
  keys to `Localizable.xcstrings` or Silo's asset catalogs.
- Edits to existing upstream files are allowed only as small hooks, and every new hook needs the owner's
  approval first. Approved hooks: the Live TV tab in `tvOS/Navigation/TVTopMenuBar.swift` and
  `TVMainTabView.swift`, the `traits: [TrueHDObjectAudio]` line in `iosApp/project.yml`, and this section
  of `AGENTS.md`.
- Every hook: as few lines as possible, each an **added** line (never a modified upstream line), tagged
  `LIVETV-HOOK`, and listed in `LiveTV-Design/UPSTREAM_TOUCHPOINTS.md` with how to re-apply it.
- Never edit generated files (`Silo.xcodeproj`); `project.yml` is the source of truth. Do not bump or
  change the pinned AetherEngine revision or any other dependency; on a merge, take upstream's pin.
- Don't edit upstream's workflows. Disabling one in the fork (`gh workflow disable`) needs the owner's
  approval first.

### 1.3 Live TV only: no VOD from the IPTV provider, ever
- The Xtream client may only call `player_api.php` (account info), `get_live_categories`,
  `get_live_streams`, `get_short_epg`, `get_simple_data_table`, `xmltv.php`, live stream URLs
  `/live/{user}/{pass}/{stream_id}.{m3u8|ts}` and catch-up URLs `/timeshift/…` (channels with
  `tv_archive == 1`). It must never call `get_vod_*`, `get_series*`, `/movie/` or `/series/`; the URL
  builder is a closed enum, and a unit test proves VOD can't be expressed.
- Never surface provider content in Silo's Movies, Series, Home or Search; those stay Silo Server only.
- Credentials live in the Keychain under the service `org.silo.livetv.xtream`; the Keychain backup of the
  owner's choices under `org.silo.livetv.backup`. Preferences live in the `org.silo.livetv` `UserDefaults`
  suite with `livetv.` keys. Never write Silo's existing keys.

### 1.4 Talk to the provider efficiently, and never let data size crash the app
- Request budget: a full first sync of one account is at most 4 requests (account info, categories, all
  streams once, one `xmltv.php`); a launch inside the refresh interval makes 0; browsing the guide makes 0.
  `get_short_epg` / `get_simple_data_table` only as a per-channel fallback, at most once per channel per
  interval or app run. Catch-up URLs only on Play.
- Refresh: channels and guide at most every 12 h (minimum 6 h), in the background, never while a stream is
  starting, one refresh per account at a time; gzip, `ETag` / `If-Modified-Since`.
- Networking: one shared session, at most 2 connections per host, retries only for timeouts, 5xx and 429
  with backoff (2 s, 8 s, 30 s, then stop), `Retry-After` honoured, no polling loops. Respect
  `user_info.max_connections` through `LiveTVConnectionBudget`: one stream per connection slot.
- Memory: XMLTV downloads to a file and is parsed as a stream into the SQLite store; peak memory under
  150 MB for a 200 MB guide and 20,000 channels; the store is a rebuildable cache; no failure may crash
  the app or block the UI. The request-count and stress tests must keep passing.

### 1.5 This is not an upstream contribution
- Do **not** open issues or pull requests anywhere, file the parity issues described above, or contact
  other repositories. Never push to `upstream` (`Silo-Server/silo-apple`).
- Pushing `livetv` to the fork (`origin`) is fine, but only when the owner says to build. Every push
  starts CI.
- Still follow the technical guidance above: XcodeGen, Swift/SwiftUI conventions, `docs/tvos-focus.md`
  for focus work, and the testing guidance.

### 1.6 Owner's standing rules
- **tvOS only.** Build, test and verify `SiloTV` only; no iOS or macOS jobs or checks. Keep Live TV out
  of the iOS build where cheap (`#if os(tvOS)` in `Tests/LiveTV/**`).
- **Windows, no Mac.** Never install Xcode, Homebrew or macOS tools locally. Every build and test runs in
  GitHub Actions (`livetv-ci.yml`): push builds the IPA, and
  `gh workflow run livetv-ci.yml -R b78691/silo-apple --ref livetv -f tests=livetv` runs the tests and
  the IPA. Always pass `-R b78691/silo-apple` to `gh`. Never claim something builds or passes without a
  green run.
- **No CI until the owner says.** Commit locally; no `git push` and no `gh workflow run` until asked.
  The one exception, approved by the owner: the nightly upstream sync below runs on its own.
- **Nightly upstream sync** (`livetv-upstream-sync.yml`). Every night just after midnight UK time it
  merges `upstream/main` into `livetv`; if upstream had anything new it builds and tests the tvOS app and
  publishes the unsigned IPA as the latest release on the fork's Releases page. It resolves only the
  TrueHD hook next to the AetherEngine revision; any other conflict, failed check or failed test fails
  the run, pushes nothing, and GitHub notifies the owner. The fork's default branch is `livetv`, because
  GitHub runs scheduled workflows only from the default branch. When the owner asks to "sync upstream"
  after a failed night, merge by hand by the rules in section 2 and build.
- **Privacy.** Never put the owner's real Xtream account (server, username, password) in code, commits,
  CI secrets, logs or test fixtures; CI uses the mock server and demo data only. Never ask for passwords
  or tokens in chat. Commits use the GitHub no-reply address.
- **LF line endings** (`core.autocrlf=false`); never commit CRLF.
- **Highest quality, lowest latency by default.** No bitrate or resolution cap and no default cushion;
  default stream format MPEG-TS (HLS only as the per-channel fallback), AetherEngine `.fastZap`, network
  buffer 0, normal buffer. Anything that trades delay for steadiness stays opt-in.
- **No screenshots.** CI doesn't capture simulator screenshots any more, and none are taken by hand,
  unless the owner asks for them (this replaces the screenshot steps in `LiveTV-Design/PROMPT.md`).
- **The guide preview never changes the TV's mode** (no frame-rate or HDR switch); the full-screen player
  and Multiview's outlined picture do match frame rate and dynamic range.

## 2. Keeping upstream merges conflict-free

These practices keep `git merge upstream/main` clean. Follow them for every change.

1. **New files, not edits.** Anything Live TV needs goes in a Live TV path. If upstream code must call
   Live TV, use the smallest hook; if Live TV must call upstream, call it from Live TV code instead.
2. **Hooks are single added lines** at a stable spot (after an existing `case`, at the end of a block or
   file), never a modified upstream line, never reformatting nearby lines. Swift's exhaustive `switch`
   forces one line per switch over `TVRootDestination`; add nothing beyond that.
3. **Ask before a new touchpoint**, then record it in `UPSTREAM_TOUCHPOINTS.md` the same commit.
   `git grep -n "LIVETV-HOOK"` must list exactly the hooks in that file.
4. **Merge little and often.** The nightly sync merges every day, so each merge is small; by hand,
   `scripts/livetv-sync.ps1` (fetch, merge `upstream/main` with `rerere`, push, CI) does the same. Merge, never rebase, so `rerere` can replay earlier
   resolutions.
5. **Check the diff after every merge.** `git diff upstream/main --stat` must show only Live TV paths and
   the listed hooks. Anything else is drift; undo it.
6. **On a conflict, upstream wins.** Take upstream's version of their code, then re-apply the hook from
   the touchpoints table. Never hand-merge upstream logic.
7. **Leave generated and shared files alone.** No `Silo.xcodeproj`, no committed `Package.resolved`, no
   `Localizable.xcstrings`, no shared asset catalog, no new `.gitattributes` or root config files.
8. **Prefix and namespace everything.** Types start with `LiveTV` (or `Live…`), keys with `livetv.`,
   Keychain services with `org.silo.livetv.`, logger categories with `LiveTV.`, so a new upstream type
   or key can never collide.
9. **Depend on as little upstream API as possible**, and only on stable, read-only pieces
   (`PlayerSettings.shared` reads, `AetherLoadSpec` defaults, `AppLanguage`, `AetherDisplayContext`).
   Upstream changing those breaks the build, not the merge; CI catches it and the fix stays in Live TV
   code.
10. **Keep non-code files out of `iosApp/iosApp/`.** XcodeGen bundles everything in that folder into
    the app; notes, reports and screenshots go in `LiveTV-Design/`.
11. **Test files guard themselves.** `Tests/LiveTV/**` files are wrapped in `#if os(tvOS)` because
    upstream's `SiloTests` (iOS) uses the same glob.
12. **Known upstream failures are not ours to fix.** List them in
    `LiveTV-Design/KNOWN_UPSTREAM_TEST_FAILURES.md` (for example the Intel archive's type-check timeout
    in `TVHomeCustomizeOverlay.swift`) and leave the code alone.

## 3. No runtime conflicts with VOD

1. **Separate state.** Live TV never reads or writes Silo's `UserDefaults` keys, Keychain items, caches
   or databases, and Silo never sees Live TV's.
2. **Separate players.** Live TV makes its own `AetherEngine` instances; it never touches
   `PlayerViewModel` or the VOD player's engine and never changes `PlayerSettings`.
3. **Leave the TV as you found it.** Any display criteria Live TV writes (frame rate, HDR) are released
   when Live TV playback ends (`LiveTVDisplayCriteria.release()`), so VOD starts from the menu's mode.
4. **Stop everything on the way out.** Closing the player, Multiview or the guide stops their streams,
   releases their connection leases and cancels their timers and tasks; nothing keeps playing or
   polling in the background.
5. **No global side effects.** No changes to app-wide appearance, the audio session policy, Top Shelf,
   notifications or Silo's navigation beyond the approved tab hooks.
6. **Live TV is opt-in at runtime.** With no Xtream account added, Live TV makes no requests and starts
   no work; Silo behaves exactly as upstream.
