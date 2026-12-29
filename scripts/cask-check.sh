#!/usr/bin/env bash
# Installs a disk image with Homebrew the way people will, and removes it again.
#
#   scripts/cask-check.sh <version> <disk image>
#
# Made for GitHub's Macs: it puts jacket.app into /Applications, so it refuses
# to run anywhere else.
set -euo pipefail

[ "${GITHUB_ACTIONS:-}" = true ] || { echo "This installs into /Applications and only runs on GitHub's Macs." >&2; exit 1; }

cd "$(dirname "${BASH_SOURCE[0]}")/.."
version="$1"
dmg="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1

# Homebrew only takes casks from a tap, so this makes one that exists only here.
tap=jacket/check
brew tap-new --no-git "$tap"
casks="$(brew --repository "$tap")/Casks"
mkdir -p "$casks"

# The cask as a release writes it has to pass Homebrew's own style rules.
sha256="$(shasum -a 256 "$dmg" | cut -d' ' -f1)"
scripts/cask.sh "$version" "$sha256" > "$casks/jacket.rb"
cat "$casks/jacket.rb"
brew style "$casks/jacket.rb"

# The same one, with the disk image from here.
scripts/cask.sh "$version" "$sha256" "file://$dmg" > "$casks/jacket.rb"
brew install --cask "$tap/jacket"
[ "$(plutil -extract CFBundleShortVersionString raw /Applications/jacket.app/Contents/Info.plist)" = "$version" ]
codesign --verify --strict /Applications/jacket.app
brew uninstall --cask "$tap/jacket"
[ ! -e /Applications/jacket.app ]
brew untap "$tap"
echo "Homebrew installs and removes jacket $version."
