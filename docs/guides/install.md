---
title: Install jacket
icon: mdi:download
order: 1
createTime: 2026/12/29 00:30:00
permalink: /guides/install/
---

jacket runs on macOS 26 and newer, on Apple silicon and Intel.

## With Homebrew

```shell
brew install --cask spechtlabs/tap/jacket
```

`brew upgrade --cask jacket` brings the next version, and `brew uninstall --cask jacket` removes the app. The backups of your iPod stay where they are, unless you add `--zap`, which moves them to the bin.

## From the disk image

1. Download **jacket.dmg** from the [newest release](https://github.com/SpechtLabs/jacket/releases/latest).
2. Open it and drag **jacket** to **Applications**.
3. Open jacket.

### If macOS refuses to open it

A release that Apple hasn't notarized is stopped with a message that it can't be checked for malware. The release notes say if that's the case. To allow it:

1. Click **Done** in the message.
2. Open **System Settings > Privacy & Security** and scroll to **Security**.
3. Next to the line about jacket, click **Open Anyway**.

You do that once per version. Before that, you can check that the file really comes from this repository's build:

```shell
gh attestation verify ~/Downloads/jacket.dmg --repo SpechtLabs/jacket
```

## From source

You need Xcode 27.

```shell
git clone https://github.com/SpechtLabs/jacket.git && cd jacket
scripts/package.sh
open dist/jacket-0.0.0.dmg
```

An app you built yourself opens without a question.

## What macOS asks

The first time jacket opens the iPod or a library on a network drive, macOS asks whether it may. Without access to removable volumes jacket can't see the iPod. You can change the answer in **System Settings > Privacy & Security > Files & Folders**.

## Update and remove

If you didn't use Homebrew, replace the app with the new one to update. To remove it, move it to the bin, and with it `~/Library/Application Support/jacket`, which holds the backups of your iPod. The iPod keeps playing without jacket.
