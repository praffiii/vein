# vein

![vein's player, playlists and queue, each a small glass panel](docs/hero.png)

A Spotify player for the macOS menu bar, written in [Blood](https://github.com/anomalyco/blood).

- **Plays by itself.** The Spotify app can stay closed.
- **Your music.** Open your playlists, Liked Songs and the songs you played most this month.
- **All of Spotify.** Search for songs, artists and albums.
- **Keep what you like.** The heart puts the song in your Liked Songs, the plus in one of your playlists.
- **A queue.** See what comes next, add songs and skip ahead.
- **Out of the way.** A small logo in the menu bar, which turns into the song's cover while it plays. Rest the pointer on it to see the current song, click it for the player, right-click it to quit.
- **The color of the song.** The glass takes its color from the cover, and fades to the next one when the song changes.
- **The keyboard's play, next and previous keys** work too, once vein has played something.

## vein and the Spotify app

![Bar charts of memory, processor use, storage and start time for vein and the Spotify app. The text below has the same numbers.](docs/comparison.png)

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

### Storage

Both apps save the songs you play, so that they don't have to download them again.

| | vein | Spotify app |
|---|--:|--:|
| App | 28 MB | 460 MB |
| Saved songs, covers and other data | 217 MB | 2,250 MB |
| Total | 245 MB | 2,710 MB |

This is one Mac in December 2026, with vein in use for a day and the Spotify app for longer, so vein's number will still grow. vein tells its player to keep 500 MB of songs at most, roughly 100 of them. That makes about 550 MB in all once it is full. The songs are in `~/Library/Caches/vein-soloist`. To free the space, quit vein and delete that folder.

### What vein doesn't do

The Spotify app also does much more. vein has no podcasts, lyrics, downloads for offline listening or recommendations, and it can only add songs to playlists, not remove or move them.

## How it works

The Spotify app is a window and a player in one. vein replaces the window and leaves the playing to [Spotify Soloist](https://developer.spotify.com/personal/documentation/soloist), Spotify's own player without a window.

```mermaid
flowchart TD
    you([You]) --> vein[vein<br>logo and panel]
    vein -- play, pause, queue --> soloist[Soloist<br>hidden player]
    vein -- playlists, search, heart, plus --> api[Spotify's Web API]
    soloist <-- songs --> spotify[Spotify's servers]
    soloist --> sound([Your speakers])
```

1. You click a song in vein.
2. vein tells Soloist what to play, over a connection that stays on your Mac. For some songs it asks Spotify's Web API to start them on Soloist instead.
3. Soloist gets the song from Spotify and plays it. It is logged in with your Premium account, and Spotify sees it as a device called "vein".

vein starts Soloist when it opens and stops it when it quits. It downloads Soloist from Spotify the first time, and again when a build expires, which happens every 90 days. So vein needs the internet and your Premium account. It needs a Spotify app only once, on this Mac or a phone, to connect your account.

## Install

Needs an Apple Silicon Mac with macOS 26 or newer, and Spotify Premium.

1. [Download vein](https://github.com/praffiii/vein/releases/latest/download/vein.zip), unzip it and move it to Applications.
2. Open it. macOS stops it the first time, because vein isn't signed with a paid Apple developer account. Go to **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**.

Or build it yourself, with Xcode Command Line Tools and Blood 0.0.21:

```sh
tools/bundle.sh
open build/vein.app
```

Then set it up, once:

1. Click vein, choose **Open the page**, generate a Soloist API key there and copy it. Then choose **Paste key**.
2. In the Spotify app, on this Mac or on a phone in the same network, open the list of devices and pick **vein**. macOS may ask whether vein may find devices on your network, which this step needs.

The key and this login stay in `~/Library/Application Support/vein/soloist`.

## Playlists and search

vein shows your own playlists, private ones too, once it may read them. Spotify wants everyone to use their own app for this, so once:

1. In vein, open the playlists and choose **Show all my playlists**, then **Open the page**. Create an app there with **Web API** and the redirect URI `vein-login://callback`.
2. Copy its Client ID and choose **Log in with it**. Your browser shows Spotify's page and closes it when you agree.

If you logged in before version 0.3.0, vein asks you to log in once more when you first use the heart, the plus or your most played songs. They need new permissions.

Then:

- The search field looks through your playlists and all of Spotify. **Songs**, **Artists** and **Albums** switch between what it found. Inside a playlist, it looks through that playlist's songs.
- Click a playlist to open it, or its play button to play it. Click a song to play it and what follows. Escape goes back.
- Point at a song and click the button at its end to add it to the queue.
- **+** pins the playlist whose link you copied in Spotify to the top. This works without the login, but not for private playlists.

Spotify doesn't tell what is in the playlists it makes itself, such as On Repeat. vein can only play those. **Most played this month** comes close to On Repeat: Spotify does tell which songs you played most in the last four weeks.

The login is saved in `login.json` and the pins in `playlists.json`, both in `~/Library/Application Support/vein`. To sign out, quit vein and delete `login.json` and the `soloist` folder there. Never share them.

## Queue

The queue shows the songs you added first, then what follows in the playlist. Click one to skip ahead to it. That also drops the added songs before it. Spotify's player can't remove songs from the queue or move them.

## Code

| File | Holds |
|---|---|
| `main.blood` | the window and the main loop |
| `panel.blood` | how the panel looks |
| `tint.blood` | the color the panel takes from the song's cover |
| `state.blood` | what every event and click does |
| `browse.blood` | logging in, and going through playlists, albums, artists and search results |
| `library.blood` | the calls to Spotify's Web API and what they answer |
| `playlists.blood` | playlists, their links and the saved pins |
| `player.blood` | the messages to and from Soloist |
| `mac.blood`, `mac/vein.m` | the menu bar item, the connection to Soloist, the login page and downloads |
| `mac/player.sh` | downloads, updates and runs Soloist |
| `mac/logo.svg`, `mac/icon.svg` | the logo in the menu bar and the app icon |

Run `blood check`, `blood lint` and `blood test` after a change.
