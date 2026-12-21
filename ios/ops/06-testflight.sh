#!/usr/bin/env bash
# Step 6 — hand the released build to testers.
#   ios/ops/06-testflight.sh                       (uses the last 05-release.sh run)
#   ios/ops/06-testflight.sh --version 1.0.1 --build 3
# Waits for Apple to finish processing, sets "what to test", gives the build to
# the internal group (installs at once) and the external group (public link,
# after Apple's beta review), then adds the tester link to the GitHub release.
# Links are written to ios/ops/out/links.env.
# RESULT: TESTFLIGHT_READY | ERROR
. "$(dirname "$0")/lib.sh"

need_asc
load_release "$@"
cd "$REPO"

NOTES="$OUT/whats-new.txt"
if [ -f "$OUT/release-notes.md" ]; then
  sed -n '/^## Changes/,$p' "$OUT/release-notes.md" | tail -n +2 | head -c 3500 >"$NOTES"
fi
[ -s "$NOTES" ] || echo "PiGo Mobile $RV (build $RB)" >"$NOTES"

LINKS="$OUT/links.env"; : >"$LINKS"
say "TestFlight for PiGo Mobile $RV (build $RB)"
ASC_OUT="$LINKS" node "$BIN/asc.mjs" testflight --version "$RV" --build "$RB" --notes "$NOTES" \
  | tee "$OUT/testflight.log" | grep -q '^RESULT: TESTFLIGHT_READY' \
  || { cat "$OUT/testflight.log" >&2; die "TestFlight step failed — see ios/ops/out/testflight.log"; }
grep -E '^(==>|[A-Z_]+=)' "$OUT/testflight.log"
# shellcheck disable=SC1090
sed 's/^\([A-Z_]*\)=\(.*\)$/\1="\2"/' "$LINKS" >"$WORK/links.sh"   # bash 3.2 cannot source <(…)
. "$WORK/links.sh"

if [ -n "${RELEASE_TAG:-}" ] && gh release view "$RELEASE_TAG" --repo "$FORK" >/dev/null 2>&1; then
  say "Adding tester links to GitHub release $RELEASE_TAG"
  gh release view "$RELEASE_TAG" --repo "$FORK" --json body -q .body \
    | sed '/^## Testers/,$d' >"$OUT/release-body.md"
  {
    echo "## Testers"
    echo "- Public TestFlight link: ${TESTFLIGHT_PUBLIC_LINK}"
    echo "- Beta review: ${BETA_REVIEW}"
    echo "- Internal group (${INTERNAL_GROUP})"
  } >>"$OUT/release-body.md"
  gh release edit "$RELEASE_TAG" --repo "$FORK" --notes-file "$OUT/release-body.md" >/dev/null
fi

echo
echo "Share with testers: ${TESTFLIGHT_PUBLIC_LINK}"
result TESTFLIGHT_READY
