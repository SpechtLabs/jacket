---
title: Choose what goes on the iPod
icon: mdi:checkbox-multiple-marked
order: 2
createTime: 2026/12/29 00:30:00
permalink: /guides/choose-music/
---

The iPod ends up with what's ticked, and with the music that somebody else put there. Nothing happens until you press **Sync**.

## Tick and untick

Tick an artist to take everything, or open the artist and tick single albums. A dash instead of a tick means "some of it". <kbd>Space</kbd> toggles the selected rows, and <kbd>⌘Z</kbd> takes a tick back.

**Select Everything** and **Select Nothing** above the list tick or untick the whole library. During a search or on a page that shows only a part of it, they're called **Select Shown** and **Deselect Shown**, and what you can't see stays as it is.

![The selection: what's in the library on the left, what's on the iPod on the right](/images/selection-light.png)

![The selection: what's in the library on the left, what's on the iPod on the right](/images/selection-dark.png)

The sidebar narrows the table to albums or singles, and the search field to a name. **Show Only Ticked** in the View menu hides the rest, and **Only Changes** leaves what the next sync touches.

**Albums** shows the same as covers:

![Albums as covers, with a mark on those that go on the iPod](/images/albums-light.png)

![Albums as covers, with a mark on those that go on the iPod](/images/albums-dark.png)

With Navidrome as the source, there's also a page for [playlists](navidrome.md#take-playlists-along).

## Make it fit

The bar at the bottom counts sizes *after* conversion. If the selection is too large, it runs past the end in red and says by how much. Untick something until it fits; jacket never picks for you.

FLAC takes about as much room as Apple Lossless as it did before. Opus grows a little when it becomes AAC.

## Two editions of the same album

If one edition contains every song of another, the smaller one starts unticked, with a note about which one has it all. Tick it if you want both. Editions that only share some songs count as separate albums.

You can switch this off in **Settings > Editions**.

## Leave one change out

Right-click a line in **Changes** and choose **Leave This Out of the Sync**. That's the same as changing the tick.

## Sync when you plug it in

Turn on **Settings > Sync when an iPod is connected**, and jacket reads your library again and starts the sync by itself. It works while jacket is open. An iPod that was plugged in before you opened jacket waits for **Sync**, so you can change the selection in peace.

jacket still leaves these to you:

- The first sync of an iPod, and everything that needs an answer: music from elsewhere, music from another library, the question about the Finder.
- A sync that would remove more than 25 songs, or more than a quarter of what jacket put on the iPod. Maybe your library just isn't complete at the moment, so jacket shows the number and waits.

While it reads the library, **Don't Sync** calls it off. Ticking or unticking something does too.

## Plan without the iPod

You can tick and untick while the iPod is somewhere else. jacket remembers what was on it and shows the changes for the next time.
