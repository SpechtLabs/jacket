---
title: What a sync does
icon: mdi:shield-check
order: 1
createTime: 2026/12/29 00:30:00
permalink: /understanding/sync/
---

An iPod disk is slow, its cable is loose, and somebody will pull it out at the worst moment. jacket is built around that moment.

## The gate

The iPod refuses a database it doesn't like and then shows no music at all. So before the first change, jacket proves that it understands this very iPod. It reads the database, writes it again in memory with its own code, signs it, and compares. Every byte has to be the same. If one isn't, jacket doesn't write.

After that it copies the databases to the Mac and checks the copy.

## Songs first, the list last

The iPod only knows songs that are in its database. That gives a safe order:

1. Remove what has to go from the list, then the files.
2. Write new songs. Until the list mentions them, they're just files.
3. Write covers, jacket's own record, and the database at the very end.

Each database is written next to the old one, flushed to the disk, and then renamed over it. A rename either happens or doesn't, so there's never half a database.

This repeats every 25 songs or two minutes. If the cable comes out, the iPod has the state of the last round, and that state plays.

![A running sync, with the current song on the drawn iPod's screen](/images/syncing-light.png)

![A running sync, with the current song on the drawn iPod's screen](/images/syncing-dark.png)

```mermaid
flowchart TD
  A[Read and check the database] --> B{Same bytes?}
  B -- no --> X[Stop, nothing changed]
  B -- yes --> C[Back up to the Mac]
  C --> D[Copy up to 25 songs]
  D --> E[Covers, record, then the database]
  E --> F{More?}
  F -- yes --> D
  F -- no --> G[Done]
```

## No leftovers

jacket writes down the names of new files before it creates them. After an interruption it knows which files nobody mentions, and removes them.

## How this is tested

The tests build an iPod as a disk image and kill the program at each of the 93 steps of a sync, on both file systems that iPods use. Each time the disk is mounted again and has to hold a valid signature and every song its database mentions. The next sync has to end in the same state as one that nobody interrupted.

That's for the classic. The other models write the same way, apart from covers: the fifth-generation iPod and the second mini go through every step too, the rest through a sample.

A disk image isn't an iPod. It can't show how the drive behaves when it loses power with data in its own cache, and it can't play a song. That jacket works outside the tests has been shown on one real iPod so far, a 160 GB classic from September 2009.
