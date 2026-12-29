---
title: Which iPods
icon: mdi:ipod
order: 2
createTime: 2026/12/29 00:30:00
permalink: /reference/ipods/
---

jacket was built for the iPod classic first. It can also write to most older iPods with a screen, but nobody has tried that on a real one of those yet.

| Model | Years | Works |
| ----- | ----- | ----- |
| iPod classic, 80, 120 and 160 GB | 2007 to 2014 | Yes |
| iPod, third and fourth generation | 2003 to 2004 | Experimental |
| iPod photo and iPod with colour screen | 2004 to 2005 | Experimental |
| iPod with video, fifth generation, also the late 2006 one | 2005 to 2007 | Experimental |
| iPod mini, first and second generation | 2004 to 2005 | Experimental |
| iPod nano, first to fourth generation | 2005 to 2009 | Experimental |
| iPod, first and second generation | 2001 to 2003 | No, FireWire only |
| iPod nano, fifth to seventh generation | 2009 to 2017 | No, the signature isn't open |
| iPod shuffle, all generations | 2005 to 2017 | No, not until it's tested |
| iPod touch | 2007 to 2022 | No, it has no disk mode |

- "Yes" means that jacket is written for this model. It works end to end on a real 160 GB classic from September 2009. The automatic tests run on disk images laid out like an iPod.
- "Experimental" means that jacket follows what other projects found out about the model. jacket's output was compared with that of [libgpod](https://github.com/strawberrymusicplayer/strawberry-libgpod) on disk images, never on a device. jacket says so and asks once before the first sync.

Before the first write, jacket has to rebuild the iPod's own database byte for byte, signature included, whatever the model. If it can't, it doesn't write.

An iPod with a flash card in place of the disk works like the model it's in. *Mac OS Extended* and *FAT32* are both fine.

jacket recognises every iPod with a click wheel, every mini, nano and shuffle, and the ones before them. It draws the one you connect in its own shape and colour, also if it can't sync it. If an iPod has no note about its colour on its disk, you can pick it under the drawing. Or open [Diagnostics](../guides/diagnose.md) once: that asks the iPod for its serial number, which gives the colour away, and jacket remembers it.

jacket creates a database from nothing only on a classic, because on other models it couldn't compare its work with the iPod's own. For an experimental iPod without one that means:

- **Its disk is empty:** the Finder can set it up, by restoring it. That erases everything on the iPod.
- **Only the music database is missing:** its songs may still be there. Restoring it in the Finder would erase them, so copy what you need first.

## What differs

| Generation | USB product | Signature | Cover sizes in pixels (format number) | Apple Lossless | Music folders |
| ---------- | ----------- | --------- | ------------------------------------- | -------------- | ------------- |
| 3 | 1201 | None | None | After the update of April 2004 | 20 or 50 |
| 4, with a grey screen | 1203 | None | None | Yes | 50 |
| photo, colour | 1204 | None | 56 (1017), 140 (1016) | Yes | 50 |
| video, 5 and 5.5 | 1209 | None | 100 (1028), 200 (1029) | Yes | 50 |
| mini 1 and 2 | 1205 | None | None | mini 1 after the update of April 2004, mini 2 yes | 6 or 20 |
| nano 1 | 120a | None | 42 (1031), 100 (1027) | Yes | 3 or 6 |
| nano 2 | 1260 | None | 42 (1031), 100 (1027) | Yes | 3, 6 or 14 |
| nano 3 | 1262 | hash58 | 55 (1061), 128 (1055 and 1068), 320 (1060) | Yes | 6 or 14 |
| nano 4 | 1263 | hash58 | 50 (1074), 80 (1078), 128 (1055 and 1068), 240 (1071 and 1084) | Yes | 14 |
| classic | 1261 | hash58 | 55 (1061), 128 (1055), 320 (1060) | Yes | 50 |

The same for all of them: the database is `iPod_Control/iTunes/iTunesDB`, covers are in `iPod_Control/Artwork`, and MP3 and AAC play up to 320 kbit/s and 48 kHz. Apple Lossless goes up to 16 bit and 48 kHz.

jacket uses the music folders that are there. The USB product number decides what an iPod is; what its disk says about the model only adds details, since those files get copied. Sources read the product numbers 1206 to 1208 differently, so jacket doesn't write to an iPod with one of them.

### Known traps

- **Shared covers.** From the nano 3 and the classic on, all songs of an album can share one picture. Older models need a copy for every song. jacket writes them that way, so covers take more room there.
- **Memory.** Small models read the whole database into memory, about 32 MB. With many thousands of songs the iPod may show none or restart.
- **Old software.** An iPod 3 or mini 1 that never got an update may skip Apple Lossless files. Update it in the Finder or iTunes.
- **Gaps.** Only the 5.5, the classic and the nano from the third generation on play albums without gaps. The others leave a short pause.

## Why not the others

### iPod 1 and 2

They connect with FireWire only, and [macOS 26 no longer supports FireWire](https://tidbits.com/2025/09/19/support-for-firewire-removed-from-macos-26-tahoe).

### iPod nano 5

Next to the usual one it needs a second signature, hash72, and its database is a compressed file plus several SQLite files. The known way to compute hash72 uses a fixed key whose origin nobody explains, and values taken from a file that iTunes already signed for the same iPod ([source](https://github.com/strawberrymusicplayer/strawberry-libgpod/blob/69ad3dcb64f7f38410bfb4078f5441eb0b7ddf48/src/itdb_hash72.c)). jacket doesn't ship keys of unclear origin. SQLite files also can't be rebuilt byte for byte, so jacket's check before the first write wouldn't work.

### iPod nano 6 and 7

They want a third signature, hashAB. libgpod can only make it with [a separate binary](https://github.com/strawberrymusicplayer/strawberry-libgpod/blob/69ad3dcb64f7f38410bfb4078f5441eb0b7ddf48/src/itdb_hashAB.c), and the [open reimplementation](https://github.com/dstaley/hashab) was made by taking such code apart. There's no known public description to write it from.

### iPod shuffle

The shuffle plays what's listed in a file called `iTunesSD`. That format is known and needs no signature, so jacket could write it.

The reason to wait is a single report. The podkit project filled a second-generation shuffle in August 2026, plugged it in again, and [found that macOS had removed the songs](https://github.com/jvgomg/podkit/blob/abaf519a02d8dab100da627c2f4a3a3791aa760e/backlog/drafts/draft-022%20-%20macOS-Music.app-auto-sync-wipes-podkit-synced-iPods.md). Turning off automatic syncing in the Music app may prevent that, but there's no report of anyone trying. Without a shuffle to test on, jacket leaves them alone.

### iPod touch

It syncs like an iPhone and never shows up as a disk.

## Sources

- Product numbers: the [USB ID list](http://www.linux-usb.org/usb.ids) and [iOpenPod's device catalogue](https://github.com/TheRealSavi/iOpenPod/blob/a03fa8d44f1d90c7281723aa54321c08608937fe/src/device_registry/data/catalog.py), which agree on every number in the table.
- Signatures, cover sizes and folders: [libgpod's device tables](https://github.com/strawberrymusicplayer/strawberry-libgpod/blob/69ad3dcb64f7f38410bfb4078f5441eb0b7ddf48/src/itdb_device.c), compared with iOpenPod's.
- Audio and shared covers: what real iPods report about themselves, collected by [podkit](https://github.com/jvgomg/podkit), for the mini 2, nano 2, 3 and 4 and the video. For the others, [Apple's data sheets](https://support.apple.com/112507) and the notes for the iPod update of April 2004.
