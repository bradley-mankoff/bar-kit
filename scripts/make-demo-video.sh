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
# Refuse to delete a folder this script did not make: the frames folder
# must be under the system temporary folder, and a folder that already
# exists there must carry this script's marker (written when the script
# creates it). Any other folder is left untouched and the script stops.
TEMP_ROOT="${TMPDIR:-/tmp}"
while [ "$TEMP_ROOT" != "/" ] && [ "${TEMP_ROOT%/}" != "$TEMP_ROOT" ]; do
  TEMP_ROOT="${TEMP_ROOT%/}"
done
case "$FRAMES" in
  */..|*/../*)
    echo "Refusing to delete '$FRAMES': its path must not contain a '..' component." >&2
    exit 1
    ;;
esac
if [ -L "$FRAMES" ]; then
  echo "Refusing to delete '$FRAMES': it is a symbolic link, not a folder this script made." >&2
  exit 1
fi
case "$FRAMES" in
  "$TEMP_ROOT"/*|/tmp/*|/private/tmp/*) ;;
  *)
    echo "Refusing to delete '$FRAMES': it is not under the system temporary folder." >&2
    exit 1
    ;;
esac
if [ -e "$FRAMES" ] && [ ! -f "$FRAMES/.bar-kit-demo-frames-marker" ]; then
  echo "Refusing to delete '$FRAMES': it does not carry this script's marker, so this script did not make it." >&2
  exit 1
fi
rm -rf "$FRAMES"
mkdir -p "$FRAMES"
: > "$FRAMES/.bar-kit-demo-frames-marker"

swift run BarKitDemo --capture-video "$FRAMES"

ffmpeg -y -framerate 10 -i "$FRAMES/frame%04d.png" \
  -vf "scale=808:-2:flags=lanczos,fps=10,format=yuv420p" \
  -c:v libx264 -movflags +faststart \
  Examples/popup-demo.mp4

echo "Wrote Examples/popup-demo.mp4"
