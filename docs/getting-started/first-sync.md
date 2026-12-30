---
title: Your first sync
icon: mdi:rocket-launch
order: 1
createTime: 2026/12/29 00:30:00
permalink: /getting-started/first-sync/
---

In this tutorial you put one album on an iPod, look at what jacket did, and take it off again. Reckon with a quarter of an hour.

::: warning jacket is new
It works end to end on a real iPod classic from September 2009, and its database code has been interrupted at every step on disk images. That's still only one iPod, so start with an iPod whose music you still have somewhere else.
:::

You need a Mac with macOS 26, an iPod with its cable, and a folder of tagged music or a Navidrome server. The iPod classic is the one jacket was built for. For most others jacket is an experiment, and it asks you once whether you want to try; see [Which iPods](../reference/ipods.md).

## Install jacket

Download [jacket.dmg](https://github.com/SpechtLabs/jacket/releases/latest/download/jacket.dmg), open it and drag jacket to Applications. If macOS refuses to open the app, see [Install jacket](../guides/install.md).

## Keep the Finder out of it

macOS can sync an iPod too, and then replaces what jacket put there. It only does that to an iPod that you set up in the Finder, so there are two cases:

- **The Finder asks you to set the iPod up or to restore it?** Don't. Close the window; jacket doesn't need it.
- **You've synced this iPod with this Mac before?** Select it in the Finder's sidebar, open **General**, untick **Automatically sync when this iPod is connected**, and click **Apply**.

jacket can't look up that switch, so it asks you once per iPod: **Is the Finder's own syncing off?** Click **It's Off** when you've made sure. It also checks the iPod's database right before every change, and stops if something else has written to it.

## Choose the library

Open jacket. It asks **Where does your music live?** Pick the folder that holds your artists. jacket reads the tags and changes nothing in there.

If your music is on a Navidrome server, you can [connect to that](../guides/navidrome.md) instead. The rest of this page is the same.

jacket opens **Selection**, a table with your whole library. Everything is ticked.

## Pick one album

Click **Select Nothing** above the list, then tick a single album. The column **On the iPod as** tells you what happens to it: a FLAC becomes Apple Lossless with the same audio, an MP3 stays an MP3.

![The selection: what's in the library on the left, what's on the iPod on the right](/images/selection-light.png)

![The selection: what's in the library on the left, what's on the iPod on the right](/images/selection-dark.png)

## Plug the iPod in

jacket switches to the iPod's page. If the iPod holds music already, it asks what to do with it. Choose **Keep and Add**.

![The iPod's page: a drawn iPod shows 84 changes, next to it the button Sync: 60 new, 12 removed](/images/ipod-light.png)

![The iPod's page: a drawn iPod shows 84 changes, next to it the button Sync: 60 new, 12 removed](/images/ipod-dark.png)

The bar at the bottom shows the iPod as it will be after the sync, not as it is now. The orange piece is your album.

## Look before you sync

Click **Review the Changes**. This is the complete list of what's going to happen, with a reason for each line. If something is listed under *Remove* that you want to keep, stop here.

![The list of changes, with a reason for each line](/images/changes-light.png)

![The list of changes, with a reason for each line](/images/changes-dark.png)

The button says what it will do, for example **Sync: 14 new**. If it would remove songs, it says that too. Press it, leave the lid of the Mac open, and wait until the page says **Done**.

## Listen

Press **Eject**, wait until jacket says that the iPod is safe to unplug, and do that. On the iPod, look under Music > Albums.

## Take it off again

Plug the iPod in, untick the album and open **Changes**. It's listed under *Remove* now. Press **Sync**, and the iPod is as it was, except for a small folder with jacket's own notes.

## Where to go next

- [Choose what goes on the iPod](../guides/choose-music.md), for the real selection.
- [Back up and restore](../guides/backup.md), before you put your main iPod on the cable.
- [What a sync does](../understanding/sync.md), if you'd like to know why it's safe to pull the plug.
