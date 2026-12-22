#!/bin/bash
# Makes the App Store slides, 2560x1600, in every language of slides.json: the debug app, in that language, in five
# states, each under a headline. The restored photo shown must be the recommended model's own output.
# usage: make.sh <app> <original> <its restoration> <folder of photos> <output folder>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
binary=$1/Contents/MacOS/OpenRestore original=$2 restored=$3 folder=$4 out=$5
# The app is sandboxed: what it reads and writes here has to be in its own temporary folder.
tmp=$HOME/Library/Containers/org.leogaudin.openrestore/Data/tmp work=$tmp/slides
mkdir -p "$work/Family album" "$out"
cp "$original" "$work/family-portrait.jpg"
cp "$restored" "$work/restored.png"
cp "$folder"/* "$work/Family album/"

shot() {
    local name=$1; shift
    "$binary" -debugPhoto "$work/family-portrait.jpg" -debugSize 1280x800 -debugActive YES -debugSnapshot "slides/$name" "$@" >/dev/null 2>&1 &
    local app=$! waited=0
    while kill -0 $app 2>/dev/null && [ $((waited += 1)) -lt 60 ]; do sleep 1; done
    kill $app 2>/dev/null && { echo "$name took too long" >&2; exit 1; }
    [ -f "$work/$name.png" ]
}
for language in $(python3 -c 'import json, sys; print(*json.load(open(sys.argv[1])))' "$here/slides.json"); do
    mkdir -p "$work/$language"
    in=(-AppleLanguages "($language)")
    shot "$language/1" "${in[@]}" -debugStage review -debugResult "$work/restored.png" -appearance dark
    shot "$language/2" "${in[@]}" -debugStage review -debugResult "$work/restored.png" -debugZoom 2.6 -appearance dark
    shot "$language/3" "${in[@]}" -debugStage selecting -appearance dark
    shot "$language/4" "${in[@]}" -debugFolder "$work/Family album" -debugDestination "/Users/you/Pictures/Family album" -debugRunning YES -appearance dark
    shot "$language/5" "${in[@]}" -debugStage prepare -appearance light
done

swiftc -O "$here/compose.swift" -o "$work/compose"
python3 - "$here/slides.json" "$work" "$out" <<'PY'
import json, pathlib, subprocess, sys
slides, work, out = json.load(open(sys.argv[1])), sys.argv[2], pathlib.Path(sys.argv[3])
for language, headlines in slides.items():
    (out / language).mkdir(exist_ok=True)
    for number, headline in enumerate(headlines, 1):
        subprocess.run([f"{work}/compose", f"{work}/{language}/{number}.png", str(out / language / f"{number:02}.png"), headline], check=True)
PY
rm -r "$work"
