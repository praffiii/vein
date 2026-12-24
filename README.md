# vein

A Spotify player for the macOS menu bar, written in [Blood](https://github.com/anomalyco/blood).

The menu bar shows the current song. Click it for a Liquid Glass panel with the cover, position, controls, volume and your playlists. Right-click it to quit vein. The keyboard's play, next and previous keys work too, once vein has played something.

vein plays the music itself, so the Spotify app can stay closed. The sound comes from [Spotify Soloist](https://developer.spotify.com/personal/documentation/soloist), Spotify's own player without a window. vein downloads it from Spotify the first time and again when a build expires, which happens every 90 days.

## Build and run

Needs an Apple Silicon Mac with macOS 26 or newer, Xcode Command Line Tools, Spotify Premium and Blood 0.0.21.

```sh
tools/bundle.sh
open build/vein.app
```

Then, once:

1. Click vein, choose **Open the page**, generate a Soloist API key there and copy it. Then choose **Paste key**.
2. In the Spotify app, on this Mac or on a phone in the same network, open the list of devices and pick **vein**. macOS may ask whether vein may find devices on your network, which this step needs.

The key and the login stay in `~/Library/Application Support/vein/soloist`. Delete that folder to sign out. Never share it.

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
| `player.blood` | the messages to and from Soloist |
| `mac.blood`, `mac/vein.m` | the menu bar item, the connection to Soloist, and downloads |
| `mac/player.sh` | downloads, updates and runs Soloist |

Run `blood check`, `blood lint` and `blood test` after a change.
