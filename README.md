<img src="mac/icon.svg" width="96" alt="">

# vein

A Spotify player for the macOS menu bar, written in [Blood](https://github.com/anomalyco/blood).

vein is a small logo in the menu bar. Rest the pointer on it to see the current song. Click it for a small Liquid Glass player. Its two buttons at the bottom right open the queue, and your playlists with a search. Right-click it to quit vein. The keyboard's play, next and previous keys work too, once vein has played something.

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

The key and this login stay in `~/Library/Application Support/vein/soloist`.

## Playlists and search

vein shows your own playlists, private ones too, once it may read them. Spotify wants everyone to use their own app for this, so once:

1. In vein, open the playlists and choose **Show all my playlists**, then **Open the page**. Create an app there with **Web API** and the redirect URI `vein-login://callback`.
2. Copy its Client ID and choose **Log in with it**. Your browser shows Spotify's page and closes it when you agree.

Then:

- The search field looks through your playlists and all of Spotify. Inside a playlist, it looks through that playlist's songs.
- Click a playlist to open it, or its play button to play it. Click a song to play it and what follows. Escape goes back.
- Point at a song and click the button at its end to add it to the queue.
- **+** pins the playlist whose link you copied in Spotify to the top. This works without the login, but not for private playlists.

Spotify doesn't tell what is in the playlists it makes itself, such as On Repeat. vein can only play those.

The login is saved in `login.json` and the pins in `playlists.json`, both in `~/Library/Application Support/vein`. To sign out, quit vein and delete `login.json` and the `soloist` folder there. Never share them.

## Queue

The queue shows the songs you added first, then what follows in the playlist. Click one to skip ahead to it. That also drops the added songs before it. Spotify's player can't remove songs from the queue or move them.

## Code

| File | Holds |
|---|---|
| `main.blood` | the window and the main loop |
| `panel.blood` | how the panel looks |
| `state.blood` | what every event and click does |
| `browse.blood` | logging in, and going through playlists, songs and search results |
| `library.blood` | the calls to Spotify's Web API and what they answer |
| `playlists.blood` | playlist links and the saved pins |
| `player.blood` | the messages to and from Soloist |
| `mac.blood`, `mac/vein.m` | the menu bar item, the connection to Soloist, the login page and downloads |
| `mac/player.sh` | downloads, updates and runs Soloist |
| `mac/logo.svg`, `mac/icon.svg` | the logo in the menu bar and the app icon |

Run `blood check`, `blood lint` and `blood test` after a change.
