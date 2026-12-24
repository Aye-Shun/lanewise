# Data and privacy

Where Lanewise gets its data, what it sends, and what it changes in the League client.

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
