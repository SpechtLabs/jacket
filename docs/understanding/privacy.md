---
title: What leaves your Mac
icon: mdi:incognito
order: 4
createTime: 2026/12/29 00:30:00
permalink: /understanding/privacy/
---

Nothing, as long as your library is a folder. jacket has no account and no telemetry. It doesn't look for updates, so have a look at the [releases](https://github.com/SpechtLabs/jacket/releases) now and then.

If the folder is on a NAS, macOS reads it over your network. jacket only sees a folder.

## With Navidrome

If you [connect jacket to Navidrome](../guides/navidrome.md), it talks to the address you typed and to nothing else. It asks for the songs, covers, playlists and favorites. It changes nothing there, with one exception that is off until you turn it on: **Send plays and ratings to Navidrome** reports what you played and rated on the iPod.

- **Your sign-in** is in the macOS keychain. For a password, jacket keeps a token made from it and never the password itself. The token opens Navidrome just like the password would, so change the password if you lose the Mac.
- **An address without `https`** isn't encrypted. Others in the same network could read along, and jacket says so before you sign in.
- **What Navidrome does with your plays** is up to its settings. It may pass them on to Last.fm or ListenBrainz.
