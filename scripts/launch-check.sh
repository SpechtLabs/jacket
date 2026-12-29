#!/bin/sh
# Opens every scene of the demo, every page and the settings window, and the page of every kind of iPod, and fails if the app doesn't live through it.
# Windows stay outside the screen, the focus stays where it is, and a crash shows no dialog.
# Usage: scripts/launch-check.sh [jacket.app | program]   (default: builds the release version)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
target=${1:-}
if [ -z "$target" ]; then
    swift build --package-path "$here" -c release --product jacket
    target=$(swift build --package-path "$here" -c release --product jacket --show-bin-path)/jacket
fi
[ -d "$target" ] && target="$target/Contents/MacOS/jacket"
failed=0
for scene in $("$target" --scenes); do
    for look in light dark; do
        if out=$("$target" --demo "$scene" --check --appearance "$look" 2>&1); then
            echo "ok    $scene, $look"
        else
            echo "FAIL  $scene, $look: exit $?"
            echo "$out" | tail -5
            failed=1
        fi
    done
done
for ipod in $("$target" --ipods); do
    if out=$("$target" --demo --ipod "$ipod" --check 2>&1); then
        echo "ok    iPod $ipod"
    else
        echo "FAIL  iPod $ipod: exit $?"
        echo "$out" | tail -5
        failed=1
    fi
done
exit $failed
