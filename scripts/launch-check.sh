#!/bin/sh
# Opens every scene of the demo, every page and the settings window, and the page of every kind of iPod, and fails if the app doesn't live through it.
# Windows stay outside the screen, the focus stays where it is, and a crash shows no dialog.
# Usage: scripts/launch-check.sh [--quick] [jacket.app | program]   (default: builds the release version)
#   --quick   each scene once, light and dark in turn, and only a few iPods, for GitHub's slow Macs
#   JOBS=4    how many run side by side
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)

# One launch, started by xargs below. Stopped after three minutes, because macOS has no timeout command.
if [ "${1:-}" = --one ]; then
    target=$2 look=$3
    shift 3
    # Dark runs show scroll bars all the time, as Macs with a mouse do. They take width away, and that has crashed the app.
    bars=WhenScrolling; [ "$look" = dark ] && bars=Always
    if out=$(perl -e 'alarm 180; exec @ARGV or die' "$target" --demo "$@" --check --appearance "$look" -AppleShowScrollBars $bars 2>&1); then
        echo "ok    $*, $look"
        exit 0
    else
        code=$?
        printf 'FAIL  %s, %s: exit %s%s\n%s\n' "$*" "$look" "$code" "$([ $code = 142 ] && echo ', it hung')" "$(echo "$out" | tail -70)"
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
[ -n "$quick" ] && ipods="third nano4 nano7 shuffle4"
next=light
{
    for scene in $scenes; do
        if [ -n "$quick" ]; then
            echo "$next $scene"
            [ $next = light ] && next=dark || next=light
        else
            echo "light $scene"
            echo "dark $scene"
        fi
    done
    for ipod in $ipods; do
        echo "$next selection --ipod $ipod"
        [ $next = light ] && next=dark || next=light
    done
} | xargs -P "${JOBS:-4}" -L 1 "$0" --one "$target"   # fails if any launch did
