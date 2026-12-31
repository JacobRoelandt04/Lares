# player -- the music player

## What it is
A record player for the music mpd plays: the bar shows a small disc, the popup shows the current album's record turning on a platter at the
speed of the music, a scrub bar whose ball is the playhead, the transport and, beside it, the queue, the library and the track's own data.
It is a front end for mpd, the daemon that keeps the queue and plays the sound; the popup can come and go and the music goes on.
Another program that plays (Spotify, VLC, Strawberry: any that is on the bus as an MPRIS player) comes onto the same record: "Other players", below.

## Where it lives
- Bar: the right island of the top bar, module id `player` (first). The icon is an album disc: its own colour (magenta) while playing,
  the muted ink otherwise. When a new track starts during playback, and when the pointer comes onto it, the disc winds up and spins out once with a few faint
  motion lines. Click opens and
  closes the popup; a right click plays or pauses, with no popup (the bar's quick action, as the theme's mode and the bell's do not
  disturb are theirs).
- Popup: two views and a sidebar. `mini` (480 px wide, the record small beside the title, the scrub bar under it) and `player` (560 px, the
  record at full size) with the sidebar out (400 px more) showing the queue, the library or the data. The view and the sidebar's panel are
  remembered between opens. The popup asks for the keyboard only while the pointer, having moved onto it, is over it.
- No global shortcut and no IPC verb. The now-playing card the OSD shows and the lock screen's media strip read the same player.

## What you can do
- Transport row: shuffle, previous, play or pause, next, repeat (off, all, one); the burger at the right opens the sidebar (from `mini` it
  opens the full player with the sidebar); the toggle at the left switches `mini` and `player`.
- Scrub: drag the ball on the groove to seek; the record winds with the hand. Sparks follow the music's loudness.
  Opening the popup on a playing track throws no sparks: the open's own corrections of the position (the clock's catch-up, the status read's
  re-seat) are a grace in the scrub bar (`openGraceMs`, `openGraceQuietMs`, `openGraceMaxMs`), not seeks. Check: `tools/dev/viewfinder_open_probe.sh`.
- Space plays or pauses while the pointer is over the popup; Left/Right seek ±5 s, Shift+Left/Right skip previous/next, and Backspace
  steps back from an open detail page. Typing anywhere in the popup searches the library (the first letter brings the library out, with a
  live hit count and inline clear button); Up/Down pick a hit, Backspace edits, and Enter opens the highlighted hit.
- Queue panel: the songs in order, the playing one marked; opens scrolled onto the playing track and clicking the pinned "Queue" header
  glides back to it; click plays a song; drag a row to move it; the cross at a row's end removes it;
  right click: Play now, Play next, Remove from queue, Song details, Show album, Go to artist; "Clear" empties the queue.
- Library panel: one list with five groupings, Albums, Artists, Genres, Recent and Lists (playlists), each sortable (artist, title, year,
  length, songs and so on, in either direction). A click on a header (an album, an artist, a genre, a list) opens it in place to its songs,
  clicking an album's or playlist's cover plays it directly, and clicking a song plays it. Genres carry Material Design icons and musical
  family hues (`GenreIcons.js`, with keyword fallback). Right click a row for Play, Play next, Add to queue, Open album / artist and Song
  details; "Open" brings the album's or artist's page (cover, title, "<year> · <genre>", songs and length, the files' format, Play / Play
  next / Add to queue, the songs by disc and track, and loose tracks on artist pages) out of the row like a note; a two-finger sideways
  swipe or Backspace goes back, and a click on the cover shows it large. "Lists" are `~/Music/Tracks` shown as "Favorites" and one list per
  directory of `~/Music/Playlists`. Artists has a switch for counting the loose songs in; Recent has "Clear" and a cross per row.
- Data panel: what the file says about the playing track (or the head of the queue): identity (artist and album are clickable links to
  their library pages), figures, the lyrics (followed line by line when the file carries timed lyrics, and a click on a line seeks to it;
  shown as a block when untimed; one sentence when there are none) and the other tags (BPM, key, release type...).
- Song details sheet: everything known about one song, from the daemon, from the file (the average bitrate, size, path) and from its tags.
- The record is put on the platter per album: a new album slides in out of its sleeve, the same album does not animate between songs, the
  record flips at the middle of an album, and at the end it is flung back into its sleeve. A play pressed on a stopped player waits until
  the record is down.
- A chip in the title block reads the file's format (`24-BIT 96kHZ FLAC`, `320kBPS 44.1kHZ AAC`), inked by its quality tier.

## Other players
- **Whose record it is.** The one that plays has it: the record, the bar's disc, the media keys, the now-playing card and the lock's strip, all of
  them the same one (`ShellServices.player`). It keeps it while it plays, also when a second one starts. When it stops and another plays, that one
  has it a second later (the breath between two songs is no stop); one that begins after that has it at once. With everybody quiet it stays where it was.
- **The name on the card**, beside the format chip, is there when another program has the record or could have it; with mpd alone nothing is added.
  With more than one it is a button: a click opens the list, and the one picked there stays until another one begins to play.
- **The change** goes as from one album to the next: the old record into its own sleeve, the new one out of its. Two programs on the same album share
  the record. While the library is out over mpd's record nobody takes it.
- **What it can do** is what the program answers: a button it has no answer to is faint. There is no queue, no library and no data panel, so the
  sidebar goes in and the burger with it; both are back, as they were, with mpd.
- **Browsers** are left out of all of it, and never on the lock, unless `others.browsers` says otherwise. A media key still reaches one that plays
  when nothing is on the record (`docs/osd.md`, `media.keys`).
- **Covers** come as a file or as an address on the net. An address is fetched once, only http and https, at most 10 MB, only if it is a picture, and
  kept in `~/.cache/lares/web-covers` (the 200 last used). `others.webCovers` false fetches nothing: the record keeps its white label.

## What it shows and where the data comes from
| Part | Source |
|---|---|
| Queue, status, current song, the library, playlists, when each song was last played (an mpd sticker) | mpd, over the per-user socket `$XDG_RUNTIME_DIR/mpd/socket` (two connections: commands and `idle`); nothing is polled, `idle` pushes |
| Elapsed time | interpolated locally from the last status read, so the record does not jerk; the clock runs only while something shows the time |
| Covers | `cover.jpg`, `cover.png`, `cover.webp`, `folder.jpg` or `front.jpg` in the song's directory under `~/Music`; a directory of loose songs reads the cover out of the file |
| Lyrics, tags, bitrate | one `ffprobe` per track, only while the Data panel or the song sheet is open |
| Another program's song, position and what it can do | the session bus (`Quickshell.Services.Mpris`); its position is counted on from the last word it gave |
| Loudness for the sparks | a PipeWire recorder on the player's own stream, only while the popup is open and music plays |
| The sound's health | mpd's status and `tools/player/audio_diagnose.py` (read-only), only while the popup is open and a problem is shown |
When the sound stops without mpd saying so (a locked USB DAC is the case it names), a strip over the head of the card names the
broken layer in words ("mpd is not running", "No audio output", "Playback failed", "Nothing is playing"), with one button where a button
can help (restart mpd, restart the audio session or server, try again, reopen the output) and "Check again" / "Hide". Nothing is restarted
by looking. A click on the bar opens nothing when the shell has no player service.

## Settings
`~/.config/quickshell/config/player.jsonc` (read hot, the popup's keys at its next open; every key with its words in `.examples/player.jsonc`;
the AirPlay delay is `config/airplay.jsonc`, `docs/audio.md` "Airplay"):

| Key | Meaning | Default |
|---|---|---|
| `open.view` / `sidebar` / `panel` | how the popup first opens: `player` or `mini`, the sidebar out, `queue` / `library` / `data` | `player`, false, `queue` |
| `open.remember` | after the first open the popup comes back as you left it; false: every open is the three above | true |
| `library.grouping` | the library's grouping as the popup opens | `albums` |
| `library.sort` | each grouping's sort as the popup opens (albums `artist`, artists and genres `name`, playlists `order`) | as said |
| `library.ascending` | false: every sort from its far end (the playlists' own order is never turned) | true |
| `library.looseArtists` | the artists shelf lists artists with loose songs only too (put back at each open) | false |
| `autoplay` | something put in an empty queue starts by itself | true |
| `holdForRecord` | an album started on a silence waits for the record to come down | true |
| `prevRestartSec` | Previous this far into a song restarts it; 0: always the song before (the bar's and the media key's too) | 3 |
| `musicSparks` | the viewfinder's sparks follow the music (a recorder while open and playing) | true |
| `others.show` | other programs' players come onto the record; false: mpd alone | true |
| `others.browsers` | browsers too, the lock excepted | false |
| `others.ignore` | players left out, by a word of their name (`kdeconnect`: what plays on the phone) | `["kdeconnect"]` |
| `others.webCovers` | a cover that is an address on the net is fetched | true |
| `shuffle.artistGap` / `albumGap` | the least songs between two of one artist / album | 3 / 2 |
| `paths.*` | read at start: `music` (`~/Music`), its `albums` / `tracks` / `playlists` folders, the `favorites` list's name, the `covers` file names, mpd's `socket` (a local socket; "" `$XDG_RUNTIME_DIR/mpd/socket`) | as said |

`lares.jsonc` `workarounds.mpdResumeSeek` (true) puts the song back where it paused after mpd 0.24's skip on resume (`MpdService.losslessResume`).
`lares.jsonc` places the button and sizes the popup
(`scale.popups.player`). Looks and motion (the vinyl, the sleeve, the particles, the view sizes) are tuned in `mockups/audio_player.qml`
(`quickshell -p ~/.config/quickshell/mockups/audio_player.qml`; Save brings it to your shell); its Run tab drives a mock player with no daemon, and two other programs beside it.

## How it is built
| Path | Role |
|---|---|
| `modules/bar/player/PlayerBarButton.qml`, `PlayerBarOwner.qml` | the disc and its flourish; the bar-side owner (view, sidebar, panel remembered; the popup's open flag) |
| `components/AudioPlayerPopup.qml` | the popup: composition, the two views, the sidebar, the keys, when the record is put on and taken off |
| `components/VinylStage.qml`, `Turntable.qml`, `VinylSleeve.qml`, `VinylParticles.qml`, `ShadowBoxLobe.qml` + `shaders/` | the record, platter, sleeve and their motions; the record's angle is the playback position |
| `components/PlayerViewfinder.qml`, `PlayerLevelTap.qml`, `PlayerTrackInfo.qml`, `PlayerTransport.qml`, `PlayerFidelityChip.qml`, `PlayerNameChip.qml` | the scrub bar, the loudness reader, title and time slots, the buttons, the format chip, whose music it is |
| `components/PlayerQueue.qml`, `PlayerLibrary.qml`, `PlayerLibraryPage.qml`, `PlayerSongSheet.qml`, `PlayerData.qml`, `PlayerPageStack.qml`, `AudioTags.qml` | the sidebar's panels, the pages that open inside them and the file's tags |
| `components/PlayerHealthBanner.qml`, `PlayerTickHold.qml`, `ClockTimer.qml`, `StaggerClock.qml`, `PlayerFormat.js`, `GenreIcons.js` | the health strip, the hold on the elapsed clock, the stagger clock, number formats, genre icons and family hues |
| `modules/common/components/MpdService.qml`, `MpdClient.qml`, `MpdHealth.qml`, `MpdHealth.js`, `MpdShuffle.js`, `MpdFidelity.js` | the model and its commands, the two-socket transport, the health reader and its rules, the spread-out shuffle, the fidelity tiers |
| `modules/common/components/PlayerChoice.qml`, `PlayerRules.js` | who is on the record, and the rules it is decided by (what is a browser, a second name of one that is here; whose turn it is) |
| `modules/common/components/OtherPlayer.qml`, `WebCovers.qml`, `OtherPlayerMock.qml` | one MPRIS player with MpdService's face, the covers from the net, a player on no bus |
| `modules/common/components/PlayerMockRun.qml` | a player with no daemon, seeded from the real library's covers, for mockups and mock shells |
| `tools/player/audio_diagnose.py` | the read-only look at the kernel's process states and `pw-dump` |
Shared parts used: `ShadowBox`, `RaisedButton`, `GrooveTrack`, `SquishItem`, `CarvedListDressing`, `ScrollDressing`/`KineticScroll`,
`AnimatedListRow`, `ListSkeleton`, `MorphCard`/`MorphClock` (the page's open), `SwipeScrub` (back), `TabSelector`, `FloatingMenu`,
`HoverTip`, `AudioArt`, `AudioBitrate`. The service is built once per shell (`ShellServices`: mpd live or the mock) beside the one
`PlayerChoice`, whose `player` is handed to the owner, the OSD and the lock.

## Limits
- While mpd plays into an AirPlay speaker the sound lags mpd's facts by the sink's buffer (seconds). Three displays wait for it (`AirplayDelay.delayMs`):
  the track OSD card for a song change that came by itself (a media key's card is the key's own feedback and shows at once), the bar glyph's new-song
  flourish, and the lyrics' active line (`PlayerData`: position minus the delay). The popup's playhead, the vinyl and the scrub stay live: syncing them
  would fight every seek. `docs/audio.md` "Airplay".
- mpd is a user service and must run; the player never starts it. mpd's filter language has no OR, so a library search runs one search per
  tag and merges.
- mpd reports `elapsed` in decoder chunks and skips about 0.8 s of music on every resume; the player re-seats a resume onto the position
  it paused at.
- Cover art is never pulled through the mpd protocol (binary data does not survive Quickshell's line parser): it is derived from the file's
  directory.
- Another program's position is only told when it jumps: after the machine slept while it played the playhead can be off until the next song or seek.
  Its sound through an AirPlay speaker is not known to lag.
- Lyrics are shown only where the file carries them (timed or not): there is no lyrics service and no invented sync.

## How to change it
- The view widths: `miniWidth`, `playerWidth`, `browsePanelWidth` in `AudioPlayerPopup.qml`; the vinyl's look and motion in the mockup's
  tabs (Save).
- Where the music lives or how an album is told from a loose song: `player.jsonc` `paths` (MpdService's `musicDir`, `albumsSubdir`,
  `tracksSubdir`, `playlistsSubdir`, `favoritesName`, `coverNames`).
- The bar disc's flourish (windup, coast, turns): `PlayerBarButton.qml` (`windupMs`, `coastMs`, `turns`).
- A row's right-click menu: the `rows` lists in `AudioPlayerPopup.qml` (queue) and `PlayerLibrary.qml` (library).
- The queue shuffle's spread: `player.jsonc` `shuffle`.

## Traps
- **VLC is on the bus under two names at once** (`vlc` and `vlc.instance<pid>`); a second mpv takes the second name because the first is taken. Only
  VLC's are one program (`PlayerRules.twin`).
- **A program says a new song in pieces**: the title, then the artist, then the cover, some with a stop in between. `OtherPlayer` waits for it to be whole
  (`settleMs`), and `PlayerChoice` for the stop to be one (`yieldMs`).
- **Calling what a player says it cannot do is a warning in the log**: every call asks its `can...` first.

Gate: `tools/dev/smoke.sh mockups/audio_player.qml`, then `tools/dev/smoke.sh shell.qml`. Other players: `node tools/dev/player_rules_cases.js` (the rules),
`tools/dev/player_others_probe.sh` (programs on a private bus), `tools/dev/player_swap_probe.sh` (the popup while the player changes).
