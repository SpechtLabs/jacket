---
title: Sync from Navidrome
icon: mdi:server-network
order: 3
createTime: 2026/12/30 12:00:00
permalink: /guides/navidrome/
---

jacket can take its music from a [Navidrome](https://www.navidrome.org) server instead of a folder. You get the same list to tick, and your playlists and favorites come along to the iPod. If you like, jacket also tells Navidrome what you played on the way.

## Connect

1. Choose **File > Connect to Navidrome…**, or click **Connect…** when jacket asks where your music lives.
2. Type the address you open Navidrome with in the browser, and press **Connect**.
3. If Navidrome wants a sign-in, jacket asks for your user name and password, or for an API key.

![The sheet that connects to Navidrome](/images/connect-light.png)

![The sheet that connects to Navidrome](/images/connect-dark.png)

A server behind a proxy that already knows who you are needs no sign-in. jacket tries the encrypted address first and tells you if there is none.

The first look at a large library takes a moment, because jacket reads the beginning of every song. After that it only reads what's new.

## Take playlists along

**Playlists** in the sidebar lists yours, with **Favorites** at the top: the songs you gave a heart or a star, newest first. Yours are ticked to begin with. Playlists that others made public say whose they are and aren't ticked. Private ones of others don't appear, even if your account is an admin.

![The playlists, with ticks and with marks on those that change](/images/playlists-light.png)

![The playlists, with ticks and with marks on those that change](/images/playlists-dark.png)

A ticked playlist brings all its songs, even those whose album isn't ticked. The list says so next to both. To leave one of these songs at home, take it off the playlist in Navidrome or untick the playlist.

On the iPod the playlists are under **Playlists**, in the same order. jacket updates or removes only the ones it made; On-The-Go playlists and those from iTunes stay as they are.

## Send plays and ratings back

This is off until you turn on **Settings > Send plays and ratings to Navidrome**. Each sync then tells Navidrome:

- how often you played a song since the last sync, and when you last did
- the stars you gave it on the iPod, or that you took them away

The iPod only remembers the time of the last play. If you played a song four times, all four get that time.

If Navidrome is set up to pass plays on to Last.fm or ListenBrainz, these go there too.

When the server can't be reached, jacket keeps the plays on your Mac and sends them the next time. It checks what already arrived, so a lost connection doesn't count anything twice. Someone who listens to the same song in Navidrome at that very moment can throw the check off by a play.

Skipped songs stay between you and the iPod. Ratings only go one way: stars you give in Navidrome don't show up on the iPod.

## Switch between folder and server

If Navidrome serves the folder you've been syncing from, switching copies nothing again. jacket recognizes a song by its audio, not by where it came from, and takes your ticks along. The folder has no playlists, so going back to it takes them off the iPod.

If the server holds different music, the list of changes shows what would leave the iPod before anything happens.

## If something's in the way

| jacket says | Then |
| ----------- | ---- |
| It can't reach the server | Check that the address opens in your browser. At home, macOS asks once whether jacket may look for devices in your network; you can change that in **System Settings > Privacy & Security > Local Network** |
| It doesn't accept the sign-in | Choose **Connect again…** and sign in |
| Navidrome is still looking through its files | Wait for its scan to end, then press **Try again** |

In none of these cases does jacket touch the iPod.
