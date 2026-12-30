---
title: Back up and restore
icon: mdi:backup-restore
order: 5
createTime: 2026/12/29 00:30:00
permalink: /guides/backup/
---

Before every sync, jacket copies the iPod's databases to the Mac and checks the copy. If that fails, it doesn't sync. A folder with databases that can't be read counts as a failure, too.

The databases are the list of songs, playlists, ratings and covers. They're small, and without them the iPod shows no music even though the files are there.

## Where the backups are

In `~/Library/Application Support/jacket/Backups`, in a folder per iPod. jacket keeps the ten newest and always the very first one, from before it touched the iPod.

## Go back to one

This needs the [command-line tool](command-line.md):

```shell
jacket-cli backups /Volumes/IPOD
jacket-cli restore /Volumes/IPOD <backup>
```

It first backs up the databases that are on the iPod now and prints the name of that backup, so you can go back again. If they can't be read, it stops before it changes anything. Add `--without-backup` to restore anyway; the present databases are lost then.

Then it puts the old databases back and lists the songs they mention that aren't on the iPod any more. It can't bring those files back. Sync afterwards to fill the gaps.

## Save the songs too

If the iPod holds music that you don't have anywhere else, copy the whole disk:

```shell
jacket-cli backup /Volumes/IPOD --everything
```

That needs as much room on the Mac as there's music on the iPod, and an hour or more. Files and folders that can't be opened are left out, and jacket lists them. A read error in the middle of a file ends the copy.

A backup, a restore and a sync can't run at the same time on one iPod.
