#!/bin/sh
# Opens every scene of the demo, every page and the settings window, and the page of every kind of iPod, and fails if the app doesn't live through it.
# Windows stay outside the screen, the focus stays where it is, and a crash shows no dialog.
# Usage: scripts/launch-check.sh [--quick] [jacket.app | program]   (default: builds the release version)
#   --quick   each scene once, light and dark in turn, for GitHub's slow Macs. Every iPod is opened once either way
#   JOBS=4    how many run side by side
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)

# One launch, started by xargs below. Stopped after three minutes, because macOS has no timeout command.
if [ "${1:-}" = --one ]; then
    target=$2 scene=$3 look=$4 ipod=${5:-}
    name="$scene, $look${ipod:+, iPod $ipod}"
    if out=$(perl -e 'alarm 180; exec @ARGV or die' "$target" --demo "$scene" --check --appearance "$look" ${ipod:+--ipod "$ipod"} 2>&1); then
        echo "ok    $name"
        exit 0
    else
        code=$?
        printf 'FAIL  %s: exit %s%s\n%s\n' "$name" "$code" "$([ $code = 142 ] && echo ', it hung')" "$(echo "$out" | tail -5)"
        exit 1
    fi
fi

quick=
[ "${1:-}" = --quick ] && { quick=1; shift; }
target=${1:-}
if [ -z "$target" ]; then
    swift build --package-path "$here" -c release --product jacket
    target=$(swift build --package-path "$here" -c release --product jacket --show-bin-path)/jacket
fi
[ -d "$target" ] && target="$target/Contents/MacOS/jacket"

scenes=$("$target" --scenes)
ipods=$("$target" --ipods)
next=light
{
    for scene in $scenes; do
        if [ -n "$quick" ]; then
            echo "$scene $next"
            [ $next = light ] && next=dark || next=light
        else
            echo "$scene light"
            echo "$scene dark"
        fi
    done
    for ipod in $ipods; do echo "selection light $ipod"; done
} | xargs -P "${JOBS:-4}" -L 1 "$0" --one "$target"   # fails if any launch did
