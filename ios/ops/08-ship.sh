#!/usr/bin/env bash
# Release and put it in front of everyone, stopping at the first failure:
#   05-release.sh [patch|minor|major] → 06-testflight.sh → 07-production.sh --submit --replace-in-review
#   ios/ops/08-ship.sh            (patch)
# Don't use the checkout or the simulators while this runs: the gate tests drive them.
# RESULT: SUBMITTED <tag> | ERROR
. "$(dirname "$0")/lib.sh"

run() {   # run a step, show it, require its RESULT word
  local want="$1"; shift
  local out; out="$(bash "$BIN/$1" "${@:2}" 2>&1 | tee /dev/stderr)"
  grep -qE "^RESULT: ${want}" <<<"$out" || die "$1 did not finish (wanted RESULT: ${want}) — nothing after it was run"
}

run RELEASED 05-release.sh "${1:-patch}"
. "$RELEASE_ENV"
run TESTFLIGHT_READY 06-testflight.sh
run SUBMITTED 07-production.sh --submit --replace-in-review --version "$RELEASE_VERSION" --build "$RELEASE_BUILD"
result "SUBMITTED $RELEASE_TAG"
