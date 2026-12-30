---
title: Decisions behind jacket
icon: mdi:compass-outline
order: 3
createTime: 2026/12/29 00:30:00
permalink: /understanding/decisions/
---

## One app instead of two

The usual way is one program that converts FLAC to something the iPod plays, a second folder with all the results, and then Finder. That costs the space twice, and every new album means doing it again. jacket converts while it copies. The converted files only ever exist on the iPod.

## Nothing but macOS

There are no third-party packages. macOS brings everything needed to decode FLAC, Opus and Vorbis and to write Apple Lossless and AAC, so ffmpeg isn't needed either. An app like this gets used twice a year, and the less it depends on, the longer it works.

## The iPod mirrors the selection

What's ticked is on the iPod, and what isn't ticked isn't. Rules such as "add but never remove" sound safer but end with an iPod nobody understands. Instead, you see every change with its reason before it happens.

## The library is read-only

jacket doesn't fix tags or move files. Tools for that exist, and [sleeve](https://github.com/SpechtLabs/sleeve) is one of them. The two share no code, and jacket works with any folder of tagged music.

Plays and ratings are the one thing that can travel back, and only to [Navidrome](../guides/navidrome.md), which has a place for them. It's off by default. A folder has no such place except the files' own tags, and jacket leaves those alone.

## Navidrome next to the folder, not instead of it

A server knows things a folder doesn't: playlists, favorites, what you've played. It also has to be running, and not everybody has one. So both are there, and you can switch.

jacket asks Navidrome which songs exist, but reads the tags out of the files itself, by fetching only the part that holds them. That's slower the first time than believing the server's list. In return a song looks exactly the same from both sides, and changing from one to the other copies nothing again.

jacket needs the original files. It asks Navidrome for them unconverted and does its own converting, as with a folder.

## The iPod classic first, others as an experiment

The classic has room for a whole library, so jacket was built for it. Many older iPods use the same kind of database, without the signature or with the same one. What differs is in one description per model: signature, cover sizes, and whether songs can share a cover. The rest of the code doesn't ask which iPod it is.

Nobody who worked on this had one of the other models. That's why jacket calls them experimental, asks before the first sync, and doesn't make a database from nothing there. The check before the first write is the same for all of them.

A model stays out if jacket can't make its signature from public knowledge, or if macOS works against it. [Which iPods](../reference/ipods.md#why-not-the-others) has the reasons for each.

## Not in the Mac App Store

Apps from the store run in a sandbox that doesn't let them talk to an iPod's disk and USB the way jacket has to.
