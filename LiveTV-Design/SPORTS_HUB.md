# Sports Hub

Built in `iosApp/iosApp/tvOS/LiveTV/Sports/` (tests: `iosApp/Tests/LiveTV/SportsHubTests.swift`). The
visual design, in every Live TV theme, is the "Silo Sports Hub" canvas. As built:

- **Entry**: a Sports button in the guide toolbar (next to Search); Back returns to the guide.
- **Country**: asked on the first open (the Apple TV's region suggested); changeable from the hub's
  "UK channels first" button or Live TV Settings › Channels › Sports, which also has Hide scores.
- **Theme**: the hub and Where to watch use `LiveTVTheme` like the guide (background, tint, selection);
  the player's Live games panel and score chip are over video and keep the player's own colours.
- **Player**: a score chip above the title while the channel shows a live matched game, and a Live games
  button (only when other games are on) that switches channel; Up/Down then moves between the channels
  showing that game.
- **Watch all live**: Multiview with up to four live games, each added only while its provider has a
  free connection.
- **No schema change**: matching reads only channels whose name or group says sport, through the existing
  per-channel listings index, one day at a time.

A Live TV screen that answers one question: **which game is on, and which of my channels shows it?**
Scope: European football first (Premier League, Champions League, LaLiga, Serie A, Bundesliga,
Ligue 1, Eredivisie), Formula 1, then the NBA, NFL, NHL and men's college basketball. The league row lists them
in that order (`SportsLeague.allCases`). Everything lives in `tvOS/LiveTV/Sports/**`;
no upstream hook beyond what Live TV already has.

## 1. What other apps do (and what we take)

| App | What works | Taken here |
| --- | --- | --- |
| Apple TV app, Sports | Live Now row on top, big score cards, My Sports teams, Multiview of up to 4 games | Live Now hero, Multiview of live games, favourite teams later |
| YouTube TV | Scores and key plays beside the stream, sports multiview presets | "Watch all live" into Multiview |
| Fubo (FanView) | A score widget next to the picture, one click from a score into the game | Score chip in the player banner when the channel is showing a matched game |
| LiveSoccerTV-style guides | Per-match "where to watch", grouped **by country** | The country-first channel list (your UK-on-top ask) |

None of the IPTV players we looked at match fixtures to the provider's own channels. That is the
feature: the provider's XMLTV already lists the games, it just isn't joined up.

## 2. Data

### Fixtures and scores: ESPN's public scoreboard (free, no key)
`https://site.api.espn.com/apis/site/v2/sports/{sport}/{league}/scoreboard?dates=YYYYMMDD`

| League | Path |
| --- | --- |
| Premier League | `soccer/eng.1` |
| Champions League | `soccer/uefa.champions` |
| LaLiga | `soccer/esp.1` |
| Serie A | `soccer/ita.1` |
| Bundesliga | `soccer/ger.1` |
| Ligue 1 | `soccer/fra.1` |
| Eredivisie | `soccer/ned.1` (`soccer/por.1` if Portugal instead) |
| Formula 1 | `racing/f1`: one event per Grand Prix with a competition per session (FP1-3, SS sprint qualifying, SR sprint, Qual, Race), each with its own start and drivers by `order`. A date returns the weekend when it has a session that day. Each session is a fixture with `race` set; both "teams" are the Grand Prix with the F1 mark, and cards show the session and P1 (hidden with Hide scores). Guide listings match on the place ("Monaco Grand Prix") and the session word. |
| NBA | `basketball/nba` |
| NFL | `football/nfl` |
| NHL | `hockey/nhl` |
| College Basketball | `basketball/mens-college-basketball` (the feed's default: games with a ranked or featured team, about a handful a night; `groups=50` would list all ~50 Division I games) |

Checked live on 2026-12-10: returns teams, crest URLs, team colours, kickoff (UTC), status, live score
and clock. Notes from the probe:
- **One day per request.** Date ranges (`20261212-20261218`) now return HTTP 400, so a week is 7 x 7 =
  49 small requests. They are cached to disk; a reopen inside the hour makes none.
- **Broadcasters are US only** (`geoBroadcasts` region `us`: Peacock, NBA TV, ...). That is why the
  channel side comes from the provider's EPG (below), not from ESPN.
- Unofficial and undocumented: it can change without notice. The client is one small adapter behind a
  `SportsFixtureSource` protocol, so it can be swapped.

Fallbacks considered:
- **TheSportsDB** (free key `123`): has fixtures and a per-event `lookuptv.php` with channel and
  country, but the free data is thin (2 broadcasters for Fulham v Brentford, Iceland and New Zealand;
  none for a Bucks game) and list endpoints are capped. Useful only as an optional hint.
- **football-data.org** (free key, 10 req/min): official, covers all six leagues, but no NBA and no
  TV data, and needs a sign-up key in Settings.

### Channels: the provider's own guide (no extra provider requests)
1. **Candidates**: the channels whose name or provider group says sport, and their listings for each
   match day's window, read through the existing per-channel index (no new index, no cache rebuild).
2. **Match**: a programme matches a fixture when both teams are found (normalised: accents, "FC",
   "AFC", "&", plus an alias table: Man Utd, Spurs, Wolves, PSG, Inter, Bayern, Leverkusen, Gladbach,
   Atleti, Betis, Sixers, Blazers, Cavs, ...) **and** it overlaps kickoff (start within 45 min before to
   15 min after). One team plus the league name is a weaker match, shown after strong ones.
3. **Country** for each channel, from (in order) the category name and the channel name prefixes
   providers use: `UK |`, `UK:`, `[UK]`, `GB`, `US`, `CA`, `IE`, `ES`, `IT`, `DE`, `FR`, `NL`, `PT`,
   `AR` (Arabic/beIN), `AU`, ... Unknown goes in "Other".
4. Results are cached per guide generation, so moving around the hub runs no queries.

This stays inside the fork's request budget: zero extra provider requests.

## 3. Screens

### First open: "Where are you watching from?"
A full-screen picker (flags, big focusable tiles): United Kingdom, Ireland, United States, Canada,
Spain, Italy, Germany, France, Netherlands, Portugal, Middle East (beIN), Australia, Other.
Pre-selected from the Apple TV's region. Stored as `livetv.sports.country`; changeable in Live TV
Settings > Sports. The chosen country's channels are listed first everywhere, the rest grouped by
country after it.

### The hub
```
 SPORTS               [All] PL  UCL  LaLiga  Serie A  Bundesliga  Ligue 1  Eredivisie  F1  NBA  NFL  NHL  NCAAB ›  (scrolls)
 ┌──────────────── LIVE NOW (hero cards, team-colour gradient) ────────────────┐
 │  ARS  2 - 1  CHE   67'        ▶ Sky Sports Main Event  🇬🇧  +4 channels    │
 └──────────────────────────────────────────────────────────────────────────────┘
 Today   Sat 12   Sun 13   Mon 14   ...                       [Watch all live ▸ Multiview]
 15:00  Fulham v Brentford          Premier League   🇬🇧 TNT Sports 1 · 🇺🇸 Peacock*  (6)
 17:30  Real Madrid v Sevilla       LaLiga           🇬🇧 Premier Sports 1 · 🇪🇸 DAZN  (9)
 22:00  Grizzlies v Bucks           NBA              🇬🇧 Sky Sports Mix · 🇺🇸 NBA TV  (3)
```
- **Live Now**: horizontal hero cards, crests on a gradient of the two team colours, score and clock
  refreshing every 60 s only while the hub is on screen and something is live. Select plays the top
  channel in your country; a long press opens "Where to watch".
- **Day strip and fixtures**: kickoff in local time, league badge, the first two channels from your
  country, and a count of all matched channels.
- **Where to watch** (match sheet): crests, venue, kickoff, then channels **grouped by country, yours
  first**, each with logo, the EPG programme title, and a live preview of the focused channel (the
  guide's existing muted preview, same connection budget rules). Buttons: Watch, Remind (reuses
  `LiveTVReminders`), Add to Multiview.
- **Watch all live**: opens Multiview with up to 4 live games, each on your country's best channel.
- **Player tie-in**: when the playing channel is showing a matched game, the banner shows the score.

Style: the Live TV theme tokens (`LiveTVTheme`), crests from ESPN's CDN through the existing logo cache,
no new fonts. Fixture and crest data are cached, so the hub opens instantly from the last load.

## 4. Build plan
1. `SportsFixtureSource` + ESPN adapter + disk cache, with fixture tests (recorded JSON).
2. Store: start-time index and candidate query; `SportsMatcher` (normalise, aliases, time overlap);
   `SportsCountry` (prefix parser). Unit tests with demo guide data (never the real account).
3. Country picker, hub, match sheet, Multiview hand-off, player score chip, Settings entry.
4. Demo data for screenshots; strings in `LiveTV.xcstrings`.
