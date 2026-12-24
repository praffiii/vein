# vein

![vein's player, playlists and queue, each a small glass panel](docs/hero.png)

A Spotify player for the macOS menu bar, written in [Blood](https://github.com/anomalyco/blood).

- **Plays by itself.** The Spotify app can stay closed.
- **Your music.** Open your playlists and Liked Songs, or search all of Spotify.
- **A queue.** See what comes next, add songs and skip ahead.
- **Out of the way.** A small logo in the menu bar. Rest the pointer on it to see the current song, click it for the player, right-click it to quit.
- **The keyboard's play, next and previous keys** work too, once vein has played something.

## vein and the Spotify app

![Bar charts of memory, processor use, size and start time for vein and the Spotify app. The table below has the same numbers.](docs/comparison.png)

| | vein | Spotify app |
|---|--:|--:|
| Memory while playing, window closed | 118 MB | 860 MB |
| Memory while playing, window open | 166 MB | 975 MB |
| Processor while playing, window closed | 1.8% of a core | 2.7% of a core |
| Processor while playing, window open | 2.4% of a core | 43.2% of a core |
| Size on disk | 28 MB | 460 MB |
| Start | 0.19 s | 0.67 s |

The numbers show vein's worst run against the Spotify app's best, on one Mac: Apple M4, 16 GB, macOS 27.0.1, vein 0.2.0, Spotify 1.3.14, December 2026.

- **Memory** is what Activity Monitor counts, added up over all processes of the app, after it settled. Right after opening its panel, vein took up to 206 MB for a moment.
- **Size** counts vein (2.6 MB) and the player it downloads from Spotify (25.6 MB).
- **Start** is the time until vein's logo can be clicked, or until Spotify's window shows. Each app was started five times, and had been opened shortly before.

The Spotify app also does much more. vein has no podcasts, lyrics, downloads for offline listening or recommendations, and it can't edit playlists.

## How it plays

The sound comes from [Spotify Soloist](https://developer.spotify.com/personal/documentation/soloist), Spotify's own player without a window. vein downloads it from Spotify the first time and again when a build expires, which happens every 90 days.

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
