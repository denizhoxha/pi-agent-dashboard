#!/usr/bin/env bash
# Step 2 — decide whether the new upstream commits can break PiGo Mobile.
# Writes ios/ops/out/report.md and sets VERDICT in state.env.
# RESULT: GREEN | YELLOW | RED | UP_TO_DATE | ERROR
#   GREEN  — no contract file changed, merge is clean, app tests pass
#   YELLOW — contract files changed; a reviewer must write assessment.md
#   RED    — something the app uses vanished, merge conflicts, or tests fail
. "$(dirname "$0")/lib.sh"

need_tools
load_state
cd "$REPO"
if [ "$NEW_COUNT" -eq 0 ]; then result UP_TO_DATE; exit 0; fi

PROD=(packages/shared/src packages/server/src packages/extension/src
      ':(exclude)**/__tests__/**' ':(exclude)*.md' ':(exclude)*.test.ts')
red=(); yellow=(); info=()

# 1) Every message type + REST path the app uses, read from the Swift code.
say "Collecting the app's contract tokens from ios/"
TOKENS="$OUT/tokens.txt"; PATTERNS="$WORK/patterns.txt"
{ grep -rhoE '"[a-z]+(_[a-z]+)+"' ios/PiDashboard/Core | tr -d '"'
  grep -rhoE '"/api/[A-Za-z0-9/_-]+' ios/PiDashboard | tr -d '"'
} | sort -u >"$TOKENS"
: >"$PATTERNS"
while read -r t; do
  case "$t" in
    /api/*) echo "$t" ;;
    *) printf '"%s"\n' "$t"; printf "'%s'\n" "$t" ;;
  esac
done <"$TOKENS" >>"$PATTERNS"

count_at() { git grep -ohF -f "$PATTERNS" "$1" -- "${PROD[@]}" | tr -d "\"'" | sort | uniq -c; }
count_at "$BASE_SHA"     >"$WORK/base.cnt"     || true
count_at "$UPSTREAM_SHA" >"$WORK/head.cnt"     || true
removed=(); shrunk=()
while read -r t; do
  b="$(awk -v t="$t" '$2==t{print $1}' "$WORK/base.cnt")"; b="${b:-0}"
  h="$(awk -v t="$t" '$2==t{print $1}' "$WORK/head.cnt")"; h="${h:-0}"
  if [ "$b" -gt 0 ] && [ "$h" -eq 0 ]; then removed+=("$t")
  elif [ "$h" -lt "$b" ]; then shrunk+=("$t ($b→$h)"); fi
done <"$TOKENS"
[ ${#removed[@]} -eq 0 ] || red+=("upstream no longer mentions ${#removed[@]} token(s) the app uses: ${removed[*]}")
[ ${#shrunk[@]}  -eq 0 ] || info+=("fewer upstream references (usually a refactor; check only if the app misbehaves): ${shrunk[*]}")

# 2) Contract files touched by the new commits.
say "Diffing contract files"
CONTRACT=(); while read -r p; do
  case "$p" in ''|\#*) continue ;; esac; CONTRACT+=("$p")
done <"$BIN/contract-paths.txt"
for p in "${CONTRACT[@]}"; do
  git cat-file -e "$UPSTREAM_SHA:$p" 2>/dev/null \
    || red+=("contract file gone upstream: $p (renamed? update ios/ops/contract-paths.txt)")
done
CHANGED="$(git diff --name-only "$BASE_SHA" "$UPSTREAM_SHA" -- "${CONTRACT[@]}")"
git diff "$BASE_SHA" "$UPSTREAM_SHA" -- "${CONTRACT[@]}" >"$OUT/contract.diff"
[ -z "$CHANGED" ] || yellow+=("contract files changed: $(echo "$CHANGED" | tr '\n' ' ')")
IOS_TOUCHED="$(git diff --name-only "$BASE_SHA" "$UPSTREAM_SHA" -- ios)"
[ -z "$IOS_TOUCHED" ] || red+=("upstream modified ios/: $(echo "$IOS_TOUCHED" | tr '\n' ' ')")

# 2b) Bundled plugins' tool-call categories: the app keeps its own copy
#     (DashboardStore.bundledToolCategories), so any change needs a look.
plugin_cats() {
  git grep -h -A6 -e '"toolCallCategories"' -e '"displayCategory"' "$1" -- 'packages/*/package.json' 2>/dev/null || true
}
if [ "$(plugin_cats "$BASE_SHA")" != "$(plugin_cats "$UPSTREAM_SHA")" ]; then
  yellow+=("plugin tool-call categories changed in packages/*/package.json — update DashboardStore.bundledToolCategories in the app if a bundled plugin added/renamed one")
fi

# 3) Trial merge in a throw-away worktree + full app test run.
say "Trial merge of ${UPSTREAM_SHA:0:9} into origin/${APP_BRANCH}"
WT="$WORK/merge-wt"
git worktree remove --force "$WT" >/dev/null 2>&1 || rm -rf "$WT"
git worktree prune
git worktree add -q --detach "$WT" "origin/${APP_BRANCH}"
MERGE_OK=yes TESTS_OK=skipped
if ! git -C "$WT" -c user.name=pi-ops -c user.email=pi-ops@localhost \
     merge -q --no-ff --no-edit "$UPSTREAM_SHA" >"$OUT/merge.log" 2>&1; then
  MERGE_OK=no
  red+=("merge conflicts: $(git -C "$WT" diff --name-only --diff-filter=U | tr '\n' ' ')")
  git -C "$WT" merge --abort || true
else
  say "Running the app's unit tests on the merged tree (takes a few minutes)"
  if run_ios_tests "$WT" "$OUT/test.log"; then TESTS_OK=yes
  else TESTS_OK=no; red+=("app tests failed — see ios/ops/out/test.log"); fi
fi
git worktree remove --force "$WT" >/dev/null 2>&1 || true

# 4) Verdict + report.
if   [ ${#red[@]}    -gt 0 ]; then VERDICT=RED
elif [ ${#yellow[@]} -gt 0 ]; then VERDICT=YELLOW
else VERDICT=GREEN; fi
sed -i '' '/^VERDICT=/d' "$STATE"; echo "VERDICT=$VERDICT" >>"$STATE"

LATEST_DESKTOP="$(gh release list --repo "$UPSTREAM_REPO" -L 1 --json tagName -q '.[0].tagName' 2>/dev/null || echo unknown)"
{
  echo "# Upstream sync assessment — $VERDICT"
  echo
  echo "| | |"; echo "|---|---|"
  echo "| Upstream | \`${UPSTREAM_REPO}@${UPSTREAM_BRANCH}\` ${UPSTREAM_SHA:0:9} |"
  echo "| Last synced base | ${BASE_SHA:0:9} |"
  echo "| New commits | $NEW_COUNT |"
  echo "| Latest desktop release | $LATEST_DESKTOP |"
  echo "| Trial merge clean | $MERGE_OK |"
  echo "| App tests on merged tree | $TESTS_OK |"
  echo "| Contract tokens checked | $(wc -l <"$TOKENS" | tr -d ' ') |"
  echo
  echo "## Blocking (RED)"; [ ${#red[@]} -eq 0 ] && echo "- none"
  for r in ${red[@]+"${red[@]}"}; do echo "- $r"; done
  echo
  echo "## Needs review (YELLOW)"; [ ${#yellow[@]} -eq 0 ] && echo "- none"
  for y in ${yellow[@]+"${yellow[@]}"}; do echo "- $y"; done
  echo
  echo "## Info (does not change the verdict)"; [ ${#info[@]} -eq 0 ] && echo "- none"
  for i in ${info[@]+"${info[@]}"}; do echo "- $i"; done
  echo
  echo "## New upstream commits"
  git log --no-decorate --format='- %h %s' "${BASE_SHA}..${UPSTREAM_SHA}" | head -100
  echo
  echo "## Contract diff ($(wc -l <"$OUT/contract.diff" | tr -d ' ') lines; full file: ios/ops/out/contract.diff)"
  if [ -s "$OUT/contract.diff" ]; then
    echo '```diff'; head -600 "$OUT/contract.diff"; echo '```'
  else echo "_no contract file changed_"; fi
} >"$REPORT"

say "Report: $REPORT"
result "$VERDICT"
