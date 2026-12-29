---
title: Your first sync
icon: mdi:rocket-launch
order: 1
createTime: 2026/12/29 00:30:00
permalink: /getting-started/first-sync/
---

In this tutorial you put one album on an iPod classic, look at what jacket did, and take it off again. Reckon with a quarter of an hour.

::: warning jacket is new
Its database code has been compared with another program's and interrupted at every step, but it hasn't been used on many real iPods. Start with an iPod whose music you still have somewhere else.
:::

You need a Mac with macOS 26, an iPod classic with its cable, and a folder of tagged music.

## Install jacket

Download [jacket.dmg](https://github.com/SpechtLabs/jacket/releases/latest/download/jacket.dmg), open it and drag jacket to Applications. If there's no release yet, or macOS refuses to open the app, see [Install jacket](../guides/install.md).

## Keep the Finder out of it

macOS can sync an iPod too, and then replaces what jacket put there. It only does that to an iPod that you set up in the Finder, so there are two cases:

- **The Finder asks you to set the iPod up or to restore it?** Don't. Close the window; jacket doesn't need it.
- **You've synced this iPod with this Mac before?** Select it in the Finder's sidebar, open **General**, untick **Automatically sync when this iPod is connected**, and click **Apply**.

jacket can't look up that switch, so it asks you once per iPod. It also checks the iPod's database right before every change, and stops if something else has written to it.

## Choose the library

Open jacket. It asks **Where does your music live?** Pick the folder that holds your artists. jacket reads the tags and changes nothing in there.

You get a table with your whole library, everything ticked.

## Pick one album

Choose **Untick All** from the Edit menu, then tick a single album. The column **On the iPod as** tells you what happens to it: a FLAC becomes Apple Lossless with the same audio, an MP3 stays an MP3.

## Plug the iPod in

The bar at the bottom now shows the iPod, not as it is but as it will be after the sync. The orange piece is your album.

If the iPod holds music already, jacket asks what to do with it. Take **Keep its music and add mine**.

## Look before you sync

Click **Changes**. This is the complete list of what's going to happen, with a reason for each line. If something is listed under *Remove* that you want to keep, stop here.

Then press **Sync**. The same list fills with ticks, and at the end it says something like:

> 14 tracks = 14 added

## Listen

Press **Eject**, wait for "safe to unplug", and unplug it. On the iPod, look under Music > Albums.

## Take it off again

Plug the iPod in, untick the album and open **Changes**. It's listed under *Remove* now. Press **Sync**, and the iPod is as it was, except for a small folder with jacket's own notes.

## Where to go next

- [Choose what goes on the iPod](../guides/choose-music.md), for the real selection.
- [Back up and restore](../guides/backup.md), before you put your main iPod on the cable.
- [What a sync does](../understanding/sync.md), if you'd like to know why it's safe to pull the plug.
