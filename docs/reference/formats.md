---
title: Formats and conversion
icon: mdi:waveform
order: 1
createTime: 2026/12/29 00:30:00
permalink: /reference/formats/
---

| In your library | On the iPod | Audio |
| --------------- | ----------- | ----- |
| FLAC up to 16 bit and 48 kHz | Apple Lossless | The same, bit for bit |
| FLAC above that | Apple Lossless, 16 bit, 44.1 or 48 kHz | Reduced with dither |
| Apple Lossless up to 16 bit and 48 kHz | As it is | The same |
| Apple Lossless above that | Apple Lossless, 16 bit | Reduced with dither |
| MP3 | As it is | The same |
| AAC up to 48 kHz | As it is | The same |
| Opus, Ogg Vorbis | AAC, 256 kbit/s | Converted. You can set 96 to 320 on the command line |

Many "24-bit" files hold 16 bits and padding. jacket notices when that's true for the whole file, and keeps every bit.

The table is the same for every iPod that jacket writes to. They all play Apple Lossless, AAC and MP3, with 16 bit and 48 kHz at most. An iPod from 2003 and the first mini need their last software update for Apple Lossless. Nothing is written to your library; converted files exist on the iPod only.

## What jacket reads

Files ending in `.flac`, `.mp3`, `.opus`, `.ogg`, `.oga` and `.m4a`. Everything else in the folder is ignored.

## Tags

Title, artist, album artist, album, track and disc numbers with their totals, year, genre and the cover from inside the file. Covers are scaled to the [sizes that the iPod shows](ipods.md#what-differs). Models without a colour screen get none.
