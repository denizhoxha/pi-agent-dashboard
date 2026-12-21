#!/usr/bin/env bash
# Step 4 — merge a ready sync PR with a MERGE COMMIT (squash would lose
# upstream ancestry and make every later sync conflict).
# RESULT: MERGED | ERROR
. "$(dirname "$0")/lib.sh"

need_tools
need_clean_tree
load_state
cd "$REPO"
[ -n "${PR_NUMBER:-}" ] || die "no PR recorded — run 03-open-pr.sh first"
[ "${PR_READY:-no}" = yes ] || die "PR #$PR_NUMBER is blocked (RED or BREAKING) — a human must decide"

INFO="$(gh pr view "$PR_NUMBER" --repo "$FORK" --json state,isDraft,mergeable)"
[ "$(jq -r .state <<<"$INFO")" = OPEN ]    || die "PR #$PR_NUMBER is not open"
[ "$(jq -r .isDraft <<<"$INFO")" = false ] || die "PR #$PR_NUMBER is a draft"
for _ in 1 2 3 4 5 6; do   # GitHub computes mergeability lazily
  M="$(gh pr view "$PR_NUMBER" --repo "$FORK" --json mergeable -q .mergeable)"
  [ "$M" != UNKNOWN ] && break; sleep 5
done
[ "$M" = MERGEABLE ] || die "PR #$PR_NUMBER is not mergeable ($M)"

say "Merging PR #$PR_NUMBER (merge commit)"
gh pr merge "$PR_NUMBER" --repo "$FORK" --merge --delete-branch \
  --subject "chore(sync): upstream ${UPSTREAM_BRANCH} ${UPSTREAM_SHA:0:9} into ${APP_BRANCH} (#$PR_NUMBER)" >/dev/null

git checkout -q "$APP_BRANCH"
git pull -q --ff-only origin "$APP_BRANCH"
git merge-base --is-ancestor "$UPSTREAM_SHA" HEAD || die "merged, but ${APP_BRANCH} does not contain ${UPSTREAM_SHA:0:9}"
say "${APP_BRANCH} now contains upstream ${UPSTREAM_SHA:0:9}"
result MERGED
