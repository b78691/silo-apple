# Silo Apple

SwiftUI code lives in `iosApp/iosApp/`, tests in `iosApp/Tests/` and Top Shelf
in `iosApp/TopShelf/`. Keep changes scoped to the task. Check the server
contract for playback, sign-in and shared models.

## Build and test

For bug fixes, proceed without asking to open an issue. Link an existing
report when relevant. Apply submission rules to the pull request author.
Check [coordination requirements](CONTRIBUTING.md#before-you-start) for
shared contracts and large refactors.

Edit `iosApp/project.yml` and run `cd iosApp && xcodegen generate` after
target, source layout or signing changes. Preserve bundle IDs and keychain
groups. Keep local signing overrides, keys, team identifiers and Match
URLs out of git.

On a Mac, follow the [Xcode instructions](CONTRIBUTING.md#validate-your-change).
From Linux, use [mac-builder](docs/mac-builder.md).
Reuse the task’s simulator and signing entitlements. Unsigned builds prove
compilation only. Resolve routine build problems and ask before risking
protected state or choosing an ambiguous target. Build and run focused
XCTest checks for affected platforms.

To reach a screen, play an exact file or track, or change a setting on a running
Debug build, use [`scripts/silo-app`](docs/agent-automation.md) before taps.

Read [tvOS focus](docs/tvos-focus.md) before editing tvOS navigation, menus,
grids or custom controls. Use a stable native focus graph or a single
composite owner. Avoid manual directional changes on top of row focus.

Use focused XCTest cases for meaningful behavior and rendered checks for visual
changes. Repeat checks when code changes, a check fails or a risk remains.

## Cross-client parity

For behavior users notice, check Apple, Android, Roku and Web. Record gaps
[in the PR](CONTRIBUTING.md#cross-client-parity).
Before changing a visible surface, check [device coverage](CONTRIBUTING.md#show-visible-changes)
so you can capture the original behavior.

## Pull requests

For an authorized PR, follow [submission](CONTRIBUTING.md#open-the-pull-request)
and the [template](.github/PULL_REQUEST_TEMPLATE.md), including AI disclosure.
Keep private data and PR media out of git.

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
  (the owner first declined VOD changes such as Dolby Vision FEL: "Don't touch VOD"; on 2026-12-17 the
  owner asked for the `DolbyVisionFelCurves` AetherEngine trait, a build switch with no Silo code change,
  and that is the only VOD-side exception approved).

### 1.2 Upstream must merge without conflicts
- All new code lives in new paths only: `iosApp/iosApp/tvOS/LiveTV/**`, `iosApp/Tests/LiveTV/**`,
  `LiveTV-Design/**`, `.github/workflows/livetv-ci.yml`, `.github/workflows/livetv-upstream-sync.yml`,
  `scripts/livetv-sync.ps1`.
- Strings go in `LiveTV/LiveTV.xcstrings` (table `LiveTV`), assets in the Live TV asset catalog. Never add
  keys to `Localizable.xcstrings` or Silo's asset catalogs.
- Edits to existing upstream files are allowed only as small hooks, and every new hook needs the owner's
  approval first. Approved hooks: the Live TV tab in `tvOS/Navigation/TVTopMenuBar.swift` and
  `TVMainTabView.swift`, the `traits: [TrueHDObjectAudio, DTSXObjectAudio, DolbyVisionFelCurves]` line in `iosApp/project.yml`, and this section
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
  TrueHD hook next to the AetherEngine revision; any other conflict or failed check fails the run and
  GitHub notifies the owner. The merge waits on `livetv-nightly` while it builds, and `livetv` moves to it
  only once the IPA has built: a merge that doesn't build never reaches `livetv`. A failed test fails the
  run but still releases an IPA that built. The fork's default branch is `livetv`, because
  GitHub runs scheduled workflows only from the default branch. The Live TV version moves only when Live TV
  changed; a night with only Silo's changes is released as `livetv-M.m.p-silo.N`. When the owner asks to "sync upstream"
  after a failed night, merge by hand by the rules in section 2 and build.
- **Codemagic is the by-hand backup, never for nightly builds.** Only for a build the owner asked for, and
  only when GitHub keeps having no `xcode-27` runner free (never for a failed build): the free plan is 250
  minutes a month and billing stays off. `scripts/livetv-codemagic.mjs` builds the IPA (not the tests) from a
  pushed commit; the build is `codemagic.yaml` on the `codemagic` branch, kept in step with the `ipa` job by
  hand. Codemagic never publishes: the release is made with `gh`. The token is asked for each time and never
  stored on GitHub.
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
8. **Prefix and namespace everything.** New types start with `IPTV` (Silo's own Live TV uses `LiveTV…` and
   `Live…` since #1602; older fork types keep those names until one clashes), keys with `livetv.`,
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
