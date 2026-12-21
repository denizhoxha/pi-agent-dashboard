#!/usr/bin/env bash
# Step 5 — cut a Pi Mobile release from main.
#   ios/ops/05-release.sh [patch|minor|major]   (default: patch)
# Bumps MARKETING_VERSION + build number in ios/project.yml via a PR, runs the
# tests, builds a simulator .app, then publishes GitHub release mobile-vX.Y.Z.
# The very first release ships the current version without a bump.
# RESULT: RELEASED <tag> | NOTHING_TO_RELEASE | ERROR
. "$(dirname "$0")/lib.sh"

BUMP="${1:-patch}"
case "$BUMP" in patch|minor|major) ;; *) die "usage: 05-release.sh [patch|minor|major]" ;; esac
need_tools
need_clean_tree
cd "$REPO"
git fetch -q --tags --prune origin
git checkout -q "$APP_BRANCH"
git pull -q --ff-only origin "$APP_BRANCH"

LAST_TAG="$(git tag -l "${TAG_PREFIX}*" --sort=-v:refname | head -1)"
if [ -n "$LAST_TAG" ] && [ "$(git rev-list --count "${LAST_TAG}..HEAD")" -eq 0 ]; then
  say "Nothing new on ${APP_BRANCH} since $LAST_TAG"; result NOTHING_TO_RELEASE; exit 0
fi

YML="ios/project.yml"
CUR="$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' "$YML" | head -1)"
BUILD="$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([0-9]+)"?.*/\1/p' "$YML" | head -1)"
[ -n "$CUR" ] && [ -n "$BUILD" ] || die "cannot read versions from $YML"
if [ -z "$LAST_TAG" ]; then
  VER="$CUR"; NEW_BUILD="$BUILD"
else
  IFS=. read -r MA MI PA <<<"$CUR"
  case "$BUMP" in
    major) VER="$((MA+1)).0.0" ;; minor) VER="$MA.$((MI+1)).0" ;; patch) VER="$MA.$MI.$((PA+1))" ;;
  esac
  NEW_BUILD="$((BUILD+1))"
fi
TAG="${TAG_PREFIX}${VER}"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists"
say "Releasing Pi Mobile $VER (build $NEW_BUILD) — previous: ${LAST_TAG:-none}"

if [ "$VER" != "$CUR" ]; then
  RB="release/${TAG}"
  git checkout -q -B "$RB"
  sed -i '' -E "s/^( *MARKETING_VERSION: *)\"?[0-9.]+\"?/\1\"$VER\"/; s/^( *CURRENT_PROJECT_VERSION: *)\"?[0-9]+\"?/\1\"$NEW_BUILD\"/" "$YML"
  git diff --quiet -- "$YML" && die "version bump did not change $YML"
fi

say "Running unit tests"
abandon() { git checkout -q -- "$YML"; git checkout -q "$APP_BRANCH"; die "$1"; }
run_ios_tests "$REPO" "$OUT/release-test.log" || abandon "tests failed — see ios/ops/out/release-test.log"

say "Building simulator app (Release)"
( cd ios && xcodebuild build -project PiDashboard.xcodeproj -scheme PiDashboard \
    -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK/DerivedData-release" CODE_SIGNING_ALLOWED=NO ) >"$OUT/release-build.log" 2>&1 \
  || abandon "release build failed — see ios/ops/out/release-build.log"
APP="$(ls -d "$WORK"/DerivedData-release/Build/Products/Release-iphonesimulator/*.app | head -1)"
ZIP="$OUT/PiMobile-${VER}-simulator.zip"
rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$VER" != "$CUR" ]; then
  say "Merging version bump via PR"
  git add "$YML"
  git commit -q -m "chore(release): Pi Mobile ${VER} (build ${NEW_BUILD})" \
    -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
  git push -q --force -u origin "$RB"
  printf 'Bump Pi Mobile to %s (build %s). Opened by ios/ops/05-release.sh.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n' "$VER" "$NEW_BUILD" >"$OUT/release-pr.md"
  gh pr create --repo "$FORK" --base "$APP_BRANCH" --head "$RB" \
    --title "chore(release): Pi Mobile ${VER}" --body-file "$OUT/release-pr.md" >/dev/null
  gh pr merge "$RB" --repo "$FORK" --squash --delete-branch >/dev/null
  git checkout -q "$APP_BRANCH"
  git pull -q --ff-only origin "$APP_BRANCH"
  git branch -q -D "$RB" 2>/dev/null || true
fi

UP_BASE="$(git merge-base HEAD "upstream/${UPSTREAM_BRANCH}" 2>/dev/null || echo unknown)"
DESKTOP="$(gh release list --repo "$UPSTREAM_REPO" -L 1 --json tagName -q '.[0].tagName' 2>/dev/null || echo unknown)"
NOTES="$OUT/release-notes.md"
{
  echo "**Pi Mobile ${VER}** (build ${NEW_BUILD}) — iPhone & iPad companion for [pi-dashboard](https://github.com/${UPSTREAM_REPO})."
  echo
  echo "- Built on upstream \`${UPSTREAM_BRANCH}\` ${UP_BASE:0:9}"
  echo "- Tested against desktop release: [${DESKTOP}](https://github.com/${UPSTREAM_REPO}/releases/tag/${DESKTOP})"
  echo "- Asset: \`PiMobile-${VER}-simulator.zip\` — drag the .app onto a running iOS Simulator."
  echo "  Device / TestFlight builds need the paid Apple Developer Program."
  echo
  echo "## Changes"
  if [ -n "$LAST_TAG" ]; then
    git log --first-parent --no-decorate --format='- %s' "${LAST_TAG}..HEAD"
  else
    echo "- First release."
  fi
} >"$NOTES"

say "Publishing GitHub release $TAG"
gh release create "$TAG" "$ZIP" --repo "$FORK" --target "$(git rev-parse HEAD)" \
  --title "Pi Mobile ${VER}" --notes-file "$NOTES" --latest >/dev/null
git fetch -q --tags origin
say "https://github.com/$FORK/releases/tag/$TAG"
result "RELEASED $TAG"
