---
title: The iPod's database
icon: mdi:database
order: 2
createTime: 2026/12/29 00:30:00
permalink: /understanding/database/
---

Copying songs to an iPod isn't enough. It never looks at the files; it reads one database, `iTunesDB`, which holds each song's title, length, format and place on the disk. Covers have a second one with thumbnails in the exact pixel formats of the screen.

## The signature

Starting with the classic and the third nano in 2007, Apple protected that database with a checksum. Older iPods don't check one. It's calculated from the content and the iPod's own serial number, its FireWire GUID. If it's wrong, the iPod says it has no music.

People worked out the calculation long ago. jacket follows the steps from [libgpod](https://sourceforge.net/projects/gtkpod/), the library behind many Linux players, and writes the code anew in Swift.

## Why not simply use libgpod?

It's written in C, depends on GLib, and nobody has maintained it for years. jacket uses it as a referee instead: the tests let libgpod read what jacket wrote and the other way round, and compare about 45 fields per song, the playlists and the pixels of the covers. They do that for every model jacket writes to.

## What jacket keeps

The database holds more than jacket needs: play counts, ratings, playlists, smart playlists. Whatever jacket doesn't change is written back as it was. While the iPod was away from the Mac it collected plays, skips, ratings and On-The-Go playlists in separate files. jacket merges them into the database, since they'd be lost otherwise.

Those numbers stay on the iPod. jacket doesn't write them into your library, because it never writes there.

## A known gap

Databases that iTunes wrote around 2007 and 2008 have shorter song records, without room for album numbers. On the experimental models jacket lengthens those records before it changes anything. On the classic it doesn't yet, so songs that were already there could stand in the wrong order under Albums after a sync. This comes from reading the code; nobody has seen it on an iPod. A sync by a newer iTunes or the Finder writes longer records.
