#!/bin/zsh
# Builds once, then runs the groups of tests side by side. Stops if the build fails, so old code is never tested.
cd "$(dirname "$0")"
OUT=$(swift build --build-tests 2>&1) || { echo "$OUT" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E "error: " | sort -u; echo "Build failed."; exit 1; }
LOGS=$(mktemp -d); GROUPS_=(Messages Voicemail Contacts Notes Calendar)
for T in ${^GROUPS_}CoreTests ArchiverBaseTests InsightsCoreTests; do (swift test --skip-build --filter "^$T\\." > "$LOGS/$T" 2>&1; echo $? > "$LOGS/$T.code") & done
wait
BAD=0
for T in ${^GROUPS_}CoreTests ArchiverBaseTests InsightsCoreTests; do
  if [[ $(<"$LOGS/$T.code") == 0 ]]; then echo "ok      $T: $(grep -oE 'Executed [1-9][0-9]* tests|Test run with [1-9][0-9]* tests' "$LOGS/$T" | tail -1)"
  else BAD=1; echo "FAILED  $T"; grep -E "error:|✘" "$LOGS/$T" | head -20; fi
done
rm -rf "$LOGS"; exit $BAD
