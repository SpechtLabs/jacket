---
title: Files on the Mac and the iPod
icon: mdi:folder
order: 4
createTime: 2026/12/29 00:30:00
permalink: /reference/files/
---

## On the Mac

In `~/Library/Application Support/jacket`:

| Path | Holds |
| ---- | ----- |
| `Backups/` | The iPod's databases from before each sync. The ten newest and the first |
| `iPods/` | What was on each iPod at the last sync, to plan while it's away |
| `Diagnostics/` | The values you typed in from each iPod's diagnostic mode |
| `models.json` | Model and colour of the iPods that told their serial number in a diagnosis |
| `library.json`, `navidrome.json` | Tags of your library, so that the next start is fast |
| `ticks.json`, `ticks-navidrome.json` | What you ticked, for the folder and for the server |
| `Plays/` | Plays and ratings from the iPod that Navidrome hasn't confirmed yet |
| `Work/` | Converted songs on their way to the iPod |

Keep `Backups/`, `Diagnostics/`, `Plays/` and the ticks. The rest can be deleted; jacket makes it again.

The sign-in for Navidrome is in your keychain, under `de.specht-labs.jacket`.

## On the iPod

| Path | Holds |
| ---- | ----- |
| `iPod_Control/Music/F00` to `F49` | The songs, under names that mean nothing |
| `iPod_Control/iTunes/iTunesDB` | The music database, with the signature |
| `iPod_Control/Artwork/` | The covers and their database |
| `iPod_Control/jacket/` | jacket's record of what it put there |

The folder `iPod_Control` is hidden in Finder. Deleting songs in there by hand doesn't free the iPod's menu from them; use jacket for that.

If the record in `iPod_Control/jacket` is missing, jacket treats all music as somebody else's and leaves it alone.
