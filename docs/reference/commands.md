---
title: Commands
icon: mdi:console
order: 3
createTime: 2026/12/29 00:30:00
permalink: /reference/commands/
---

`jacket-cli <command> <volume> …`, where a volume is a mounted iPod such as `/Volumes/IPOD`, or a folder laid out like one. A library is a folder, or the address of a Navidrome server such as `https://music.example.org`.

| Command | Does | Changes the iPod |
| ------- | ---- | ---------------- |
| `ipods` | Shows the connected iPod, and whether jacket can set it up if its disk is empty | |
| `inspect <volume>` | Shows model, space, music and the last sync | |
| `verify <volume>` | Checks files, signature and whether jacket may write | |
| `diagnose <volume>` | Reports on the disk, the connection, the firmware and the music data. See [Check an iPod's health](../guides/diagnose.md) | |
| `backup <volume>` | Copies the databases to the Mac, or everything with `--everything` | |
| `backups <volume>` | Lists the backups of this iPod | |
| `plan <volume> <library>` | Shows what a sync would do | |
| `sync <volume> <library>` | Syncs | yes |
| `restore <volume> <backup>` | Backs up the present databases, then puts the ones of a backup back | yes |
| `initialize <volume> <name>` | Sets up an iPod classic without any music | yes |
| `eject <volume>` | Ejects it | |

## Options

| Option | For | Meaning |
| ------ | --- | ------- |
| `--only <path>` | `plan`, `sync` | A file or folder inside the library. Can be repeated. Without it, everything is selected |
| `--playlist <name>` | `plan`, `sync` | From Navidrome: only this playlist and its songs. Can be repeated and combined with `--only`. `Favorites` is one |
| `--no-playlists` | `plan`, `sync` | From Navidrome: songs only |
| `--report-plays` | `sync` | Tells Navidrome what was played and rated on the iPod |
| `--aac <kbit/s>` | `plan`, `sync` | Bit rate for Opus and Vorbis, 96 to 320. Default: 256 |
| `--start-fresh` | `plan`, `sync` | Also removes music that jacket didn't put there |
| `--no-artwork` | `sync` | Leaves covers out |
| `--experimental` | `sync` | Goes ahead on a model that jacket was never tried on. Only needed for the first sync |
| `--no-read-back` | `sync` | Doesn't read copied files back to compare them. Faster |
| `--everything` | `backup` | Copies the whole disk |
| `--without-backup` | `restore` | Goes on even if the present databases can't be backed up. They're lost then |
| `--read-test <kind>` | `diagnose` | Also reads songs from the disk: `quick` for about a minute, `full` for all of them. <kbd>Ctrl</kbd>+<kbd>C</kbd> ends it and still prints the report |
| `--json` | `diagnose` | Prints the report as JSON |
| `--anonymous` | `diagnose` | Leaves out the serial number, the GUID and the volume's name |
| `--home <folder>` | all | Where backups, work files and the library cache go |

## Signing in to Navidrome

The command line doesn't use the app's sign-in. It reads these environment variables, so that nothing secret ends up in the list of processes:

| Variable | Holds |
| -------- | ----- |
| `JACKET_NAVIDROME_USER`, `JACKET_NAVIDROME_PASSWORD` | User name and password |
| `JACKET_NAVIDROME_API_KEY` | An API key, instead of the two |

## Exit status

| Status | Meaning |
| ------ | ------- |
| 0 | Everything worked |
| 1 | It couldn't start, or stopped with the error it printed |
| 2 | `sync` ended early, or some songs failed. The iPod is in order. For `diagnose`: it found a problem |
