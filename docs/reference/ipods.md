---
title: Which iPods
icon: mdi:ipod
order: 2
createTime: 2026/12/29 00:30:00
permalink: /reference/ipods/
---

| Model | Years | Works |
| ----- | ----- | ----- |
| iPod classic, 80 and 160 GB | 2007 | Yes |
| iPod classic, 120 GB | 2008 | Yes |
| iPod classic, 160 GB | 2009 | Yes |
| All others | | No |

"Yes" means that jacket is written for them. They all report the USB product number 1261 and use the same signature. So far the tests ran on disk images laid out like an iPod, not on every model.

An iPod with a flash card in place of the disk works as long as it's still a classic.

Both formats are fine: *Mac OS Extended*, from an iPod set up on a Mac, and *FAT32*, from one set up on Windows.

## Why not the others

- The nano, from the third generation, and the touch sign their databases in other ways.
- Older models with a click wheel don't check a signature. Supporting them would be possible, but nobody has tried it with jacket.
- The shuffle uses a different database.

jacket recognises every iPod with a click wheel, every mini, nano and shuffle, and the ones before them. It draws the one you connect in its own shape and colour, and refuses to write to anything but a classic. If an iPod has no note about its colour on its disk, you can pick it under the drawing. Or open [Diagnostics](../guides/diagnose.md) once: that asks the iPod for its serial number, which gives the colour away, and jacket remembers it.
