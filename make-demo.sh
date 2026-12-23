#!/bin/zsh
# make-demo.sh <new folder>   Made-up data for all five archives. Then: Archiver --demo <folder>
set -e -o pipefail
[[ -n "$1" && ! -e "$1" ]] || { echo "Usage: make-demo.sh <new folder>"; exit 1; }
mkdir -p "$1/messages" "$1/voicemail" "$1/notes"
OUT="$(cd "$1" && pwd)"
cd "$(dirname "$0")"
swift build
BIN=$(swift build --show-bin-path)
"$BIN/make-messages" "$OUT/messages/home" demo-trends
"$BIN/make-voicemail" "$OUT/voicemail/home"
"$BIN/make-notes" "$OUT/notes/home" demo
"$BIN/make-contacts" "$OUT/contacts"
"$BIN/make-calendar" "$OUT/calendar"
echo "Made-up data is in $OUT"
