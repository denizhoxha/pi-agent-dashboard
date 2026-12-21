#!/usr/bin/env bash
# Step 1 — refresh the develop mirror from upstream and record what is new.
# RESULT: NEW_CHANGES | UP_TO_DATE | ERROR
. "$(dirname "$0")/lib.sh"

need_tools
need_clean_tree
cd "$REPO"

say "Fetching upstream ${UPSTREAM_REPO}@${UPSTREAM_BRANCH}"
ensure_upstream_remote
UPSTREAM_SHA="$(git rev-parse "upstream/${UPSTREAM_BRANCH}")"

say "Fast-forwarding origin/${MIRROR_BRANCH} (mirror) to ${UPSTREAM_SHA:0:9}"
git merge-base --is-ancestor "origin/${MIRROR_BRANCH}" "$UPSTREAM_SHA" \
  || die "origin/${MIRROR_BRANCH} has commits that are not upstream — the mirror must stay pure. Fix by hand: git push --force origin upstream/${UPSTREAM_BRANCH}:${MIRROR_BRANCH}"
git push -q origin "${UPSTREAM_SHA}:refs/heads/${MIRROR_BRANCH}"

BASE_SHA="$(git merge-base "origin/${APP_BRANCH}" "$UPSTREAM_SHA")"
NEW_COUNT="$(git rev-list --count "origin/${APP_BRANCH}..${UPSTREAM_SHA}")"

rm -f "$REPORT" "$ASSESSMENT"
cat >"$STATE" <<EOF
UPSTREAM_SHA=$UPSTREAM_SHA
BASE_SHA=$BASE_SHA
NEW_COUNT=$NEW_COUNT
SYNC_DATE=$(date +%Y%m%d)
EOF

if [ "$NEW_COUNT" -eq 0 ]; then
  say "${APP_BRANCH} already contains upstream ${UPSTREAM_SHA:0:9}"
  result UP_TO_DATE
else
  say "$NEW_COUNT new upstream commit(s) since ${BASE_SHA:0:9}:"
  git log --oneline --no-decorate "${BASE_SHA}..${UPSTREAM_SHA}" | head -50
  result NEW_CHANGES
fi
