#!/bin/sh
# Regenerates Examples/popup-demo.mp4: the Popup drawing the three Example
# snapshots (memory-bar's search, archon-bar's Runs opening to their nodes
# and a send-back reply, usage-bar's meters and links).
#
# BarKitDemo plays the sequence in its own borderless window and captures
# that window as still frames (--capture-video); ffmpeg joins them into the
# video. The window appears on screen while it plays. Frames are captured
# about ten times a second, so the video is encoded at ten frames a second.
set -eu

cd "$(dirname "$0")/.."
FRAMES="${1:-/tmp/bar-kit-demo-frames}"
rm -rf "$FRAMES"
mkdir -p "$FRAMES"

swift run BarKitDemo --capture-video "$FRAMES"

ffmpeg -y -framerate 10 -i "$FRAMES/frame%04d.png" \
  -vf "scale=808:-2:flags=lanczos,fps=10,format=yuv420p" \
  -c:v libx264 -movflags +faststart \
  Examples/popup-demo.mp4

echo "Wrote Examples/popup-demo.mp4"
