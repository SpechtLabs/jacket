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

jacket doesn't fix tags, move files or write play counts back. Tools for that exist, and [sleeve](https://github.com/SpechtLabs/sleeve) is one of them. The two share no code, and jacket works with any folder of tagged music.

## Only the iPod classic

It's the one with room for a whole library, and its signature is understood. Every other model would need its own research and a device to test on.

## Not in the Mac App Store

Apps from the store run in a sandbox that doesn't let them talk to an iPod's disk and USB the way jacket has to.
