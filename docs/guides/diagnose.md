---
title: Check an iPod's health
icon: mdi:stethoscope
order: 6
createTime: 2026/12/29 12:00:00
permalink: /guides/diagnose/
---

An iPod classic has a real hard disk in it, and even the last model came out in 2009. Before you trust a second-hand one with your music, have a look at it. **Diagnostics** in the sidebar does that. It only reads, so you can use it on an iPod you haven't decided about yet, and without a library. It sends the iPod a request only when you open this page, never when you plug it in. There's one exception to reading only, and it belongs to the app rather than to this page: if an earlier sync by jacket was cut off right at its end, jacket finishes saving that database when you connect the iPod.

![Diagnostics of a worn iPod: problems first, each with what it means and where the value comes from](/images/diagnostics-light.png)

![Diagnostics of a worn iPod: problems first, each with what it means and where the value comes from](/images/diagnostics-dark.png)

## 1. Connect it

Plug the iPod into the Mac without a hub, and open **Diagnostics**. What needs attention is at the top. Below it is everything else, each value with its source.

There's no score. If jacket can't find something out, it says why.

Look at these first:

| Finding | What you want to see |
| ------- | -------------------- |
| Model and colour | What the seller said. jacket reads them from the order number or the end of the serial number, and says which |
| Speed | 480 Mbit/s. With 12, try another cable |
| Serial number | The same as on the back |
| Size | The size it was sold with. Anything else means that somebody replaced the disk, often with flash memory |
| Transfer errors | None |

For an iPod other than the classic, **Syncing with jacket** says whether that's experimental or not possible, and why. [Which iPods work](../reference/ipods.md) has the whole list. The page shows what it can read from any of them, but the limits and the steps below are made for the classic.

## 2. Read the disk

Press **Quick Test**. For about a minute, jacket reads samples from all over the music, past the Mac's memory, and draws how fast they came.

![The read speed over the disk, with a slow place and two unreadable files](/images/read-test-light.png)

![The read speed over the disk, with a slow place and two unreadable files](/images/read-test-dark.png)

A hard disk gets slower towards its end, so a gentle slope is normal. A column much shorter than its neighbours isn't. Gaps are free space or places the test skipped. A file the disk can't read is always a problem. If the iPod goes away or stops answering during the test, repeat the test with another cable and port before you decide anything.

The quick test can show that a disk is bad. Only **Full Test** shows that every song can be read. It takes as long as reading all the music takes; after a quick test, jacket tells you how long that is on your iPod.

You can cancel at any time, even if the disk hangs. While a test runs, jacket doesn't sync.

An iPod without music has nothing to read. Put some on it first.

## 3. Ask the disk itself

The disk counts its own faults. It doesn't pass them on over USB, but the iPod can show them.

1. Eject the iPod and unplug it. Switch off Hold.
2. Hold <kbd>Menu</kbd> and the centre button for about six seconds, until the Apple logo appears.
3. Let go of <kbd>Menu</kbd> at once and hold the centre button and <kbd>Previous</kbd> until the diagnostic screen appears. If the iPod starts normally, try again. It often takes a few attempts.
4. The first screen asks for **Manual Test** or **Auto Test**. Press <kbd>Menu</kbd> for **Manual Test**. Don't press <kbd>Previous</kbd> here, because it starts all tests one after the other. In the lists that follow, <kbd>Previous</kbd> and <kbd>Next</kbd> move up and down, the centre button opens an entry, and <kbd>Menu</kbd> goes back.
5. Open **IO**, then **HardDrive**, then **HDSMARTData**, and take a photo.
6. Hold <kbd>Menu</kbd> and the centre button to restart the iPod.

::: warning Leave HDRW and HDScan alone
**HDRW** is a write test. **HDScan** reads the whole disk, which Apple's manual for an older iPod puts at 30 to 50 minutes on a charger.
:::

In jacket, press **Read Them Off the iPod…** and type the numbers in.

| Value | What it says |
| ----- | ------------ |
| Reallocs | Bad sectors the disk has replaced. Up to 10, watch it. Above 10, or if it grew over a few days or more, plan to replace the disk |
| Pending Sectors | Sectors it had trouble reading. Run the full test to find the songs |
| Retracts, PowerOn Hours, Start/Stops | How much the iPod was used. jacket doesn't judge them, because nobody has published a limit |

That growth counts is jacket's own rule. The 10 is a rule of thumb of [MRG Studio](https://mrgstudio.com), who repair iPods. [Google's study of 2007](https://research.google/pubs/failure-trends-in-a-large-disk-drive-population/) found that a drive was 14 times as likely to fail within 60 days after its first reallocated sector, but those were large drives in servers.

jacket keeps the numbers with their date. Do it again in a few weeks: a number that grows says more than any single one.

Apple never published these steps for the classic. They come from Apple's manual for the fifth generation and from people who repair the classic, so a menu may look a little different on yours.

## 4. Time the battery

The iPod doesn't tell the Mac anything about its battery. Its diagnostic mode shows a voltage under **Power**, **A2DTests**, **Battery A2D**, but that only says how full the battery is.

So let it play:

1. Charge it for four hours.
2. Unplug it, set **Repeat** to **All**, start a long playlist and switch on Hold.
3. Note how many hours it plays, and enter them with **Test the Run Time…**

Apple promised up to 30 hours for the 80 GB model, 40 for the 160 GB model of 2007, and 36 for the 120 GB one and the 160 GB one of 2009.

## 5. Check the file system

jacket leaves this one to you, because the check can take the disk away from the Mac while it runs:

```shell
diskutil verifyVolume /Volumes/IPOD
```

It repairs nothing. **First Aid** in Disk Utility does repair, so copy what you need before you use that.

## Pass the report on

**Copy Report** and **Save Report…** leave out the serial number, the GUID and the volume's name, so you can post the report. Tick **Include serial number and GUID** if you want them in. Titles and artists of songs with a problem are always in it.

The [command line](../reference/commands.md) does the same:

```shell
jacket-cli diagnose /Volumes/IPOD --read-test quick --anonymous
```
