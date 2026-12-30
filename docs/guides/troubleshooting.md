---
title: Troubleshooting
icon: mdi:lifebuoy
order: 9
createTime: 2026/12/29 00:30:00
permalink: /guides/troubleshooting/
---

## jacket doesn't see the iPod

- Is it one that works? See [Which iPods](../reference/ipods.md).
- Does Finder show it as a disk? If not, select the iPod in Finder and tick **Enable disk use**.
- Did you refuse access? Look in **System Settings > Privacy & Security > Files & Folders**.
- Try another cable. Many cables only charge.

## "jacket won't write to it"

Before the first change, jacket reads the iPod's database and writes it again in memory. Only if every byte is the same does it go on. The message says what was wrong:

| Message | What it means |
| ------- | ------------- |
| The iPod's FireWire GUID can't be found | Unplug it and plug it in directly, without a hub |
| The signature doesn't match | Another program wrote a database for a different iPod. Let Finder sync it once |
| The database holds something jacket would change by accident | jacket doesn't know a part of it. [Open an issue](https://github.com/SpechtLabs/jacket/issues/new); this is how jacket learns |
| The iPod is mounted read-only | The disk may be damaged. Check it in Disk Utility |
| A part of the disk can't be read | jacket can't tell whether there's music on the iPod, or can't back up its databases. Unplug the iPod, plug it in and try again. If that doesn't help, the disk may be failing: [check it](diagnose.md), and copy what you need before you do anything else |
| There's no music database, or the disk is empty | The iPod was erased or restored. On a classic, choose **Set Up This iPod**; that removes nothing. jacket can't do that on other models yet, see the next two lines |
| This iPod's disk is empty, and jacket can't set up this model yet | The Finder can, by restoring it. That erases everything on the iPod |
| This iPod has no music database, and jacket can't make the first one on this model yet | Its songs may still be there. Restoring it in the Finder would erase them, so copy what you need first |
| jacket can't tell which iPod this is | It has a USB product number that jacket doesn't know. [Open an issue](https://github.com/SpechtLabs/jacket/issues/new) with what `jacket-cli ipods` prints, without the GUID |

In all of these cases nothing on the iPod has changed.

## A sync was cut off

Plug the iPod in again. Everything up to the last save plays, and jacket removes half-copied files by itself. Press **Sync** for the rest.

## The library can't be reached

The network drive isn't mounted. Open it in Finder and press **Try again**. The iPod isn't affected.

For a Navidrome server, see [If something's in the way](navidrome.md#if-something-s-in-the-way).

## The iPod shows no music, or wrong covers

Restart it by holding **Menu** and the centre button until the Apple logo appears. If that doesn't help, [go back to a backup](backup.md#go-back-to-one).

## It stops at the same song

Old iPod disks fail slowly. If the message names the iPod and not your library, try once more. If it stops again, [test the disk](diagnose.md) before you trust it with more.

## Songs don't play on the iPod

Please [open an issue](https://github.com/SpechtLabs/jacket/issues/new) with the format that the table shows for the song, at home and on the iPod.
