#!/bin/bash
# End-to-end check of voice following, without a microphone or a human.
#
# Synthesises a reading of a small script with `say` — including a pause, an off-script
# aside and a repeated sentence — and runs it through the app's recogniser and aligner
# (`Eyeline --follow-audio`) at real-time pace. Prints the position over time and a
# summary. Needs the on-device speech model for en-US to be installed.
#
#   ./Scripts/voice-e2e.sh                 # voice Samantha, 175 words per minute
#   ./Scripts/voice-e2e.sh Daniel 190      # another voice and rate
#   FAST=1 ./Scripts/voice-e2e.sh          # as fast as the recogniser goes, no timing
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${EYELINE_APP:-$ROOT/build/Eyeline.app}"
VOICE="${1:-Samantha}"
RATE="${2:-175}"
WORK="$(mktemp -d -t eyeline-voice-e2e)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/script.md" <<'MD'
---
title: "Sourdough: the first loaf"
duration: ~2 min
---

**[Slide 1 — The starter]**

A sourdough starter is nothing more than flour and water left alone for a week. Wild
yeast moves in, the mixture begins to bubble, and after seven days it smells faintly of
green apples.

*[Hold up the jar]* Feed it every morning with equal parts flour and water, then wait
until it doubles in volume before you bake.

**[Slide 2 — Shaping]**

Shaping builds tension across the surface of the dough. Fold the edges into the centre,
turn the loaf over, and drag it gently towards you on an unfloured bench.

Now set the oven to `STEAM MODE` and preheat it to 250 degrees, because the crust needs
moisture during the first twenty minutes of the bake.

**[Screen: the oven camera]**

Watch the loaf rise through the glass. When the crust turns the colour of dark honey,
the bread is ready to come out and rest on a wire rack.
MD

# What the "speaker" actually says: the script, with a pause, an aside that is not in
# the script, and one sentence said twice.
cat > "$WORK/spoken.txt" <<'TXT'
A sourdough starter is nothing more than flour and water left alone for a week. Wild yeast moves in, the mixture begins to bubble, and after seven days it smells faintly of green apples.
[[slnc 2500]]
Feed it every morning with equal parts flour and water, then wait until it doubles in volume before you bake.
[[slnc 800]]
By the way, my grandmother kept hers in an old jam pot on the kitchen windowsill, and she talked to it every single evening. I honestly doubt that made any difference at all.
[[slnc 800]]
Shaping builds tension across the surface of the dough. Fold the edges into the centre, turn the loaf over.
[[slnc 600]]
Sorry, let me say that again.
Shaping builds tension across the surface of the dough. Fold the edges into the centre, turn the loaf over, and drag it gently towards you on an unfloured bench.
Now set the oven to steam mode and preheat it to two hundred and fifty degrees, because the crust needs moisture during the first twenty minutes of the bake.
[[slnc 1000]]
Watch the loaf rise through the glass. When the crust turns the colour of dark honey, the bread is ready to come out and rest on a wire rack.
TXT

echo "▸ Synthesising speech (voice $VOICE, $RATE wpm)"
say -v "$VOICE" -r "$RATE" -o "$WORK/spoken.aiff" -f "$WORK/spoken.txt"

echo "▸ Following"
"$APP/Contents/MacOS/Eyeline" --follow-audio "$WORK/spoken.aiff" "$WORK/script.md" ${FAST:+--fast}
