| 1 | `iosApp/iosApp/tvOS/Navigation/TVTopMenuBar.swift` | `enum TVRootDestination`, after upstream's `case liveTV` | The tab's root case `case iptv` (`.liveTV` is Silo's own Live tab since #1602) | Add the case to whatever enum lists the tvOS bar's roots. |
| 2 | same | `var panel`, after `case .home, .calendar, .liveTV: return nil` | Live TV has no dropdown panel | Add `case .iptv: return nil`. |
| 3 | same | `var title`, after `case .liveTV` | Tab label from the `LiveTV` string table | Add `case .iptv: return LiveTVText.tabResource` to the title switch. |
| 4 | same | `var name`, after `case .liveTV: "liveTV"` | Accessibility / `AgentState` name for the tab | Add `case .iptv: "iptv"`. |
| 5 | same | `rootButton(_:index:count:compact:)`, after `Text(root.title)` | Red live dot before "Live TV" | Add `.modifier(LiveTVTabDot(root: root))` directly after the tab label `Text`. |
| 6 | same | `rootPanelHint(for:)`, after `case .home, .calendar, .liveTV: return ""` | No panel, so no hint | Add `case .iptv: return ""`. |
| 7 | `iosApp/iosApp/tvOS/Navigation/TVMainTabView.swift` | `TVRootPage.body`, after the `.root(.libraryType)` case | The page the tab shows | Add `case .root(.iptv): LiveTVRootView(focusRequest:isTopMenuFocused:onTopMenuFocusRequest:)` with the same arguments the other pages get. |
| 8 | same | `panelBody(for:isActive:)`, after `case .home, .calendar, .liveTV: EmptyView()` | No dropdown panel | Add `case .iptv: EmptyView()`. |
| 9 | same | `private var visibleRoots`, after the `TVRootDestination.visibleRoots(...)` call | Puts Live TV between the library tabs and For You | Append `.withLiveTV` to the expression the shell uses for its bar roots. |

### Silo's own Live TV (upstream #1602, merged 2026-12-26)

Silo now has its own Live TV for channels its server offers: the "Live" tab
(root `.liveTV`, after Calendar, shown only when the server has it on), code in
`iosApp/iosApp/LiveTV/`, `Screens/LiveTV/` and `tvOS/Screens/LiveTV/`, types
named `LiveTV*`. It is VOD-side code under the contract: never edited here,
and it shares nothing with this fork's tab. The fork's types and files that
had the same names are now `IPTV*` (`IPTVStore`, `IPTVChannel`,
`IPTVSettings`, `IPTVGuideView`, `IPTVGuideHero`, `IPTVGuideRow`,
`IPTVGuideCell`, `IPTVOnAir`, and `IPTVFixtures` / `IPTVStoreTests` in the
tests). If upstream adds another clash, rename the fork's side the same way,
file name included (Swift refuses two files with one name in a module). Name
new fork types `IPTV*`.
# Live TV: upstream touchpoints

Everything Live TV adds lives in new paths:

- `iosApp/iosApp/tvOS/LiveTV/**` (app code, strings, assets)
- `iosApp/Tests/LiveTV/**` (tests; compiled into `SiloTVTests` by the existing
  `Tests` glob in `project.yml`, guarded with `#if os(tvOS)` because
  `SiloTests` uses the same glob)
- `LiveTV-Design/**` (design handoff and accepted screenshots)
- `.github/workflows/livetv-ci.yml` (fork CI)
- `.github/workflows/livetv-upstream-sync.yml` (nightly upstream merge, build and release)
- `scripts/livetv-sync.ps1` (upstream sync)
- `scripts/livetv-codemagic.mjs` (by-hand backup IPA build when GitHub has no Mac free)

Every edit to an upstream file is a hook tagged `LIVETV-HOOK` (a one-line
Swift or YAML hook, or the one block at the end of `AGENTS.md`),
listed below. Each is an **added** line; no existing upstream line is
modified, so a 3-way merge only conflicts if upstream edits the line next to
it. To find them all: `git grep -n "LIVETV-HOOK" -- iosApp AGENTS.md`.

## Hooks

| # | File | Next to | Why | Re-apply if upstream moves it |
|---|---|---|---|---|
| 1 | `iosApp/iosApp/tvOS/Navigation/TVTopMenuBar.swift` | `enum TVRootDestination`, after `case calendar` | The tab's root case `case liveTV` | Add the case to whatever enum lists the tvOS bar's roots. |
| 2 | same | `var title`, after `case .calendar` | Tab label from the `LiveTV` string table | Add `case .liveTV: return LiveTVText.tabResource` to the title switch. |
| 3 | same | `rootButton(_:index:count:)`, after `Text(root.title)` | Red live dot before "Live TV" | Add `.modifier(LiveTVTabDot(root: root))` directly after the tab label `Text`. |
| 4 | same | `rootPanel(_:)`, after `case .home, .calendar: return nil` | Live TV has no dropdown panel | Add `case .liveTV: return nil`. |
| 5 | same | `rootPanelHint(for:)`, after `case .home, .calendar: return ""` | No panel, so no hint | Add `case .liveTV: return ""`. |
| 6 | `iosApp/iosApp/tvOS/Navigation/TVMainTabView.swift` | `TVRootPage.body`, after the `.root(.libraryType)` case | The page the tab shows | Add `case .root(.liveTV): LiveTVRootView(focusRequest:isTopMenuFocused:onTopMenuFocusRequest:)` with the same arguments the other pages get. |
| 7 | same | `persistentPanels`, after `case .home, .calendar: return nil` | No dropdown panel | Add `case .liveTV: return nil`. |
| 8 | same | `panelBody(for:isActive:)`, after `case .home, .calendar: EmptyView()` | No dropdown panel | Add `case .liveTV: EmptyView()`. |
| 9 | same | `private var visibleRoots`, after the `TVRootDestination.visibleRoots(...)` call | Puts Live TV between the library tabs and For You | Append `.withLiveTV` to the expression the shell uses for its bar roots. |

| 10a | `iosApp/iosApp/tvOS/Navigation/TVTopMenuBar.swift` | `var name`, after `case .calendar: "calendar"` (upstream added this switch on 2026-12-23, #1549) | Accessibility / `AgentState` name for the tab; without it the switch isn't exhaustive and the app doesn't build | Add `case .liveTV: "livetv"`. |

Why 9 and not 2: Swift requires every `switch` over `TVRootDestination` to
handle the new case, so each of those switches needs one line. Hook 9 sits on
the shell's own property rather than in `TVRootDestination.visibleRoots`, so
upstream's `TVTopMenuRootsTests` (which assert that function's exact output)
keep passing unchanged.

### TrueHD Atmos trait (approved, brief §4)

| # | File | Next to | Why | Re-apply if upstream moves it |
|---|---|---|---|---|
| 10 | `iosApp/project.yml` | `packages: › AetherEngine`, after `revision:` | `traits: [TrueHDObjectAudio, DTSXObjectAudio]` builds AetherEngine with LibTrueHD and its DTS:X decoder (FFmpeg dca heights, no extra package), so `AetherObjectAudioPolicy.isAvailable` is true: Silo's hidden Playback › TrueHD Atmos row appears, VOD and Live TV request APAC for TrueHD Atmos and DTS:X heights. `DolbyVisionFelCurves` (added 2026-12-17, owner's request) folds a Dolby Vision Profile 7 FEL source's enhancement layer into the Profile 8.1 RPU on the native route, for VOD (Blu-ray remuxes); AetherEngine turns it on by itself when built in (`LoadOptions.foldsDolbyVisionFEL` defaults true), so no Silo code changes, and it adds no package (LibDovi is already linked). The pinned revision is unchanged. | Keep the line under whichever package entry points at AetherEngine. |

Notes:

- XcodeGen reads `traits:` from **2.46.0**. Upstream's CI pins 2.43.0, which
  silently ignores the key (the app then builds without the trait, exactly as
  upstream does). The fork's CI installs a current XcodeGen and fails if the
  trait didn't reach `project.pbxproj`.
- The trait adds the `LibTrueHD` package, which upstream's
  `Package.resolved` doesn't list. CI resolves it on each run (within
  AetherEngine's own `upToNextMinor(from: "3.1.0")`) and does not commit the
  changed `Package.resolved`, because that file sits in the generated project
  and would conflict on every upstream merge.
- AetherEngine notes the component may be subject to third-party patent
  licensing; this is a personal build and the owner accepted that.

### Agent instructions (approved by the owner, 2026-12-09)

| # | File | Next to | Why | Re-apply if upstream moves it |
|---|---|---|---|---|
| 11 | `AGENTS.md` (read through `CLAUDE.md`) | The end of the file, after `## Security & Configuration Tips` | The fork's unbreakable contract for agents: the §1 rules of `PROMPT.md`, the owner's standing rules, and how to keep merges and runtime conflict-free with VOD. One block, opened by an HTML comment tagged `LIVETV-HOOK`. | On a conflict take upstream's `AGENTS.md`, then append the block again from the fork's last version (`git show HEAD~1:AGENTS.md`). Keep it at the end: upstream edits the top and middle of the file. |

This hook is a whole section rather than one line, because agents only read
the file they are pointed at. It sits after upstream's last section, where
upstream's edits rarely land; a conflict there means upstream appended a
section too, and the fix is to keep both, with this block last.

## Remotes and merge setup (done in Phase 0)

```
origin    https://github.com/b78691/silo-apple.git        (your fork; push livetv here)
upstream  https://github.com/Silo-Server/silo-apple.git   (never push)
```

Repository-local git config in the clone:

```
core.autocrlf = false     # keep LF endings; Windows would otherwise rewrite every file
core.longpaths = true
rerere.enabled = true     # remember how a conflict was resolved and reuse it next merge
```

`scripts/livetv-sync.ps1` fetches `upstream`, merges `upstream/main` into
`livetv`, pushes, runs the Live TV CI and prints `git diff upstream/main --stat`.
That diff should list only the Live TV paths above plus the two navigation
files with these hooks.
