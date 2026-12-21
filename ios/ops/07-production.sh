#!/usr/bin/env bash
# Step 7 — put a tested build on the App Store. OWNER DECISION: run it only
# when the owner says "ship to production".
#   ios/ops/07-production.sh                 stage only: metadata, screenshots, build attached
#   ios/ops/07-production.sh --submit        stage + submit for App Review
#   ios/ops/07-production.sh --submit --version 1.0.1 --build 3
#   ios/ops/07-production.sh --submit --exclude-eu   (until the EU trader status is declared)
#   ios/ops/07-production.sh --submit --replace-in-review   (swap a version still waiting for review)
# Text comes from ios/AppStore/metadata.json, screenshots from ios/AppStore/screenshots/,
# "What's new" from the last release notes. Releases automatically after approval.
# RESULT: PRODUCTION_STAGED | SUBMITTED | ERROR
. "$(dirname "$0")/lib.sh"

need_asc
load_release "$@"
SUBMIT=(); for a in "$@"; do [ "$a" = --submit ] && SUBMIT=(--submit); done
for a in "$@"; do [ "$a" = --exclude-eu ] && SUBMIT+=(--exclude-eu); done
for a in "$@"; do [ "$a" = --replace-in-review ] && SUBMIT+=(--replace-in-review); done
cd "$REPO"

WN="$OUT/whats-new.txt"
if [ -f "$OUT/release-notes.md" ]; then
  sed -n '/^## Changes/,/^## Testers/p' "$OUT/release-notes.md" | grep '^- ' | head -c 3500 >"$WN" || true
fi
[ -s "$WN" ] || echo "Bug fixes and improvements." >"$WN"

LINKS="$OUT/links.env"; touch "$LINKS"
say "App Store: PiGo Mobile $RV (build $RB)${SUBMIT[*]:+ — submitting for review}"
ASC_OUT="$LINKS" node "$BIN/asc.mjs" production --version "$RV" --build "$RB" --whats-new "$WN" ${SUBMIT[@]+"${SUBMIT[@]}"} \
  | tee "$OUT/production.log" | grep -qE '^RESULT: (PRODUCTION_STAGED|SUBMITTED)' \
  || { cat "$OUT/production.log" >&2; die "production step failed — see ios/ops/out/production.log"; }
grep -E '^(==>|[A-Z_]+=)' "$OUT/production.log"
result "$(grep -oE '^RESULT: [A-Z_]+' "$OUT/production.log" | tail -1 | cut -d' ' -f2)"
