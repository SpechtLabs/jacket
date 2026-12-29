---
title: Commands
icon: mdi:console
order: 3
createTime: 2026/12/29 00:30:00
permalink: /reference/commands/
---

`jacket-cli <command> <volume> …`, where a volume is a mounted iPod such as `/Volumes/IPOD`, or a folder laid out like one.

| Command | Does | Changes the iPod |
| ------- | ---- | ---------------- |
| `ipods` | Shows the connected iPod | |
| `inspect <volume>` | Shows model, space, music and the last sync | |
| `verify <volume>` | Checks files, signature and whether jacket may write | |
| `backup <volume>` | Copies the databases to the Mac, or everything with `--everything` | |
| `backups <volume>` | Lists the backups of this iPod | |
| `plan <volume> <library>` | Shows what a sync would do | |
| `sync <volume> <library>` | Syncs | yes |
| `restore <volume> <backup>` | Puts the databases of a backup back | yes |
| `initialize <volume> <name>` | Sets up an iPod classic without any music | yes |
| `eject <volume>` | Ejects it | |

## Options

| Option | For | Meaning |
| ------ | --- | ------- |
| `--only <path>` | `plan`, `sync` | A file or folder inside the library. Can be repeated. Without it, everything is selected |
| `--aac <kbit/s>` | `plan`, `sync` | Bit rate for Opus and Vorbis, 96 to 320. Default: 256 |
| `--start-fresh` | `plan`, `sync` | Also removes music that jacket didn't put there |
| `--no-artwork` | `sync` | Leaves covers out |
| `--experimental` | `sync` | Goes ahead on a model that jacket was never tried on. Only needed for the first sync |
| `--no-read-back` | `sync` | Doesn't read copied files back to compare them. Faster |
| `--everything` | `backup` | Copies the whole disk |
| `--home <folder>` | all | Where backups, work files and the library cache go |

## Exit status

| Status | Meaning |
| ------ | ------- |
| 0 | Everything worked |
| 1 | It couldn't start, or stopped with the error it printed |
| 2 | `sync` ended early, or some songs failed. The iPod is in order |
