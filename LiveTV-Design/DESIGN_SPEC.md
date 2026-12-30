# Silo Live TV design spec

Built for **Apple TV 4K**. All values below are in **points** on tvOS's 1920×1080-point layout grid,
which Apple TV 4K renders at @2x = **3840×2160 px**. So 1 unit here or in `source/*.dc.html` = 1 pt =
2 px in `screens/*.png` (which are 3840×2160). The source of truth is `source/*.dc.html`; this file
pulls out the values most often needed. Fonts: the mockups use Inter as a
stand-in for **SF Pro**; use the system font with the same size and weight.

## Colour
| Token | Value | Use |
|---|---|---|
| bg.gradient | linear 180°: `#10232A` 0% → `#0A161C` 46% → `#070B10` 100% | Guide and Settings background |
| bg.glow | radial 900×560 at (80%, 22%), channel tint at 33% alpha → clear at 70% | Guide hero glow, follows focused channel |
| text.primary | `#FFFFFF` | |
| text.secondary | white 72% | nav items, meta line |
| text.tertiary | white 55–62% | captions, counts, small caps labels |
| surface.1 | white 5–7% | channel cells, chips, settings groups |
| surface.2 | white 11–14% | live programme cells, selected nav tab, ghost buttons |
| focus.bg / focus.fg | `#FFFFFF` / `#0B0D12` | every focused element |
| live | `#FF453A` | LIVE pill, now-line, time bubble, live tick, nav dot |
| success | `#34C759` (switch on), `#4ADE80` (ACTIVE badge text) | |
| warning | `#FFD60A` | latency meter |
| destructive text | `#FF6B61` | Remove |
| player.scrim | 180°: black 55% → 0 at 22% → 0 at 48% → black 86% | live player |
| hud.panel | `rgba(16,19,24,0.74)` + blur 40 + saturation 1.4, border white 10%, radius 28 | stats HUD |

Channel tile tints in the mockups are placeholders; real tiles show each channel's `stream_icon`.

## Type (size / weight)
- Nav tab 26 / 500 (selected 600) · Wordmark 42 / 700
- Guide hero title 56 / 700, tracking −1.2 · meta 22 / 400 · description 22, line height 1.45, max 2 lines
- Status pill 16 / 700, tracking 1.6, caps
- Programme cell title 21 / 600 · time 16 / 400 at 62%
- Channel name 21 / 600 · number 18 / 600 at 55%, tabular · badges 12 / 700, tracking 1
- Category row 22 / 500 (focused 600) · count 18 at 55%
- Time ruler 19 / 600 at 66% · now bubble 17 / 700
- Player title 38 / 700 · subtitle 20 · times 28 / 600, tabular · buttons 24 / 600
- HUD bitrate 50 / 700 · small caps labels 14 / 700, tracking 1.8 · rows 18
- Settings title 46 / 700 · section rows 24 / 600 · list rows 22 / 500 · subtitles 16 at 60%

## Radii and sizes
- Buttons and pills: fully rounded (height 52–64). Round icon buttons 64–66.
- Programme and channel cells: 88 tall, radius 14, row gap 10, cell gap 8.
- Category rows: 62 tall, radius 16, gap 6 · Settings section rows 84 tall, radius 18.
- Hero preview tile: 540×304, radius 20 · HUD panel width 760, radius 28.
- Page margins: 88 (guide and settings), 160 (player controls), 72 (HUD).

## Motion
- Easing everywhere: `cubic-bezier(0.2, 0.8, 0.2, 1)`.
- Focus: scale 1.03 (rows, pills) to 1.045 (programme cells; a wide cell grows at most 3 pt a side, so it never runs into its neighbours), 0.28–0.32 s; shadow `0 22 48` black 55%.
- Sidebar hide/show: translateX −112% plus fade to 0, 0.5 s; guide `left` 536 → 88 and opacity 0.5 → 1, 0.5 s.
- Background glow and preview tile tint cross-fade 0.5 s once focus rests on another channel (no glow over the player, where the picture is hidden while the guide is up).
- Scrubber thumb and played bar 0.35 s; HUD meters 0.6 s; LIVE dot pulse 1 s.

## Guide layout
- Top nav at y 58, height 60. Hero y 150–460. Toolbar row y 494 (height 52). Time ruler y 572 (height 40).
- Channel column 280 wide; the programme track starts 14 to its right. **8.8 pt per minute** (30 min = 264); rows 80 high, 8 apart; cell title 19, time 15 (December 2026: about 8% smaller than the first design, so more fits).
- Categories sidebar: x 88, width 420, from y 494 to the bottom; header "CATEGORIES" plus group count.
- Sidebar mode: guide starts at x 536, 50% opacity, no programme focused. EPG mode: sidebar hidden,
  guide at x 88, category pill at (88, 494).
- Now line: 2 pt `live` with a 12 pt glow, from the ruler to the bottom; bubble centred on it.

## States worth matching
- Programme cell: past (surface 3.5%, text 55%), live (surface 11% plus progress bar), upcoming (surface 6%),
  focused (white).
- Hero pill: LIVE (red, white dot) / UP NEXT / CATCH-UP (white 16%). Primary button: Watch Live / Remind
  Me / Play from Start. "Start Over" only on live programmes on `tv_archive` channels.
- Player LIVE button: red filled at the live edge; outlined "Go Live" with a red dot when behind. +30 s is at
  35% opacity at the live edge.
- Problem card: other versions of a live channel come first ("Try FHD version", at most two), then Try again. Below
  them, "Other channels in <category>" opens the mini guide on that category; Back returns to the button.
  Backups always come from the channel's own category (another provider's copy: a category of the same name).
  Settings › Playback › Switch to a backup automatically is off by default; on, a stream at fault is replaced without
  asking (twice at most, same channel by name only) and a pill at the top says so. Playback Menu › VERSIONS lists the
  versions in the category.
- Reminders (⋯ › Reminders): coming up by day, then "every time it's on" with the next showing. Live TV tab only;
  they follow programmes that move in the guide.
