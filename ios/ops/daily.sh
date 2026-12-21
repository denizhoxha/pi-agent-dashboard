#!/usr/bin/env bash
# The whole daily run in one command.
#   ios/ops/daily.sh            fresh run: sync → assess → (PR → merge → release → TestFlight)
#   ios/ops/daily.sh --resume   after writing out/assessment.md for a YELLOW verdict
# Final line is one of:
#   RESULT: NOTHING_TO_DO      upstream had nothing new — done for today
#   RESULT: NEEDS_ASSESSMENT   YELLOW — review out/report.md, write out/assessment.md, rerun with --resume
#   RESULT: BLOCKED <url>      RED or BREAKING — draft PR opened, tell the owner, stop
#   RESULT: RELEASED <tag> <tester-link>   merged, released, on TestFlight — done for today
#   (Production / App Store is never automatic: the owner runs 07-production.sh --submit.)
#   RESULT: ERROR              a step failed — read the ERROR line above it
set -uo pipefail
REPO="$(git rev-parse --show-toplevel)" || { echo "RESULT: ERROR"; exit 1; }
if [ -z "${PI_OPS_STABLE:-}" ]; then   # run from a stable copy (steps switch branches)
  src="$(cd "$(dirname "$0")" && pwd)"; bin="${TMPDIR:-/tmp}/pi-mobile-ops/bin"
  rm -rf "$bin"; mkdir -p "$bin"; cp "$src"/*.sh "$src"/*.txt "$src"/*.mjs "$bin"/
  PI_OPS_STABLE=1 exec bash "$bin/daily.sh" "$@"
fi
export PI_OPS_STABLE=1
DIR="$(cd "$(dirname "$0")" && pwd)"
STATE="$REPO/ios/ops/out/state.env"

step() {  # run a step, echo its output, capture its RESULT word(s)
  local out; out="$(bash "$DIR/$1" "${@:2}" 2>&1 | tee /dev/stderr)"
  LAST="$(grep -E '^RESULT: ' <<<"$out" | tail -1 | cut -d' ' -f2-)"
  [ -n "$LAST" ] || LAST=ERROR
}
finish() { echo; echo "RESULT: $*"; exit 0; }
fail()   { echo; echo "RESULT: ERROR"; exit 1; }

if [ "${1:-}" != "--resume" ]; then
  step 01-sync.sh
  case "$LAST" in UP_TO_DATE) finish NOTHING_TO_DO ;; NEW_CHANGES) ;; *) fail ;; esac
  step 02-assess.sh
  case "$LAST" in
    GREEN|RED) ;;
    YELLOW) finish NEEDS_ASSESSMENT ;;
    *) fail ;;
  esac
fi

step 03-open-pr.sh
case "$LAST" in
  PR_READY) ;;
  PR_BLOCKED) . "$STATE"; finish "BLOCKED https://github.com/${PI_FORK:-denizhoxha/pi-agent-dashboard}/pull/$PR_NUMBER" ;;
  *) fail ;;
esac
step 04-merge.sh;   [ "$LAST" = MERGED ] || fail
step 05-release.sh
case "$LAST" in RELEASED*) TAG="${LAST#RELEASED }" ;; NOTHING_TO_RELEASE) finish NOTHING_TO_DO ;; *) fail ;; esac
[ "${PI_TESTFLIGHT:-1}" = 0 ] && finish "RELEASED $TAG (TestFlight skipped)"
step 06-testflight.sh; [ "$LAST" = TESTFLIGHT_READY ] || fail
LINK="$(grep -E '^TESTFLIGHT_PUBLIC_LINK=' "$REPO/ios/ops/out/links.env" | cut -d= -f2-)"
finish "RELEASED $TAG $LINK"
