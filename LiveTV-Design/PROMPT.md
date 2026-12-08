# Claude Code prompt: Live TV (Xtream Codes) for Silo on Apple TV 4K

How to start (Windows): put this `LiveTV-Design` folder in an empty folder (for example
`C:\Dev\silo-workspace\LiveTV-Design`), run `git init` in the workspace folder (T3 Code projects are Git
repos), add that workspace folder as a project in T3 Code, start a Claude Code thread and send:
`Read LiveTV-Design/PROMPT.md and follow it. Start with Phase 0.`
Claude Code will fork Silo to your GitHub account, clone it, move this folder into it and set up cloud
Mac builds on GitHub Actions.

---

You are adding a **Live TV** section to my own fork of the Silo Apple TV app
(`https://github.com/Silo-Server/silo-apple`). I am the owner of this fork and you are working for me.
Read this whole brief before touching anything, then follow the phases at the end and stop at each checkpoint.

## 0. What this is

- Silo is a Plex-like media player. Today it plays **VOD only**, from a Silo Media Server.
- I want a **separate Live TV section** inside the same app that plays IPTV from **Xtream Codes** providers,
  with an EPG guide, a live player, a stats HUD and its own settings.
- Playback must use **AetherEngine** (the engine Silo already uses), including the live-TV features it
  already has but Silo never turned on.
- Target: **Apple TV 4K, tvOS (`SiloTV` scheme) only** for now. iOS and macOS must build and behave
  exactly as before. Everything in Live TV must be built for, and look sharp at, **3840×2160** (§2.1).

## 0.1 My setup: Windows, no Mac, no Xcode

- I work on **Windows**. There is **no Mac and no Xcode** on this machine, and you must not try to install
  them, Homebrew, or any macOS tool locally. Use Git, the GitHub CLI (`gh`) and PowerShell or Git Bash.
- **Every build, test and simulator screenshot runs in the cloud on GitHub Actions macOS runners** in my
  fork. Your loop for every change is: commit → `git push` → `gh workflow run` (or the push trigger) →
  `gh run watch` → `gh run download` → read the logs, test results and screenshots → fix → repeat.
  Never claim something builds, passes or matches the design without a green CI run and its artifacts.
- Keep CI fast and cheap: cache Swift packages and DerivedData, cancel superseded runs
  (`concurrency` with `cancel-in-progress`), and only run the full screenshot job when UI code changed or
  I ask.
- **Line endings:** this is a macOS/Swift repo with LF endings. Before cloning, make sure Windows doesn't
  convert them, or every file will look changed and merges with upstream will conflict: clone with
  `core.autocrlf=false` and `core.longpaths=true`, and never commit CRLF. Check `git diff --stat` after the
  first commit shows only the files you meant to add.
- Scripts you add must run on Windows (PowerShell `.ps1`); anything that must run on macOS goes in the CI
  workflow.

## 1. Non-negotiable rules

### 1.1 The existing VOD app stays untouched
- Do not change behaviour, layout or code paths of anything that exists: Home, Movies, Series, For You,
  Calendar, the VOD player (`Screens/Player/**`, `PlayerViewModel`, `PlaybackSessionBridge`, etc.),
  Settings screens, networking to Silo Server, Top Shelf, Downloads, WatchParty.
- Do **not** reuse or modify `PlayerViewModel` for live TV. Build a separate live player that talks to
  `AetherEngine` directly. You may *read* existing code for patterns (e.g. how
  `Screens/Player/AetherLoadSpec.swift` builds `LoadOptions`) and call existing *read-only* helpers, but do
  not edit them.
- No refactors, renames, formatting changes or "while I'm here" fixes in upstream files. If you spot a
  bug upstream, list it in your report; don't fix it.

### 1.2 I must be able to pull upstream regularly without conflicts
- All new code lives in **new folders only**:
  - `iosApp/iosApp/tvOS/LiveTV/**` for all Live TV code (the `SiloTV` target already compiles everything
    under `iosApp/iosApp/` except `macOS/**`, so no `project.yml` change is needed for sources). Confirm the
    iOS target excludes `tvOS/**`; if it doesn't, wrap files in `#if os(tvOS)`.
  - `iosApp/Tests/LiveTV/**` for tests (check how tests are picked up in `project.yml`; prefer a location
    already covered by an existing glob).
  - CI: a **new** workflow file `.github/workflows/livetv-ci.yml` (see §6). Don't edit upstream's
    workflows; if they run in my fork and fail or waste minutes, disable them in the fork with
    `gh workflow disable` (a repo setting, not a file change) after asking me.
  - Strings: a **new** string catalog (e.g. `iosApp/iosApp/tvOS/LiveTV/LiveTV.xcstrings`, table `LiveTV`).
    Do not add keys to `Localizable.xcstrings`. Assets: a **new** asset catalog under the LiveTV folder.
- Edits to existing upstream files are allowed **only** as small "hooks", and only for:
  1. registering the Live TV tab in the tvOS top menu (one enum case plus one switch branch, or whatever
     the smallest equivalent is in `tvOS/Navigation/`),
  2. the TrueHD change in §4,
  3. anything else **only after asking me first**.
- Every hook: as few lines as possible, isolated on its own lines (so a 3-way merge rarely touches them),
  tagged with a `// LIVETV-HOOK:` comment, and listed in `iosApp/iosApp/tvOS/LiveTV/UPSTREAM_TOUCHPOINTS.md`
  (file, line range, why, how to re-apply if upstream moves it).
- Never edit generated files (`Silo.xcodeproj`); `project.yml` is the source of truth. Do not bump or
  change the pinned AetherEngine revision or any other dependency.
- Add `scripts/livetv-sync.ps1` (new file, runs on Windows) that: fetches `upstream`, merges
  `upstream/main` into the current branch with `rerere` on, pushes, triggers the CI workflow and waits for
  it (`gh run watch`), and prints
  `git diff upstream/main --stat` so I can see that only LiveTV paths plus the listed hooks differ.
  Document the remotes and `rerere` setup from Phase 0 in `UPSTREAM_TOUCHPOINTS.md`.

### 1.3 Live TV only. No VOD from the IPTV provider, ever
- The Xtream client may only call:
  - `player_api.php?username=&password=` (account and server info)
  - `player_api.php?…&action=get_live_categories`
  - `player_api.php?…&action=get_live_streams[&category_id=]`
  - `player_api.php?…&action=get_short_epg&stream_id=` and `action=get_simple_data_table&stream_id=` (EPG and catch-up listings)
  - `xmltv.php?username=&password=` (full EPG)
  - live stream URLs `/live/{user}/{pass}/{stream_id}.{m3u8|ts}`
  - catch-up URLs `/timeshift/{user}/{pass}/{duration}/{YYYY-MM-DD:HH-MM}/{stream_id}.ts` (only for channels with `tv_archive == 1`)
- It must **never** call `get_vod_*`, `get_series*`, `/movie/` or `/series/`. Design the URL builder as a
  closed enum of the endpoints above so VOD can't be expressed, and add a unit test that asserts no VOD
  action or path can be produced.
- Never surface provider content in Silo's Movies/Series/Home/Search. Those stay Silo Server only.
- Store credentials in the Keychain under a **new** service name (e.g. `org.silo.livetv.xtream`); store
  Live TV preferences in a **separate** `UserDefaults` suite or a `livetv.` key prefix. Never write Silo's
  existing keys.

### 1.4 Talk to the provider efficiently, and never let data size crash the app
IPTV providers rate-limit and ban IPs that make too many requests, and full XMLTV guides can be
100–250 MB uncompressed. Other players have learned this the hard way (TiviMate users are told to keep
EPG updates to 12–24 h and never under 2 h; Emby once hammered a provider's guide with hundreds of
requests in minutes; Plex and Kodi have crashed or failed on large XMLTV files). Silo must be a
**polite, frugal client**. These are requirements, not suggestions:

**Request budget**
- A full first sync of one account is **at most 4 requests**: `player_api.php` (account info),
  `get_live_categories`, `get_live_streams` **once for all channels** (never one request per category),
  and **one** `xmltv.php` download. Nothing else.
- A normal launch inside the refresh interval makes **0 requests**: show everything from the local cache.
- Browsing, scrolling the guide, switching categories, focusing programmes and opening settings make
  **0 requests**. All of it reads the local store.
- `get_short_epg` / `get_simple_data_table` only as a **fallback**, for one channel at a time, when
  the user focuses or opens a channel whose XMLTV listings are missing. Debounce (≥ 500 ms of focus),
  cache the answer for the refresh interval, never call it in a loop or for a whole category.
- Catch-up/timeshift URLs are only requested when the user presses play.

**Refresh policy**
- Channel list: refresh at most every **12 h** (setting; minimum 6 h), or when the user taps Refresh Now.
- EPG: refresh at most every **12 h** (setting: 6 / 12 / 24 h; **minimum 6 h**), only when the cached
  guide is older than that or runs out within 24 h.
- Refresh Now: at most once per 5 minutes per account; the button shows "Updated just now" instead.
- Refresh in the background with low priority, never while a stream is starting, and never more than one
  refresh per account at a time (coalesce duplicate triggers).
- Send `Accept-Encoding: gzip`, accept `.xml.gz`, and use `ETag` / `If-Modified-Since` when the server
  supports them (a `304` means no download).

**Networking hygiene**
- One shared `URLSession` for Live TV with `httpMaximumConnectionsPerHost = 2`, a serial request queue
  per account, sensible timeouts and the User-Agent from settings.
- Retries: only for timeouts, 5xx and 429; exponential backoff with jitter (e.g. 2 s, 8 s, 30 s, then
  stop); honour `Retry-After`. After repeated failures, stop for the rest of the interval and show the
  error in Settings › Accounts. **No retry loops, no polling, no timers that hit the API.**
- Respect `user_info.max_connections`: only ever one live stream per connection slot; close the old
  stream before opening the next when zapping. Only use AetherEngine `prewarm` for the next channel if the
  account allows more than one connection and one is free; otherwise don't prewarm.
- Channel logos: load lazily, only for rows on screen, at the needed 4K size, max 4 at once, de-duplicated,
  cached on disk for days (Nuke's disk cache). Never re-download logos on every launch.

**Memory and crash safety**
- Download the XMLTV to a **file** (`downloadTask`), never into memory as `Data`. Decompress gzip as a
  stream.
- Parse it with a **streaming (SAX) parser** on a background task. Keep only programmes for channels
  that exist in the channel list and inside the configured window (now − 1 day to now + N days); drop
  icons, credits and anything else the UI doesn't show.
- Write into an indexed local store (SQLite via the system library, or SwiftData/Core Data; **no new
  dependency without asking me**), indexed by channel and start time. The guide queries only the
  visible window (rows on screen ± a small buffer, a few hours either side), never the whole guide.
- `get_live_streams` can return tens of thousands of channels: decode it off the main thread into
  lightweight models with only the fields used, and write it to the store in batches.
- Peak memory during a full sync of a 200 MB XMLTV and 20,000 channels must stay under **150 MB**,
  and the UI must stay responsive while it runs. Big syncs must be cancellable and resumable.
- tvOS can purge an app's caches: treat the store as a rebuildable cache, never crash on a missing or
  corrupt file (delete and resync within the request budget). Keep `UserDefaults` small.
- Every network or parsing failure is handled and shown; none may crash the app or block the UI.

**Proof**
- Add a request-counting test with a mock Xtream server: cold start ≤ 4 requests; warm start 0; guide
  browsing 0; one zap = 1 stream connection; failures back off as specified.
- Add a stress test with a generated 200 MB XMLTV and 20,000 channels checking peak memory and time.
- In debug builds, log every provider request (endpoint, bytes, duration, status, no credentials) and
  show "Requests in the last 24 h" in Settings › Accounts.
- Before writing the client, briefly look at how established open-source players handle this
  (for example Kodi's `pvr.iptvsimple`) and tell me if they do anything better than these rules.

### 1.5 Ignore this repo's upstream contribution workflow
`CLAUDE.md` and `AGENTS.md` describe Silo's upstream process (cross-client parity issues, PR rules, AI
disclosure). This is **my own fork, for my own use**:
- Do **not** open issues or pull requests anywhere, and do not contact other repositories. Pushing my
  own `livetv` branch to **my** fork (`origin`) is fine; never push to `upstream`.
- Do not create PRs here either unless I ask.
- Still follow `CLAUDE.md`'s technical guidance: XcodeGen, Swift/SwiftUI conventions, `docs/tvos-focus.md`
  for focus work, and its testing guidance. Its local build commands and the `mac-builder` skill don't apply
  to me: build and test in CI (§0.1).

## 2. Design. The attached designs are the spec, and matching them matters most

The designs are in `LiveTV-Design/` at the repo root:
- `screens/*.png`: **3840×2160 (4K)** renders of every screen and state.
- `source/*.dc.html`: the HTML source of each screen, written on a 1920×1080 grid. These are the
  **exact** measurements, colours, radii, font sizes, opacities and animation timings. When a PNG and the
  source disagree, the source wins.

### 2.1 4K: how the units map
- Apple TV 4K lays out UI in a **1920×1080-point** space and renders it at **@2x = 3840×2160 pixels**.
  So: **1 unit in `source/*.dc.html` = 1 pt in SwiftUI = 2 px in `screens/*.png`.** Do not double the
  numbers in code, or the UI will come out twice the intended size.
- Everything must be crisp at 3840×2160:
  - Vector icons (SF Symbols or PDF/SVG assets with "Preserve Vector Data"), never low-res bitmaps.
  - Any raster asset ships at @2x (and @1x for HD Apple TV).
  - Channel logos (`stream_icon`) are downloaded and decoded for the 2x pixel size of their frame
    (56 pt tile = 112 px; 72 pt = 144 px), cached, and drawn with high-quality interpolation. Use Nuke
    (already a dependency) with a size-aware processor.
  - Hairlines are 1 px (0.5 pt) where the design shows 1 unit borders on glass panels; strokes of 2 units
    and up are in points.
- Verify on the **Apple TV 4K** simulator only (in CI), and take screenshots at native 3840×2160 to
  compare against `screens/`.
- `DESIGN_SPEC.md`: the tokens and behaviours pulled out of the source.
- Live canvas (for me, may not be readable by you): https://claude.ai/artifact/7AwBkzpkAT4n4EucCSaBej

Rules:
- Build them in SwiftUI to match **pixel-for-pixel at 3840×2160** on Apple TV 4K (points as in §2.1): layout, spacing, sizes, colours,
  corner radii, focus states, transitions. Do not "improve" or re-interpret them. If something can't be
  done natively, stop and ask before changing the design.
- The mockups use Inter as a stand-in for **SF Pro**; use the system font with the same sizes and weights.
- Use Silo's existing top navigation bar and its look; add "Live TV" as a tab between **Series** and
  **For You**, with the small red live dot shown in the designs.
- Where a value already exists in Silo's `DesignSystem/` or `Theme/` and matches, reuse it (read-only).
  Otherwise define Live TV tokens in `tvOS/LiveTV/Design/LiveTVTokens.swift`.
- Focus: use the native tvOS focus engine and follow `docs/tvos-focus.md`. The focused element is the
  **white pill/tile with black text, scale ~1.03–1.045 and a soft shadow**, as in the screens.
  Never mix row-level focusables with manual focus moves.
- After each screen, have CI render it on the Apple TV 4K simulator at 3840×2160 (§6), download the
  screenshots, open them next to the matching PNG and compare. Fix differences before moving on. Commit
  the accepted screenshots to `LiveTV-Design/build-check/`.
- For screenshots, add a **demo mode** (Debug builds only, enabled by a launch argument such as
  `-LiveTVDemo`) that loads local fixture data matching the designs (same channels, times and states) with
  no network. A UI test target (new, under `iosApp/Tests/LiveTV/` or its own folder) launches the app in
  demo mode, drives focus to each designed state (01–10) and saves `XCUIScreen` screenshots as CI
  artifacts named like the design files.

### Screens and states to build
1. **Guide (EPG)**: `01-guide-categories-focused.png`, `02-guide-epg-focused.png`
   - When the Live TV tab opens, the **Categories sidebar** on the left is focused (Xtream live
     categories with counts, e.g. "UK | Sky Sports"; Favourites first; locked adult groups show a padlock).
     The guide sits pushed right at 50% opacity.
   - Focus moving right **into the EPG** slides the sidebar out (`translateX(-112%)` + fade, 0.5 s,
     `cubic-bezier(.2,.8,.2,1)`), and the grid slides back to x = 88 at full opacity. Only the EPG is
     focusable now. A pill "‹ {category} · {n} channels" shows where the sidebar header was.
   - Pressing **left from the first column** (or Menu/Back) brings the sidebar back.
   - Hero area above shows the focused programme: Live / Up Next / Catch-up states with Watch Live,
     Start Over (only if `tv_archive`), Remind Me, Play from Start, favourite star, more.
   - Red now-line and time bubble; airing cells carry the inset progress bar; past cells dimmed;
     programmes that started before the window show a "‹" chevron and "Started HH:MM".
   - Right and bottom edge fades; rows and time axis scroll smoothly, keeping the focused cell in view.
   - A **Live TV Settings** entry is needed but was not drawn: add it as the last row of the
     Categories sidebar (gear icon, same row style). Ask me if you'd rather put it elsewhere.
   - Empty state (no account yet): not drawn either. Show the Add Xtream Account form from Settings
     full-screen in the same style, and ask me to review it.
2. **Live player**: `03-player-live.png`, `04-player-behind-live.png`
   - Same layout as Silo's VOD player. Scrubber covers the **current programme** (start to end): solid
     where you can rewind (DVR window or catch-up), dotted where it hasn't aired yet, red tick at the
     live edge, white thumb at the playhead.
   - Left time: playhead clock time plus "−m:ss behind live" when behind. Right: "Xh Ym left · Ends HH:MM".
   - Buttons: −10 s, play/pause, +30 s (disabled at the live edge), **LIVE** (red when at the edge,
     becomes outlined "Go Live" when behind), Guide, Channels, Playback Menu, close.
   - Channel badge top-left, clock and "Swipe to change channel" top-right. Up/Down on the remote's
     touch surface zaps channels within the current category.
3. **Playback stats HUD**: `05-stats-hud.png`. Toggled from the Playback Menu (and on by default if the
   setting is on). Updates every second; frosted glass panel top-right; layout exactly as drawn.
4. **Live TV Settings**: `06`–`10-settings-*.png`. Accounts, TV Guide, Channels, Playback, Parental
   Controls. Note the Accounts screen states **"Content: Live TV only"**; there is no option to show
   provider movies or series, and there must not be one.

## 3. Player: use AetherEngine and everything it already supports for live

Silo depends on AetherEngine through its fork, pinned in `iosApp/project.yml`
(`https://github.com/Silo-Server/AetherEngine`, exact revision). Use **that** package; don't add another.
Before writing player code, read in the resolved package checkout: `docs/api.md`, `docs/architecture.md`,
`Sources/AetherEngine/AetherEngine+Live.swift`, `PlayerState.swift` (`LoadOptions`),
`PlaybackClock.swift`, `Diagnostics/LiveTelemetry.swift`. Also read Silo's `docs/tvos-player/` and
`Screens/Player/AetherLoadSpec.swift` to see how Silo configures the engine for VOD (copy the approach,
don't import or edit those types).

Wire up, at minimum:
- `LoadOptions.isLive = true` for live channels, and `dvrWindowSeconds` for the rewind window
  (setting; default 1800). Use `liveJoinProfile` (`.fastZap` default; "Normal/Large buffer" setting may
  map to `.standard`), `httpHeaders` (User-Agent from settings), `liveBlockingReload` left `nil` (auto,
  which is designed for IPTV origins) unless a setting says otherwise.
- Live edge: `clock.liveEdgeTime`, `clock.isAtLiveEdge`, `currentItemLiveEdgeTime`,
  `seekToLiveEdge(offsetSeconds:)` for "Go Live"; `seek(to:)` within the DVR window for −10/+30.
- Reconnect-on-drop is built in; surface `$playbackPhase` / `$errorInfo` in the UI and honour the
  Auto-reconnect setting.
- Deinterlacing for interlaced broadcast (hardware path), live subtitle renditions, teletext
  (`setTeletextPage`), audio track selection, `$videoFormat`, `$audioDelivery`, `$videoRoute`.
- Catch-up and "Play from Start" on `tv_archive` channels: load the Xtream `/timeshift/` URL as a
  non-live item with a known duration.
- Fast zapping: consider `prewarm(url:httpHeaders:byteBudget:)` for the next and previous channel.
- **4K video**: play 2160p, HDR10, HLG and Dolby Vision live channels at native resolution through the
  engine's normal route, and follow Silo's existing Match Content / display-criteria behaviour (read how
  the VOD player does it; do not change it) so the TV switches to the channel's frame rate and dynamic
  range. Show the real format in the guide badges, player and HUD (e.g. `2160P HDR10`, `1080I → 1080P`),
  taken from `$videoFormat`, never hard-coded.
- **Stats HUD** reads `liveTelemetry` (`instantBitrateMbps`, `averageBitrateMbps`, `observedFps`,
  `droppedFrameCount`, `forwardBufferSeconds`, `networkThroughputMbps`, `avSyncGapMs`, …) plus clock and
  format publishers. Keep a 60-sample ring for the bitrate chart. Only show fields the engine provides;
  for anything the design shows that Aether doesn't expose, show "–" and tell me in your report.
- List any AetherEngine live feature you found but did not wire up, and why.

## 4. TrueHD Atmos: turn the hidden setting back on, and use it in Live TV

What I found in the code (please verify):
- Silo's TrueHD setting is `PlayerSettings.trueHDAtmosEnabled` (default `true`), toggled in
  `tvOS/Screens/Settings/TVPlaybackSettingsView.swift`. The row only appears when
  `AetherObjectAudioPolicy.isAvailable` (in `Screens/Player/AetherLoadSpec.swift`) is true.
- `isAvailable` checks `AetherEngine.OptionalComponent.trueHDObjectAudio.isBuiltIn`, which is false because
  Silo's AetherEngine fork is built **without** the `TrueHDObjectAudio` package trait (all traits are off
  by default; the fork notes Silo doesn't take on the licensing).

What I want:
1. Enable the `TrueHDObjectAudio` trait on the AetherEngine package for this app, with the smallest
   possible change (a `LIVETV-HOOK`). First check whether XcodeGen's `packages:` section in `project.yml`
   supports traits. If it doesn't, find the least invasive working alternative and **ask me before
   choosing**. Do not change the pinned revision.
2. That alone should make the existing TrueHD Atmos toggle reappear in Silo's Playback settings with no
   code change to the VOD side. Confirm it does (CI build log showing the component is built in, plus a CI
   screenshot of the settings row) and that VOD playback is otherwise unchanged.
3. In the live player, pass `objectAudioRendering` the same way Silo does
   (`.apac(.l714)` when enabled and available, else `.off`), driven by the Live TV setting
   "TrueHD Atmos" in Live TV Settings › Playback (its own key, default on). Show "TrueHD Atmos" in the
   HUD's audio section and in the audio track list when active.
4. Be accurate with me about what tvOS does: Apple TV cannot bitstream TrueHD to a receiver. Aether
   decodes it and delivers the objects as APAC/multichannel PCM. Report what actually reaches the output
   (`$audioDelivery`) and don't call it "passthrough" in the UI.

## 5. Architecture (suggested; adjust if the codebase suggests better, but keep it inside LiveTV/)

```
tvOS/LiveTV/
  Xtream/        XtreamClient (async/await, URLSession), endpoint enum (live-only), models, errors
  EPG/           streaming XMLTV parser, short-EPG fallback, on-disk cache, time-shift offset, refresh scheduler
  Store/         LiveTVStore (accounts, categories, channels, favourites, locks), Keychain, settings
  Player/        LivePlayerController (AetherEngine wrapper), LivePlayerView, StatsHUD
  Guide/         GuideView, CategoriesSidebar, EPGGrid (virtualised: 400+ channels × 3 days must scroll smoothly)
  Settings/      LiveTVSettingsView and sections
  Design/        LiveTVTokens, shared components (FocusPill, Switch, Badge, ProgressBar)
  UPSTREAM_TOUCHPOINTS.md
```
- Multiple Xtream accounts; show account status, expiry, max/active connections from `user_info`.
- Respect `max_connections`: stop the previous stream before zapping.
- The EPG must stay responsive with large XMLTV files (100 MB+); follow §1.4 exactly.
- Parental lock: PIN in Keychain; locked groups hidden or blurred as per settings.

## 6. Verification

- **CI workflow** `.github/workflows/livetv-ci.yml`, on `macos-26` (or the newest GitHub-hosted image with
  Xcode 26+; select the Xcode version explicitly), triggered on pushes to `livetv` and `workflow_dispatch`:
  install `xcodegen` (brew), `cd iosApp && xcodegen generate`, build `SiloTV`, `Silo` and `SiloMac` unsigned
  (`CODE_SIGNING_ALLOWED=NO`), run the existing test suites plus the Live TV tests on an Apple TV 4K
  simulator, run the screenshot UI test, and upload logs, a readable test summary and the screenshots as
  artifacts. All three apps must build and the existing tests must pass unchanged.
- New unit tests: Xtream URL builder (including the no-VOD test), JSON decoding against sample
  payloads, XMLTV parsing, time-shift and timezone handling, guide layout maths, DVR/live-edge state.
- CI screenshots from the Apple TV 4K simulator (3840×2160) vs `LiveTV-Design/screens/` for every screen and state (§2).
- `git diff upstream/main --stat` shows only `tvOS/LiveTV/**`, `Tests/LiveTV/**`, `LiveTV-Design/**`,
  `scripts/livetv-sync.ps1` and the hooks listed in `UPSTREAM_TOUCHPOINTS.md`.
- Never put my real Xtream account in code, commits, CI secrets or logs. CI only uses the mock server and
  demo fixtures. I will test with my real account on my Apple TV (Phase 8).

## 7. Work in phases, stop at each checkpoint

0. **Set up my fork and cloud builds (do this first).**
   - Check the Windows tools: `git` (Git for Windows) and `gh` (GitHub CLI). If `gh` is missing, install it
     with `winget install --id GitHub.cli`. Do not install anything macOS-related.
   - Run `gh auth status`. If I'm not logged in, stop and ask me to run `gh auth login` myself in a terminal
     (never ask me for a password or token in chat). Make sure the login has the `workflow` scope
     (`gh auth refresh -s workflow`), so you can push the CI workflow file.
   - Ask me one question before creating anything: **a normal GitHub fork** (public, because forks of a
     public repo are always public) **or a private copy**. Tell me the trade-off: GitHub-hosted macOS
     runners are **free and unlimited for public repos**, but a private repo uses my monthly Actions
     minutes, which macOS burns 10× faster (GitHub Free is about 200 macOS minutes a month). Recommend the
     public fork.
   - Normal fork: `gh repo fork Silo-Server/silo-apple --clone --remote --default-branch-only -- -c core.autocrlf=false -c core.longpaths=true`
     in the workspace folder. This creates the fork on my account, clones it to `./silo-apple`, sets
     `origin` to my fork and `upstream` to `Silo-Server/silo-apple`.
     Private copy: `gh repo create <my-username>/silo-apple --private`, clone
     `https://github.com/Silo-Server/silo-apple.git` with the same `-c` options to `./silo-apple`, rename
     that remote to `upstream`, add my new repo as `origin`, and push `main` to it.
   - If a repo named `silo-apple` already exists on my account, don't overwrite or delete it: ask me.
   - In the clone: `git config core.autocrlf false`, `git config rerere.enabled true`, create and switch to
     a branch `livetv`, move the `LiveTV-Design` folder from the workspace into the repo root.
   - GitHub turns Actions off for new forks. Check with `gh api repos/{owner}/silo-apple/actions/permissions`;
     if they're off, ask me to open the fork's **Actions** tab on github.com and click the button to enable
     workflows (or enable it via `gh api` if I agree). Then list upstream's workflows and propose which to
     disable in my fork (release, Discord, contribution gates and similar have no business running there).
   - Add `.github/workflows/livetv-ci.yml` (§6), but for now it only builds the **unchanged** app and runs
     the existing tests. Commit "Add Live TV design handoff and CI", push with `git push -u origin livetv`,
     and watch the run. It must be green before we change any app code; if the upstream app itself fails
     to build in CI, show me the log.
   - From now on, work **only inside `./silo-apple`**. Tell me its full path, so I can add it as its own
     project in T3 Code for future threads. **Wait for my OK.**
1. **Recon (no code).** Read the repo, `CLAUDE.md`, `docs/tvos-focus.md`, `docs/tvos-player/`, the
   resolved AetherEngine package and my designs. Report: the exact hook points you'll need (file and
   line), how traits can be enabled for the package, what AetherEngine exposes for live and HUD stats,
   and anything in my designs that can't be built natively. **Wait for my OK.**
2. Xtream client, models, store, Keychain, EPG parsing, with tests, including the request-budget and
   memory tests from §1.4. Show me the request log of a cold and a warm start. No UI.
3. Guide screen (sidebar and EPG with the focus behaviour), compared against screenshots 01/02.
4. Live player and stats HUD, compared against 03/04/05.
5. Live TV Settings, compared against 06–10.
6. TrueHD trait and wiring (§4). Ask before the `project.yml` change.
7. Sync script, `UPSTREAM_TOUCHPOINTS.md`, final verification and a short report: what's done, the
   hooks, deviations from the design (should be none), anything blocked.
8. **Getting it onto my Apple TV (optional, ask me first).** Without a Mac, the only way to install on a
   real Apple TV is **TestFlight**, which needs an Apple Developer Program membership. If I have one:
   add a separate, manually triggered workflow (new file) that signs and uploads a build with fastlane
   (the repo already uses it) using an App Store Connect API key I add myself as GitHub secrets, with my
   own bundle ID and team generated into the git-ignored `iosApp/Signing/Local.xcconfig` in CI only.
   Walk me through creating the API key and app record step by step. Never print secrets.

Ask me whenever a choice would add an upstream touchpoint, change the design, or affect VOD.
