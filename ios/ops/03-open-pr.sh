#!/usr/bin/env bash
# Step 3 — open the sync PR (upstream develop → main) with the report as body.
# GREEN, or YELLOW + assessment "DECISION: SAFE"  → ready PR      → RESULT: PR_READY
# RED,   or YELLOW + assessment "DECISION: BREAKING" → draft PR   → RESULT: PR_BLOCKED
# Older open sync PRs are closed as superseded.
. "$(dirname "$0")/lib.sh"

need_tools
need_clean_tree
load_state
cd "$REPO"
[ "$NEW_COUNT" -gt 0 ] || { result UP_TO_DATE; exit 0; }
[ -f "$REPORT" ] && [ -n "${VERDICT:-}" ] || die "no report — run 02-assess.sh first"

DECISION=""
if [ -f "$ASSESSMENT" ]; then
  DECISION="$(grep -oE '^DECISION: (SAFE|BREAKING)' "$ASSESSMENT" | head -1 | cut -d' ' -f2 || true)"
fi
case "$VERDICT" in
  GREEN)  READY=yes ;;
  RED)    READY=no ;;
  YELLOW)
    [ -n "$DECISION" ] || die "verdict is YELLOW: write $ASSESSMENT ending with 'DECISION: SAFE' or 'DECISION: BREAKING' first"
    [ "$DECISION" = SAFE ] && READY=yes || READY=no ;;
  *) die "unknown verdict '$VERDICT'" ;;
esac

BRANCH="${SYNC_PREFIX}${SYNC_DATE}-${UPSTREAM_SHA:0:9}"
say "Preparing $BRANCH"
START="$(git rev-parse --abbrev-ref HEAD)"
git checkout -q -B "$BRANCH" "origin/${APP_BRANCH}"
if ! git merge -q --no-ff -m "chore(sync): merge upstream ${UPSTREAM_BRANCH} ${UPSTREAM_SHA:0:9} into ${APP_BRANCH}" "$UPSTREAM_SHA"; then
  # Conflicts: push upstream's commit itself so GitHub shows the conflicts.
  git merge --abort
  git checkout -q -B "$BRANCH" "$UPSTREAM_SHA"
  READY=no
fi
git push -q --force -u origin "$BRANCH"
git checkout -q "$START" 2>/dev/null || git checkout -q "$APP_BRANCH"

say "Closing superseded sync PRs"
gh pr list --repo "$FORK" --state open --base "$APP_BRANCH" --json number,headRefName \
  -q ".[] | select(.headRefName|startswith(\"$SYNC_PREFIX\")) | select(.headRefName!=\"$BRANCH\") | .number" \
  | while read -r n; do gh pr close "$n" --repo "$FORK" --delete-branch -c "Superseded by $BRANCH." >/dev/null; done

BODY="$OUT/pr-body.md"
{
  head -c 50000 "$REPORT"; echo
  if [ -f "$ASSESSMENT" ]; then echo; echo "## Reviewer assessment"; head -c 10000 "$ASSESSMENT"; echo; fi
  echo; echo "_Opened by ios/ops/03-open-pr.sh. Merge with ios/ops/04-merge.sh (merge commit, never squash)._"
  echo; echo "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
} >"$BODY"

TITLE="chore(sync): upstream ${UPSTREAM_BRANCH} ${UPSTREAM_SHA:0:9} → ${APP_BRANCH} [$VERDICT${DECISION:+/$DECISION}]"
EXISTING="$(gh pr list --repo "$FORK" --state open --head "$BRANCH" --json number -q '.[0].number')"
if [ -n "$EXISTING" ]; then
  gh pr edit "$EXISTING" --repo "$FORK" --title "$TITLE" --body-file "$BODY" >/dev/null
  PR_NUMBER="$EXISTING"
else
  DRAFT=(); [ "$READY" = yes ] || DRAFT=(--draft)
  gh pr create --repo "$FORK" --base "$APP_BRANCH" --head "$BRANCH" \
    --title "$TITLE" --body-file "$BODY" ${DRAFT[@]+"${DRAFT[@]}"} >/dev/null
  PR_NUMBER="$(gh pr list --repo "$FORK" --state open --head "$BRANCH" --json number -q '.[0].number')"
fi
PR_URL="https://github.com/$FORK/pull/$PR_NUMBER"
sed -i '' '/^PR_NUMBER=/d;/^PR_READY=/d' "$STATE"
printf 'PR_NUMBER=%s\nPR_READY=%s\n' "$PR_NUMBER" "$READY" >>"$STATE"

say "PR: $PR_URL"
[ "$READY" = yes ] && result PR_READY || result PR_BLOCKED
