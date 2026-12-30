---
title: Use the command line
icon: mdi:console
order: 6
createTime: 2026/12/29 00:30:00
permalink: /guides/command-line/
---

`jacket-cli` does what the app does, without a window. It's good for looking at an iPod without changing it, and for finding out why the app won't sync.

Build it from the source:

```shell
git clone https://github.com/SpechtLabs/jacket.git && cd jacket
swift build -c release --product jacket-cli
alias jacket-cli="$PWD/.build/release/jacket-cli"
```

## Look first

None of these change anything:

```shell
jacket-cli ipods
jacket-cli inspect /Volumes/IPOD
jacket-cli verify /Volumes/IPOD
```

`verify` answers the question that matters: may jacket write to this iPod?

## See what a sync would do

```shell
jacket-cli plan /Volumes/IPOD ~/Music/Library --only "Odile Marrow"
```

`+` adds, `-` removes, `~` updates tags or the cover, `±` replaces the audio.

::: warning The selection is complete every time
The iPod ends up with exactly what you name. If you sync one album today and another one tomorrow, the first one goes away again. Repeat `--only` to name several.
:::

## Sync

```shell
jacket-cli sync /Volumes/IPOD ~/Music/Library --only "Odile Marrow"
jacket-cli eject /Volumes/IPOD
```

<kbd>Ctrl</kbd>+<kbd>C</kbd> stops after the current song.

## From Navidrome

Give an address instead of the folder. Without `--only` and `--playlist` you get everything, including your own playlists and the favorites:

```shell
export JACKET_NAVIDROME_USER=marlow
read -rs "JACKET_NAVIDROME_PASSWORD?Password: " && export JACKET_NAVIDROME_PASSWORD
jacket-cli plan /Volumes/IPOD https://music.example.org --playlist Favorites
```

Add `--report-plays` to `sync` to send plays and ratings back. [Sync from Navidrome](navidrome.md) explains what that covers.

All commands and options are in the [reference](../reference/commands.md).
