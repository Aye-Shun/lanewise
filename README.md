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

**More:** [Guide](docs/guide.md) · [Data and privacy](docs/data-and-privacy.md) · [Development](docs/development.md)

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

## What it looks like

| | |
|---|---|
| ![Draft](docs/screenshots/draft.png) | **Draft.** The loadout it set for you, scouting for both teams, and the champions you could still pick. |
| ![Match History](docs/screenshots/match-history.png) | **Match History.** Your last game with a grade, then every recent game with its timeline. |
| ![Champions](docs/screenshots/champions.png) | **Champions.** A tier list for each role, and the runes, build and matchups of any champion. |
| ![TFT Comps](docs/screenshots/tft.png) | **TFT Comps.** What's doing well this patch, where the units stand, and the boards on the way there. |

Screenshots use Lanewise's sample players with live build data. **Preview** in the app's toolbar shows
every screen without a game running.

The [guide](docs/guide.md) goes through every screen, the overlay, the shortcuts and the settings.

## How it works

| Source | Used for |
|---|---|
| League client local API | Your account, champ select, match history and player lookups |
| Live Client Data API | The clock, scores, items and events of the game you're in |
| [OP.GG](https://op.gg) | Runes, builds, matchups, tier lists and TFT comps |
| [MetaTFT](https://www.metatft.com) | Where a TFT comp's units stand, and its boards at levels 4 to 7 |
| [Data Dragon](https://developer.riotgames.com/docs/lol#data-dragon), [CommunityDragon](https://communitydragon.org) | Champion, item and rune data and icons |

The first two run on your own Mac. There are no accounts and no analytics.
[Data and privacy](docs/data-and-privacy.md) lists exactly what is sent to each site, what is kept on disk
and what Lanewise changes in the League client.

### Putting a comp on the board

MetaTFT's data doesn't say where a comp's units go. For each unit it gives the hexes players put it on and how
often. Giving every unit its favorite hex doesn't work, because two units often share one.

My first version placed units one at a time and moved on when a hex was taken. It swapped two front-line
units compared with MetaTFT's own page, since an early choice can take the hex a later unit needed more. Now
`arrange` in [`MetaTFT.swift`](Sources/Lanewise/Meta/MetaTFT.swift) looks for the best board as a whole: as
many units placed as possible, then the highest total of each unit's share for its hex. On the five boards I
compared with the site, every unit matched.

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

`swift test` runs the unit tests, and `swift run Lanewise --demo` opens the app with preview data. The
[development notes](docs/development.md) cover the checks, the source layout and how a release goes out.

## License

[MIT](LICENSE)

## Disclaimer

Lanewise isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or
anyone officially involved in producing or managing Riot Games properties. Riot Games, and all
associated properties are trademarks or registered trademarks of Riot Games, Inc.

Lanewise is not affiliated with OP.GG, MetaTFT or CommunityDragon. The League client's local API isn't
officially supported by Riot for third-party apps, so use Lanewise at your own risk and check Riot's
current policies.
