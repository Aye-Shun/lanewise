# Development

To build the app, see [Build from source](../README.md#build-from-source).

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
