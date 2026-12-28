# jacket

Puts a music library on an iPod classic (2007 to 2009, USB product 1261) without Finder or Music.
A Mac app, and the same thing as a command-line tool.

![The list of changes before a sync](docs/images/changes-light.png)

It writes to an iPod only after signing the iPod's own database in memory and getting the very same bytes.
No real iPod has been written to yet.

| Target | Does |
| --- | --- |
| `PodDB` | reads, writes and signs iTunesDB, ArtworkDB, thumbnails and Play Counts |
| `PodDevice` | finds iPods, backs up, checks whether writing is safe, writes files so that they survive a pulled cable, ejects |
| `Library` | reads tags, lengths and covers of FLAC, MP3, Opus, Vorbis and M4A |
| `Convert` | FLAC to Apple Lossless (16 bit, 48 kHz at most), Opus and Vorbis to AAC; MP3 and AAC stay as they are |
| `PodSync` | works out what to change, and changes it |
| `JacketModel` | everything the app shows and does, without the window; also the demo |
| `JacketApp` | the app's window; the product is called `jacket` |
| `jacket-cli` | all of it on the command line; `jacket-cli help` lists the commands |

There are no dependencies outside macOS. The library is any folder of tagged music files, laid out as
`Artist/Album (Year)/NN - Title.ext`; [sleeve](https://github.com/SpechtLabs/sleeve) is one way to make such a folder. It is only ever read.

The interface is described in [docs/ui/design.md](docs/ui/design.md).

## Building

macOS 26 and Xcode 27.

    swift build -c release
    swift test
    mise run test:all     # every interruption point, and the comparison with libgpod; needs Docker

`swift build -c release --product jacket --arch arm64 --arch x86_64` builds the app's program for both kinds of Mac.
`scripts/icon.sh [file.icns]` draws the icon.

### Demo

    swift run jacket --demo [scene] [--appearance light|dark]

runs on invented music and an invented iPod. It looks for no real iPod and keeps nothing. Scenes:
`selection`, `changes`, `syncing`, `done`, `stopped`, `interrupted`, `up-to-date`, `too-much`, `past`, `first-run`, `scanning`, `library-missing`, `no-ipod`, `never-ipod`, `no-disk`, `unknown-ipod`, `new-ipod`, `unreadable`, `music`, `other-library`.
In debug builds `--capture file.png` takes a picture of the window and quits; the pictures in `docs/images` come from there.

Tests make their own audio, databases and disk images.

## How a sync stays safe

1. The gate: iPod classic, GUID known, database readable, signature right, and reading plus writing gives back every byte.
2. The databases are copied to the Mac and the copies are checked.
3. Songs and thumbnails are written first, then the artwork database, jacket's record, and the music database last.
   Each database is written next to the old one, flushed to the disk and renamed over it.
4. Files are deleted only once no database mentions them.
5. File names go into a journal before the files exist, so an interrupted sync leaves nothing behind for long.

Steps 3 to 5 repeat every 25 songs or two minutes. After an interruption the iPod has the state of the last repeat.

jacket keeps its record in `iPod_Control/jacket` on the iPod. Songs that aren't in it belong to someone else and stay.

## Plays and ratings

Plays, skips, ratings and On-The-Go playlists from the iPod go into the iPod's database, since the iPod loses track
of them when the database changes. jacket does nothing else with them.

## Origins

The formats are implemented from public descriptions of them, above all the iPodLinux wiki, and checked against
databases made with libgpod. The steps of the signature follow libgpod's `itdb_hash58.c` by Christophe Fergeau,
which is based on a proof of concept by wtbw; its licence notice is in `NOTICE`. The code here is written anew.
jacket is licensed under Apache-2.0.
