<p align="center"><img src="docs/icon.png" alt="Lanewise icon" width="128"></p>

# Lanewise

A lightweight, native macOS companion and in-game overlay for League of Legends.

<p align="center">
  <img src="docs/screenshots/overlay.png" alt="The in-game HUD (left) and the Lanes tile as it appears in game while Tab is held (right)" width="640">
</p>

- **Champ select:** sets up your runes, item build and summoner spells when you lock in, and helps you
  pick and scout your lane
- **In game:** times enemy summoner spells and objectives, and tracks your CS per minute, gold lead,
  next item and next skill
- **After the game:** your match history with a grade and a timeline for every game, plus how today's
  session and your progress are going
- **Between games:** a tier list for every role, the runes, build and matchups of any champion, and for
  Teamfight Tactics a reference of the comps that are doing well
- **Native:** Swift and SwiftUI, a 6.5 MB download that idles at 0% CPU
- **Hands off the game:** only Riot's local APIs (the League client's local API and the official
  Live Client Data API); no code injection, no memory reading, no automation of gameplay
- **Mac-like:** light and dark appearance, your system accent color, a sidebar, an inspector, ⌘ shortcuts

It uses the League client already running on your Mac plus public build data. No account, no API key,
no Overwolf.

**Contents:** [Download](#download) · [Features](#features) · [Using Lanewise](#using-lanewise) ·
[How it works](#how-it-works) · [Build from source](#build-from-source) · [Development](#development)

## Download

Get `Lanewise.zip` from the [latest release](https://github.com/Aye-Shun/lanewise/releases/latest),
unzip it and drag **Lanewise** to Applications. It runs on macOS 14 or later, on Apple silicon and Intel.

Lanewise isn't notarized by Apple, so the first time you open it macOS will refuse. On macOS 15 or later,
go to System Settings → Privacy & Security and click **Open Anyway**; on macOS 14, right-click Lanewise →
**Open** → **Open**. On either, you can run this instead:

```bash
xattr -dr com.apple.quarantine /Applications/Lanewise.app
```

Or [build it yourself](#build-from-source).

After that, Lanewise updates itself: when a newer version is out, Overview and **Settings → General → Updates**
offer it, and *Update and Reopen* downloads it, checks it, puts it in place of the copy you have and reopens
Lanewise with your settings as they were. *Lanewise → Check for Updates…* (also in the menu bar menu) looks
right away. This works for the app in your Applications folder; a copy built from source is rebuilt instead.
If the new version can't open on this Mac, the one you had is put back and Lanewise says so.

### Upgrading from Recall

Lanewise was called Recall before version 1.1. If you're upgrading, your settings carry over: quit Recall,
delete it, and remove it from System Settings → General → Login Items.

## Features

### Champ select

When you lock in a champion, Lanewise sets up the common loadout for that champion and role:

- **Runes:** replaces the rune pages it made (the ones named "Lanewise: …") with one for this champion,
  and checks that League selected it
- **Item build:** adds a "Lanewise: *champion*" item set to the in-game shop (starter, core, boots and
  options for items 4 to 6)
- **Summoner spells:** sets the two common spells, keeping Flash on the key you choose (D or F)

Each part has its own switch in Settings. In ARAM it follows rerolls and swaps. Your own rune pages
and item sets are never changed, with one exception that is yours to turn on. If every rune page slot in
League is taken, Draft says so as champ select starts, while there is still time to delete one, or to click
*Replace Selected Page*: Lanewise's page then takes the place of the page you have selected (your first
page, if one of League's presets is selected). That happens once; afterwards Lanewise reuses its own page.
The switch is *Replace one of my rune pages when none is free* in Settings, and it is off until you turn it
on.

The **Draft** screen also shows the rune page (with a manual *Apply to Client*), spells, skill order,
the common build, a scouting table for your team and enemy picks as they lock in. On Summoner's Rift
you also get ban suggestions and each enemy's likely role and spells, plus:

- **Pick board:** until you lock in, the champions you could still pick for your role, from OP.GG's lane
  meta. Sort them by *Meta*, by *Matchup* against your lane opponent, by *Team fit* (damage mix and
  frontline) or by *Mine* (your own results and mastery). Banned and already picked champions are left
  out, and champions you don't own are dimmed. It only reads the draft: it never hovers or locks a
  champion for you.
- **Lane matchup:** how your champion fares against your lane opponent (head-to-head win rate and
  games, and who has the edge in lane), with the common runes, core items, spells and skill order for
  that matchup, what the opponent usually builds (their keystone, core items and spells) and a tip about
  them. Until the lanes are known, the opponent is predicted from the enemy picks. The tip is only shown before the game; once the game is live, only facts remain.
- **Builds from your rank:** runes, items and spells use games at your rank (Settings → General →
  *Builds from*: *My rank*, *Emerald and above* or *All ranks*), and widen, saying so, when there are too
  few games: to Emerald and above if you're Emerald or higher, then to all ranks (below Emerald, straight
  to all ranks). Ranked Flex uses Flex data; ARAM and other modes always use all ranks.
- **Situational items:** when the enemy team stacks healing, shields, tanks or one damage type, the late
  items from your champion's common builds that answer it, with the reason ("3 healers: anti-heal"). A few
  options, never a must-buy, and on Draft and Game Plan only, never on the in-game HUD.
- **Top players' builds:** the latest ranked game on your champion of up to five top players in a
  region (a setting, KR by default; Master and above come first), with their result, KDA, keystone and
  items. *Use these runes and items* copies them to the client, and only when you click it. Loaded when
  you open the section.

### Queue

Optionally accept matches for you (Lanewise waits 2 seconds so you can still decline, and never accepts
after you've answered), and get a Mac notification when a match is found while you're in another app.

### In-game HUD

A narrow column on the left edge of the screen (press ⌃⇧M to drag it somewhere else):

| Section | What it does |
|---|---|
| **Spell Timers** | One row per enemy with their two summoner spells. Click a spell when you see it cast and it greys out and counts down live. Accounts for Ionian Boots; click again to clear. Under the enemy's name is the game time the spell is back, to type to your team: League's in-game chat doesn't take text copied outside the game. As you mark them, the spells that are down and the time each is back (`Yasuo Flash 12:35, Zed Ignite 14:02`) also go on the clipboard, to paste into Discord or another app. |
| **CS/min** | Your CS per minute and total CS, plus the share of lane minions you've collected if you play top, mid or bot. |
| **Objectives** | When Dragon, Baron, inhibitors and, after a soul, Elder Dragon come back, counted from the kills Riot announces (times only). Before Baron, the same pit's row counts down to Void Grubs (8:00) and then the Rift Herald (15:00, until it is taken or leaves at 19:45). Click a Dragon, Elder Dragon or Baron row once it says *Up*, or press ⌃⇧D or ⌃⇧N for Dragon or Baron, to mark a kill you saw; click or press again to take the mark back. An optional sound plays shortly before a respawn. |
| **ARAM Augments** *(off by default)* | ARAM Mayhem only: a reference list of the augments that perform well on your champion, from OP.GG. |
| **Gold Diff** *(hold Tab)* | Item-gold lead over your lane opponent, the team difference, and a per-lane chart. |
| **Next Item** *(hold Tab)* | The next item of the common build, adjusted to what you already own, with the gold you still need. Under it, the skill to level next (OP.GG's order for your champion against the points the game reports, *Level up* when a point is waiting) and the max order. |

Spell Timers, CS/min and Objectives stay up all game. Gold Diff and Next Item appear in a second tile underneath
while Tab is held, or always if you turn on *Keep everything on screen*. The **×** on the HUD or the
Lanes tile hides it until the next game.

When your lane opponent finishes an item, the HUD's header shows their portrait and the item for 20 seconds
(Summoner's Rift only). It is what the scoreboard already shows everyone, said once; turn it off in
Settings → Overlay.

These sections are made for Summoner's Rift. In ARAM, holding Tab shows Gold Diff and Next Item
(and the augments list, if you turn it on); Arena gets only the Lanes tile. Teamfight Tactics games are
left alone.

### Lanes tile

At the loading screen, the **Lanes** tile shows each lane's two players side by side: rank, win rate
over their recent games, notes such as win or loss streaks, first time on a champion or a possible smurf, and
premade groups. In game it comes back while Tab is held, with each enemy's keystone and secondary rune
tree (public once the game loads), with a ! on the keystone when it isn't the one most players of that
champion take. Before the game starts, a line under the lanes shows your lane matchup.

In ARAM Mayhem, the augments OP.GG lists for your champion also show at the loading screen. They are a
static reference list: Lanewise never reads the augment choice screen, and OP.GG gives a performance
score and popularity rather than win rates. Turn it off in Settings → Overlay → *Loading screen*.

### After the game

A summary of your last game: LP gained or lost (and promotions), and how your KDA, CS per minute and
damage per minute compared to your recent average. It appears at the top of Match History and, if you
like, as a notification.

- **Game grade:** an overall letter and one each for combat (KDA), damage, farming, vision, survival and
  teamplay (kill participation), judged against what's typical for your role. Your recent average shows
  beside each number and, for KDA, the average at your rank. It grades how you played, not whether you
  won. Farming isn't graded for supports or in ARAM, nor vision in ARAM, and remakes, games under ten
  minutes and modes other than Summoner's Rift and ARAM aren't graded at all.
- **Game timeline:** the kills, deaths and assists that involved you (other players' kills in a lane of
  their own), objectives such as Dragon, Baron, towers and inhibitors, your bookmarks, and the item-gold
  lead over the game. Press ⌃⇧B during a game to bookmark a moment. Timelines are kept on this Mac for
  your last 50 games and can be turned off.

### Between games

- **Session:** today's wins, losses, LP change and streak at the top of the menu bar menu, with your last
  five results. Today starts at 5 AM. Each game is added when its summary is ready.
- **Break reminder:** after 2 to 5 losses in a row (3 by default) a notification between games suggests a
  short break, and the menu bar menu says so too. The notification comes once per losing streak and never
  during a game.
- **Discord status:** optionally shows your champion, mode and game time as Discord Rich Presence, through
  the Discord app on this Mac. It never shows your rank, your Riot ID or other players, and it's off unless
  you turn it on.

### Main window

| | |
|---|---|
| ![Match History](docs/screenshots/match-history.png) | **Match History.** The last-game summary with its grade, then your recent games with result, champion, queue, KDA, CS/min, spells, keystone and items. Filter by Ranked, Normal or ARAM, load older games, and select one to see both teams, its grade and its timeline. |
| ![Player Lookup](docs/screenshots/player-lookup.png) | **Player Lookup.** Search any Riot ID for their rank, recent games, most-played champions and full game details. Copy the champ select chat (*Name #TAG joined the lobby*) and click *Paste Lobby* to look up the whole lobby at once, and star a player to keep them in Favourites. Open it for anyone in your lobby from the Players screen. Without League running, pick a region and Lanewise asks OP.GG instead. |
| ![Champions](docs/screenshots/champions.png) | **Champions** (⌘0). OP.GG's tier list for each role: tier, win, pick and ban rate, and how far each champion moved since last patch. Order it by any of them or search every role at once, with the biggest movers of the patch above the list. Select a champion for its runes (with *Apply to Client*), spells, skill order, common build (with *Add to Shop*), its hardest matchups, the champions it beats most and its best partners in each role, for ranked or (builds only) for ARAM. It needs no game, and no League client except for *Apply to Client* and *Add to Shop*. |
| ![TFT Comps](docs/screenshots/tft.png) | **TFT Comps.** OP.GG's meta comps for Teamfight Tactics: each comp's units, the items they carry, its traits and its results, and the item recipe sheet. Open one for where its units usually stand and the boards played most at levels 4 to 7, from MetaTFT, when MetaTFT has the same comp (most, not all). Search the comps by name, unit or trait. Two more lists sit next to them: **Units**, with the item builds each unit ends games with most, and **Items**, with what each item does, what it is built from and which units hold it most. A reference for before and between games: Lanewise never reads a TFT game and gives no advice during one (see below). |
| ![Champion Pool](docs/screenshots/champion-pool.png) | **Champion Pool** (⌘8). Your champions by role from your recent games and mastery, which of them are strong this patch, and which drag your results down. It loads up to 60 of your recent games only when you open it. |
| ![Progress](docs/screenshots/progress.png) | **Progress** (⌘9). How you're trending: your LP over time, a win-rate calendar, a skill radar, your duo partners and an improvement challenge, described below. |
| ![Draft](docs/screenshots/draft.png) | **Draft** (champ select). The loadout described above, plus scouting for both teams. Ranked champ select hides your teammates' names, so they're looked up at the loading screen. |
| ![Players](docs/screenshots/players.png) | **Players** (loading screen). Both teams as tables: rank, recent win rate and KDA, stats on their current champion, mastery, recent form and notes. Select a player for their Solo and Flex rank, last 10 games and champion pool. |
| ![Game Plan](docs/screenshots/game-plan.png) | **Game Plan.** The HUD's content at a larger size, for a second screen, with your lane matchup (and what your opponent usually builds) and situational items. |
| ![Scoreboard](docs/screenshots/scoreboard.png) | **Scoreboard.** Kills, item gold and every player's items, with each lane's gold difference. |
| ![Settings](docs/screenshots/settings.png) | **Settings.** Open at login, which rank builds come from, what to import when you lock in, auto-accept, notifications, the HUD's sections and look. |

What's on **Progress**:

- **LP over time:** your position on the ladder game by game, for Solo/Duo and Flex, worked back from your
  rank now with the LP change Lanewise recorded after each ranked game. It only knows the games played while
  Lanewise was running: where your match history shows a ranked game it has no LP change for, the line is
  dashed and a note says how many are missing, since everything older than a missing game is off by whatever
  that game won or lost.

- **Win-rate calendar and skill radar:** the last weeks day by day, and how you fight, farm and keep vision
  over your last 20 games.
- **Duo partners:** your win rate and stats with each friend you queue with, and with anyone you've played
  with more than once. It reads the details of your recent games while the screen is open.
- **Challenges:** one goal at a time over your next 5 games, such as fewer deaths or more CS per minute,
  done when you hit it in 3 (a win goal needs 2). Your last game's progress also shows under its summary
  in Match History.

**Teamfight Tactics.** Riot's rules for TFT tools don't allow suggestions based on the game you are in, or
real-time data that improves your play, and Riot's local APIs don't expose the TFT board in any case. So TFT
Comps is static: public data that exists before a game starts, the same for everyone. That goes for the Units
and Items lists too: they are counts over everyone's games, and the search field only filters the lists by
name. TFT games themselves are left alone, with no overlay and no requests.

Screenshots use Lanewise's sample players with live build data from OP.GG.

## Using Lanewise

Lanewise opens at login and lives in the menu bar (binoculars icon), so the overlay is ready when you
play; closing its window doesn't stop it. Use **Preview** in the toolbar (Draft, Loading Screen, In-Game
and ARAM Mayhem) to try every screen and the overlay without a game.

**Overlay tips**
- The tiles, and what holding Tab adds, sit above the game in **Full Screen**, **Borderless** and **Windowed**
  mode. If Full Screen runs the game at a different resolution, a tile whose saved spot would be off the screen
  is moved back onto it, and the Tab section goes beside the HUD when there is no room under it.
- If the HUD doesn't appear in game, turn off *Settings → Overlay → Hide when League isn't in front*.

**Shortcuts**

The ⌃⇧ keys below are the ones Lanewise starts with. Change any of them in Settings → Overlay → *Shortcuts*:
click one, press the new keys (with ⌃, ⌥ or ⌘), and Esc cancels.

| Keys | Action |
|---|---|
| Hold Tab | Show Gold Diff, Next Item and the Lanes tile |
| ⌃⇧O | Overlay on or off |
| ⌃⇧M | Arrange (drag) the overlay tiles |
| ⌘1 – ⌘9 | Overview, Match History, Player Lookup, Draft, Players, Game Plan, Scoreboard, Champion Pool, Progress |
| ⌘0 | Champions |
| ⌘, | Settings |
| ⌃⇧B | Bookmark a moment on the game's timeline (only works during a game) |
| ⌃⇧D | Mark a Dragon kill you saw, once the Dragon row says *Up*; again to take it back (only works during a game) |
| ⌃⇧N | The same for Baron |
| ⌃⇧C | Copy the enemy spell timers again (only works during a game) |

⌃⇧B, ⌃⇧C, ⌃⇧D and ⌃⇧N (or the keys you gave them) are system-wide, so Lanewise only registers them while a
game is on and releases them afterwards. You can turn them off in Settings → Overlay (*Objectives* and *Copying spell timers*).

**The clipboard.** Lanewise puts two things on the clipboard. Spell timers: when you mark an enemy spell
(Settings → Overlay → *Copy timers as you mark them*, on by default), on ⌃⇧C and on Game Plan's
*Copy Timers* button. While that line is still on the clipboard it follows the timers (a spell that
comes back drops off) and it is taken off when the game ends. Marking a spell replaces what was on the
clipboard; anything you copy afterwards is left alone. The line is for Discord or another app: League's
in-game chat ignores text copied outside the game, and Lanewise types nothing into the game for you, so in a
game you type the times yourself (they show under each enemy's name). And the diagnostics report, when you ask for it (below). Lanewise reads the clipboard at one moment
only: when you click *Paste Lobby* in Player Lookup, to find the Riot IDs in what you copied.

**If something isn't working.** *Help → Copy Diagnostics* (also in the menu bar menu and in Settings → General)
puts a plain-text picture of what Lanewise sees on the clipboard: versions, settings, screens, the overlay's
windows and the state of the last game's overlay. It has no Riot ID, no player names and nothing about how
your games went, and it goes nowhere unless you paste it somewhere.

## How it works

| Source | Used for |
|---|---|
| League client local API (127.0.0.1) | Your account, rank, region, owned champions, friends (only to recognize duo partners in your own games), champ select, the game's players, match history, mastery and player lookups. Found through the client's lockfile, or its process arguments if League is installed outside /Applications. No API key. |
| Live Client Data API (127.0.0.1:2999) | Riot's official in-game API: the clock, scores, items, summoner spells, runes, your own level and skill points, and the event feed (kills, Dragon, Baron, towers, inhibitors). |
| [OP.GG](https://op.gg) public API | Common runes, builds, spells, skill orders, counters, synergies, lane matchups, lane meta (the tier list), ARAM Mayhem augments, top players' recent builds, and Teamfight Tactics comps, item recipes and item statistics (asked for when you open TFT Comps, and for a unit or an item when you open its page, which sends that unit's or item's id and nothing about you). Champion names (yours, the ones in your game and any you open on the Champions screen), roles, the game mode and your rank tier are sent, and for top players' builds the region you pick in Settings and then the Riot IDs of the public champion leaderboard's top players (nobody from your games). The Riot ID and region you search are sent only when you look a player up without League running, and those answers are kept in memory only. Everything else is cached for 6 hours, and an older answer (up to a week) is used when OP.GG can't be reached or sends something Lanewise can't read. A request that fails on the way is tried once more, and when OP.GG says it is getting too many, Lanewise stops asking for as long as it says (one minute if it doesn't, ten at most). |
| [MetaTFT](https://www.metatft.com) | Where a Teamfight Tactics comp's units usually stand and its boards at levels 4 to 7. These are the files MetaTFT's public comps page loads, not a documented API, so they may change or stop; the comps still show without them. While TFT Comps is open it is asked every ten minutes which patch is live, and a new patch makes Lanewise load the comps, items and boards again. Its list of comps is asked for when you open a comp, and then that comp's own file, which sends the comp's number and nothing about you. Both are cached for 6 hours, and an older answer from the same patch is used when MetaTFT doesn't answer. |
| [Data Dragon](https://developer.riotgames.com/docs/lol#data-dragon) | Champion, item, rune and summoner spell data and icons, and the names and icons of Teamfight Tactics units, items and traits. The data files of the current patch are kept on this Mac (in its caches folder), so Lanewise still has them when it opens at login before the network is up; a launch only asks for the patch number, and between games Lanewise asks again every 12 hours. |
| [CommunityDragon](https://communitydragon.org) | Icons for rune stat shards, which Data Dragon doesn't include. |
| Discord app (local socket on this Mac) | Rich Presence, only if you turn on Discord status: your champion, mode and game time, sent to the Discord app running on this Mac and nowhere else. |
| [GitHub](https://github.com/Aye-Shun/lanewise/releases) | Updates. Lanewise asks GitHub for this repository's latest release, once a day at most and never during a game or champ select (Settings → General → *Check for updates automatically*), and downloads `Lanewise.zip` from that release only when you click Update. A notification says when a newer version is out, once per version. Nothing about you or your games is sent. |

**What Lanewise changes in the client**, each only when its setting is on: its own "Lanewise: *champion*"
rune page and item set (and one of your rune pages, only if you turned on *Replace one of my rune pages
when none is free* and League has no free slot), and your summoner spells, when you lock in (or the rune page when you click
*Apply to Client*, the item set when you click *Add to Shop*, or a top player's runes and items when you click
*Use these runes and items*); and accepting
a match when auto-accept is on. It never sends your client
credentials anywhere, and there are no accounts or analytics. When you click Update, Lanewise replaces its own
app with the newer one: the download must come from this repository's releases over HTTPS, be Lanewise, be a
later version and pass macOS's signature check, or the copy you have stays exactly as it was. Game timelines (your last 50 games) are
stored on this Mac, in `~/Library/Application Support/Lanewise/Timelines`, and your recent results (the
newest 300 games, for the session and Progress) in `~/Library/Application Support/Lanewise/session.json`.

**Lightweight:** with League in /Applications, finding the client is just a file check; polling
slows to every 3–4 seconds outside ready checks, champ select and games; the Tab-key check and the
in-game hotkeys run only during games; objective timers and game events ride on the existing in-game
poll; the session, break reminder and Discord status update when a game ends or the game phase changes,
with no polling of their own; overlay windows are released after each game; and build data and Riot's static data
are cached on disk.

## Build from source

Requirements: macOS 14 or later and Xcode 15.3 or later (Swift 5.10+). Every push is built with Xcode 16 on
GitHub Actions.

```bash
git clone https://github.com/Aye-Shun/lanewise.git
cd lanewise
./scripts/build-app.sh                 # this Mac's architecture
UNIVERSAL=1 ./scripts/build-app.sh     # Apple silicon and Intel
open build/Lanewise.app
```

`build-app.sh` makes an optimized, ad-hoc signed `build/Lanewise.app`. Move it to `/Applications` so
"open at login" keeps pointing at it.

## Development

```bash
swift test                                               # the unit tests
swift run Lanewise --demo                                # launch straight into preview data
swift run Lanewise --snapshot /tmp/draft.png --scene draft --appearance light
```

The tests in `Tests/LanewiseTests` cover reading, retrying and caching OP.GG's answers, the parsers, Data Dragon
across patches, and pure logic such as version numbers and game modes. They run on small saved payloads with a
stand-in for the network, and never use League or the installed app's caches. If OP.GG changes a payload, save the new one in
`Fixtures` (with invented names in place of real players) and start from there.

Snapshot scenes: `overview`, `history`, `history-detail`, `history-timeline`, `lookup`, `lookup-opgg`,
`lookup-lobby`, `lookup-states`, `pool`, `progress`, `champions`, `champions-search`, `champions-aram`, `tft`,
`tft-search`, `tft-units`, `tft-items`, `draft`, `draft-noslot`, `pickboard`, `situational`,
`probuilds`, `players`, `players-inspector`, `plan`, `plan-loading`, `scoreboard`, `settings`,
`settings-general`, `overlays`, `overlays-aram`, `overlays-item`, `loading`, `loading-aram`, `menubar`, `tilt`. These render
offscreen, without opening any windows. `--sort meta|matchup|teamFit|mine` picks the pick board's order in `pickboard`.

Diagnostic scenes print checks instead of rendering: `window-sizing`, `tab-stress` (overlay sizing),
`timer-test` (spell timers), `objective-test` (objective timers), `decode-test` (the Live Client,
analysis, matchup, augment and lane meta payloads decode, the tier list's order, search and movers, the LP
graph and its gaps, the pasted lobby, the TFT comps, recipes, names, unit builds, item holders and search, the skill to level next, the spell timers' chat line and how the clipboard follows it, the shortcuts and their conflicts, the enemy item notes, the preview's event log, and the static data read back from disk), `opgg-test` (OP.GG answers, and an answer kept on disk is used when it can't be reached),
`mode-test` (which queue is which game mode), `session-test` (the session store: recording, saving and the sample day),
`grade-test` (the sample games' grades), `discord-test` (the Rich Presence payloads for each preview phase,
without connecting) and `update-test` (the updater: version numbers, what it offers and what it refuses, when a
check is due, and reopening or putting the old version back; its last line asks GitHub for the latest release
and only reports). `update-install-test` runs the updater's install step, and `scripts/ci-checks.sh` gives it
throwaway app bundles to replace.

`scripts/ci-checks.sh` runs every diagnostic scene (a line that starts with `FAIL` fails it) and renders every
snapshot scene in both appearances into `build/checks`. GitHub Actions runs it after `swift test` on every push and pull request
and keeps the screenshots as an artifact, next to a universal `Lanewise.zip` built from `main`.

**Releasing.** Raise the version in `scripts/build-app.sh` and add its notes to `ReleaseNotesView`. When that
reaches `main` and the checks pass, the `release` job publishes `v<version>` with the universal `Lanewise.zip`
and those notes (`scripts/release.sh`; a version that already has a release is left alone). That release is
what every installed copy's Update button picks up.

`lookup-test` checks Player Lookup against OP.GG and contacts OP.GG only with `--live`. Then it looks up the
Riot ID and region given by `--riot-id` and `--region` (a public pro, `Hide on bush#KR1` in KR, by default) and
a made-up ID, so those are sent to OP.GG; nothing is cached or remembered, and the screen it ends on is
written to the `--snapshot` file. Without `--live` it only checks the wording of its messages.

```
Sources/Lanewise/
  App/          entry point, menu bar, settings model, snapshot renderer
  LCU/          League client discovery, REST client, models, rune page, item set and spell writers
  LiveClient/   in-game Live Client Data API
  Data/         Data Dragon static data, image cache
  Meta/         OP.GG client, popular data, game modes, team composition, build tiers,
                pick board, tier list, situational items, pro builds, objective timers, game grade,
                build progress, skill order, spell timers, enemy item notes, farm benchmark, TFT comps,
                units and items
  MenuBar/      today's session, break reminder, Discord status
  Model/        player profiles, stats, tags, premades, match history, champion pool,
                duo partners, challenges, LP history, pasted lobbies
  Services/     GameMonitor (polling and state), profile loader, account data, match history,
                player lookup, post-game summary, session history, game timelines, notifications,
                login item, the updater and the diagnostics report
  Overlay/      overlay windows, hotkeys and their bindings, HUD and Lanes tiles
  Views/        main window screens and design system
  Demo/         preview data
Tests/LanewiseTests/
                unit tests and the payloads they read
```

## License

[MIT](LICENSE)

## Disclaimer

Lanewise isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or
anyone officially involved in producing or managing Riot Games properties. Riot Games, and all
associated properties are trademarks or registered trademarks of Riot Games, Inc.

Lanewise is not affiliated with OP.GG, MetaTFT or CommunityDragon. The League client's local API isn't
officially supported by Riot for third-party apps, so use Lanewise at your own risk and check Riot's
current policies.
