<div align="center">

<img src="docs/.vuepress/public/images/jacket.svg" width="150" alt="">

# jacket

**Your own music library, on your iPod.**

A Mac app that converts, copies and syncs, without Finder or Music.

[Your first sync](docs/getting-started/first-sync.md) · [Install](docs/guides/install.md) · [Documentation](docs/README.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/.vuepress/public/images/ipod-dark.png">
  <img src="docs/.vuepress/public/images/ipod-light.png" alt="The iPod's page: a drawn iPod shows 84 changes, next to it the button Sync: 60 new, 12 removed">
</picture>

The iPod classic still sounds good, holds 160 GB and never asks for a subscription. Getting a FLAC library onto one is the annoying part: convert everything into a second folder, add that to Music, let Finder sync, and do it again for each new album.

jacket is one app for all of it. Point it at your music folder or your Navidrome server, tick what you want to take along, and press Sync.

> [!NOTE]
> jacket works end to end on a real iPod: a 160 GB classic from September 2009. Its database code has also been checked against libgpod and interrupted at every step on disk images. Older iPods and the nano are experimental, and nobody has tried jacket on one of those yet. It's still new, so keep a copy of your music somewhere else.

## What you can rely on

**You see it before it happens.** The app lists every album it will add, remove or update, with the reason. Songs that jacket didn't put on the iPod stay there unless you say otherwise.

**You can pull the cable.** The iPod has a complete database at every moment. After an interruption it plays what made it, and the next sync carries on from there.

**Lossless stays lossless.** FLAC becomes Apple Lossless with the same audio, bit for bit. MP3 and AAC are copied as they are, and only Opus and Vorbis are converted to AAC.

**Your music is read-only.** jacket changes no tag, writes no file and makes no second copy on the Mac. Converted songs exist on the iPod only.

**It refuses when it isn't sure.** Before the first change, jacket has to reproduce the iPod's own database, byte for byte. If it can't, it doesn't write.

**It shows how the iPod is doing.** [Diagnostics](docs/guides/diagnose.md) reads the disk, the connection and the firmware of a second-hand iPod, finds songs the disk can't read, and changes nothing.

## What it looks like

Tick artists, albums or songs. Next to each stands what it is at home and what it becomes on the iPod.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/.vuepress/public/images/selection-dark.png">
  <img src="docs/.vuepress/public/images/selection-light.png" alt="The selection: what's in the library on the left, what's on the iPod on the right">
</picture>

Before anything happens, **Changes** lists all of it, with the reason.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/.vuepress/public/images/changes-dark.png">
  <img src="docs/.vuepress/public/images/changes-light.png" alt="The list of changes, with a reason for each line">
</picture>

With [Navidrome](docs/guides/navidrome.md) as the source, your playlists and favorites come along, and jacket can report back what you played on the iPod.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/.vuepress/public/images/playlists-dark.png">
  <img src="docs/.vuepress/public/images/playlists-light.png" alt="The playlists, with ticks and with marks on those that change">
</picture>

Every name, album and cover in these pictures is made up.

## Get it

```bash
brew install --cask spechtlabs/tap/jacket
```

Or download **jacket.dmg** from the [releases](https://github.com/SpechtLabs/jacket/releases), open it and drag jacket to Applications. You need macOS 26 and an iPod, best a classic. [Which iPods](docs/reference/ipods.md) lists the others. [Install jacket](docs/guides/install.md) has the details, including what to do if macOS asks whether you trust the app.

To build it yourself, you need Xcode 27:

```bash
git clone https://github.com/SpechtLabs/jacket.git && cd jacket
scripts/package.sh && open dist/jacket-0.0.0.dmg
```

## Documentation

| | |
| --- | --- |
| **Learn** | [Your first sync](docs/getting-started/first-sync.md) |
| **Do** | [Choose music](docs/guides/choose-music.md) · [Sync from Navidrome](docs/guides/navidrome.md) · [Use an iPod with music on it](docs/guides/ipod-with-music.md) · [Back up and restore](docs/guides/backup.md) · [Use the command line](docs/guides/command-line.md) · [Check an iPod's health](docs/guides/diagnose.md) · [Troubleshooting](docs/guides/troubleshooting.md) |
| **Look up** | [Formats](docs/reference/formats.md) · [Which iPods](docs/reference/ipods.md) · [Commands](docs/reference/commands.md) · [Files](docs/reference/files.md) |
| **Understand** | [What a sync does](docs/understanding/sync.md) · [The iPod's database](docs/understanding/database.md) · [Decisions](docs/understanding/decisions.md) · [What leaves your Mac](docs/understanding/privacy.md) |

## Where the music comes from

Any folder of tagged music will do, and so will a [Navidrome](https://www.navidrome.org) server. If yours needs sorting first, [sleeve](https://github.com/SpechtLabs/sleeve) does that on a NAS. The two don't depend on each other.

## Origins and license

The formats are implemented from public descriptions, above all the iPodLinux wiki, and checked against [libgpod](https://sourceforge.net/projects/gtkpod/). The steps of the signature follow libgpod's `itdb_hash58.c`; its notice is in [NOTICE](NOTICE). The code is written anew and licensed under [Apache 2.0](LICENSE). [CONTRIBUTING.md](CONTRIBUTING.md) explains how to work on it.

iPod is a trademark of Apple, which has nothing to do with this project.
