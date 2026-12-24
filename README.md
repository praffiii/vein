# vein

A Spotify player for the macOS menu bar, written in [Blood](https://github.com/anomalyco/blood).

The menu bar shows the current song. Click it for a Liquid Glass panel with the cover, position, controls, volume and your playlists. Right-click it to open Spotify or quit vein.

vein is a remote for the Spotify app on the same Mac. It needs no Spotify login and keeps no token.

## Build and run

Needs macOS 26 or newer, Xcode Command Line Tools, the Spotify app and Blood 0.0.21.

```sh
tools/bundle.sh
open build/vein.app
```

macOS asks once whether vein may control Spotify. The app is signed only for this Mac, so macOS may ask again after a rebuild.

## Playlists

In Spotify, choose Share > Copy link to playlist. Then click **Add playlist** in vein. Private playlists can't be added, because vein looks up the name and cover without your account.

Pins are saved in `~/Library/Application Support/vein/playlists.json`.

## Code

| File | Holds |
|---|---|
| `main.blood` | the window and the main loop |
| `panel.blood` | how the panel looks |
| `state.blood` | what every event and click does |
| `playlists.blood` | playlist links and the saved pins |
| `mac.blood`, `mac/vein.m` | the menu bar item, Apple Events to Spotify, and downloads |

Run `blood check`, `blood lint` and `blood test` after a change.
