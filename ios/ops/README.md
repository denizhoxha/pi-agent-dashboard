# PiGo: daily operator manual

This manual shows how to keep PiGo (`main`) up to date with upstream pi-dashboard without breaking the app, and how to ship a release afterwards. All of it runs from your Mac with the scripts in this folder.

## The branches

```mermaid
flowchart LR
  U["BlackBeltTechnology/pi-agent-dashboard<br/>develop (upstream)"] -- "01-sync.sh<br/>fast-forward only" --> D["fork: develop<br/>pure mirror, never commit"]
  D -- "02-assess.sh<br/>trial merge + tests" --> R{verdict}
  R -- "GREEN / YELLOW+SAFE" --> P["sync PR → main<br/>03-open-pr.sh + 04-merge.sh"]
  R -- "RED / YELLOW+BREAKING" --> X["draft PR<br/>owner decides"]
  P --> M["main = PiGo<br/>(default branch)"]
  M -- 05-release.sh --> T["GitHub release<br/>mobile-vX.Y.Z"]
```

| Branch | What it is | Who writes to it |
|---|---|---|
| `main` | PiGo: upstream plus `ios/`. The default branch. | Only PRs: sync PRs, release PRs, app feature PRs |
| `develop` | An exact copy of upstream `develop` | Only `01-sync.sh` (fast-forward). Never commit here. |
| `sync/upstream-<date>-<sha>` | One sync PR | `03-open-pr.sh` |
| `release/mobile-vX.Y.Z` | One version-bump PR | `05-release.sh` |

Upstream has no `ios/` folder, so a sync never touches app code. The only risk is that the **server protocol** the app talks to changes. Catching that is the job of the assessment.

## One-time setup

1. Use the clone at `~/Documents/workspace/pi-dashboard-ios-build`. The scripts work from any clone of the fork.
2. Install the tools: Xcode, plus `brew install xcodegen gh jq`.
3. Log in: `gh auth login`. You need push rights to `denizhoxha/pi-agent-dashboard`.
4. In Xcode, open Settings, then Accounts, and sign in with the Apple account of team `986M64XB5H`. Releases upload to TestFlight with it.
5. At least one iPhone simulator must be installed. To choose one, set `PI_SIM="iPhone 18 Pro"`.

The scripts add the `upstream` git remote on their own.

## The daily run (one command)

```bash
cd ~/Documents/workspace/pi-dashboard-ios-build && git checkout main && ios/ops/daily.sh
```

The last line it prints tells you what to do:

| Last line | Meaning | What to do |
|---|---|---|
| `RESULT: NOTHING_TO_DO` | Upstream has nothing new, or nothing new to release | Done for today |
| `RESULT: RELEASED mobile-vX.Y.Z` | Synced, merged and released | Done for today |
| `RESULT: NEEDS_ASSESSMENT` | YELLOW: upstream changed a contract file | Review it (next section), then run `ios/ops/daily.sh --resume` |
| `RESULT: BLOCKED <pr-url>` | RED, or you judged it BREAKING | Stop. A draft PR shows why. The app must be fixed first (see "When it is RED"). |
| `RESULT: ERROR` | A step failed | Read the `ERROR:` line above it and use the troubleshooting table |

## The verdicts

`02-assess.sh` writes `ios/ops/out/report.md` and gives one of three verdicts:

| Verdict | Rule (checked by the script) |
|---|---|
| **GREEN** | No contract file changed, the trial merge is clean and all app unit tests pass on the merged tree |
| **YELLOW** | One or more files in `contract-paths.txt` changed. Nothing is known to be broken, but someone has to read the diff. |
| **RED** | Any of these: a message type or `/api/...` path the app uses is gone from upstream; a contract file was deleted or renamed; upstream changed `ios/`; the merge conflicts; the app tests fail |

The "contract tokens" are taken from the Swift code on every run. Every `snake_case` string in `ios/PiDashboard/Core` and every `"/api/..."` path counts. New app features are therefore covered without editing anything.

## Reviewing a YELLOW

1. Open `ios/ops/out/report.md`. The full diff is in `ios/ops/out/contract.diff`, and the token list is in `ios/ops/out/tokens.txt`.
2. For each diff hunk, ask these questions:
   - **Message type renamed or removed?** Look for a type the app uses (it is in `tokens.txt`). If one is renamed or removed, it is BREAKING.
   - **Field removed, renamed or retyped?** Check fields inside a message the app reads. To see whether the app reads a field, run `grep -rn '"fieldName"\|\.fieldName' ios/PiDashboard`. A field the app reads that disappears or changes type is BREAKING.
   - **New required field?** Check messages the app **sends** (`send_prompt`, `spawn_session`, `prompt_response`, `set_model`, …). A new required field there is BREAKING.
   - **Pairing or auth changed?** This covers `/api/pair/*`, `/api/ws-ticket`, bearer tokens and origin/host gates. If the app's request would now be rejected, it is BREAKING.
   - **Only additions?** New optional fields, new message types and new endpoints are SAFE.
   - **Only renames, comments or refactors** with the same wire format are SAFE.
3. Write `ios/ops/out/assessment.md`. Its **last line** must be exactly `DECISION: SAFE` or `DECISION: BREAKING`:

   ```markdown
   # Assessment
   - packages/shared/src/browser-protocol.ts: adds optional `costUsd` to stats_update → additive, app ignores it → safe
   - packages/server/src/routes/pairing-routes.ts: log message reworded → safe
   DECISION: SAFE
   ```
4. Run `ios/ops/daily.sh --resume`.
   - SAFE: it opens a ready PR, merges it and releases.
   - BREAKING: it opens a draft PR and stops with `BLOCKED`.

## When it is RED, or BLOCKED

Nothing is merged and `main` stays as it was. The draft PR, titled `chore(sync): … [RED]`, contains the report.

- **Conflicts**: GitHub shows them on the PR. Resolve them in a normal PR, or ask an engineer or AI coder.
- **Token gone, or BREAKING**: change the app in `ios/`. Use a normal feature PR into `main` to adapt it to the new protocol. Then run `ios/ops/daily.sh` again. The new run closes the old sync PR as superseded.
- **Tests fail**: read `ios/ops/out/test.log` and fix the cause in the same way.
- **Contract file renamed upstream**: update `ios/ops/contract-paths.txt` in a PR, then run again.

Never use force, edit `develop`, or squash a sync PR.

## Running steps one by one

Each script is safe to run on its own. Each ends with a `RESULT:` line, and they share state in `ios/ops/out/state.env`.

| Step | Command | Results |
|---|---|---|
| 1 | `ios/ops/01-sync.sh`: fast-forward the mirror and count the new commits | `NEW_CHANGES`, `UP_TO_DATE` |
| 2 | `ios/ops/02-assess.sh`: token check, contract diff, trial merge, tests | `GREEN`, `YELLOW`, `RED` |
| 3 | `ios/ops/03-open-pr.sh`: open the sync PR and close older ones | `PR_READY`, `PR_BLOCKED` |
| 4 | `ios/ops/04-merge.sh`: merge the ready PR with a **merge commit** | `MERGED` |
| 5 | `ios/ops/05-release.sh [patch\|minor\|major]`: bump, test, build, publish | `RELEASED <tag>`, `NOTHING_TO_RELEASE` |

Notes:
- **Why a merge commit and not squash:** squashing would drop upstream's history. Every later sync would then conflict on the same files.
- **Release versions:** a release bumps the patch number by default. The first release ships the current `MARKETING_VERSION` as it is.
- **What a release includes:** tag `mobile-vX.Y.Z`, notes (the upstream base and the latest desktop release), the asset `PiMobile-X.Y.Z-simulator.zip`, and a **TestFlight upload** of the same build. Testers' iPhones and iPads update from TestFlight once Apple finishes processing, usually in about 10 minutes. Set `PI_TESTFLIGHT=0` to skip the upload.
- **App feature releases:** to release app work without an upstream sync, run `ios/ops/05-release.sh minor` by itself.

## Troubleshooting

| `ERROR:` says | Fix |
|---|---|
| `working tree has uncommitted changes` | Run `git status`, then commit or discard the changes. The operator never stashes. |
| `origin/develop has commits that are not upstream` | Someone committed to the mirror. Restore it with `git push --force origin upstream/develop:develop`. This is an owner decision. |
| `verdict is YELLOW: write …assessment.md` | Do the review step above |
| `PR #N is blocked` | RED or BREAKING. See "When it is RED, or BLOCKED". |
| `PR #N is not mergeable` | `main` moved, or there are conflicts. Run `ios/ops/daily.sh` again from the start. |
| `tests failed` / `release build failed` | Read the log file it names in `ios/ops/out/` |
| `gh is not logged in` | Run `gh auth login` |
| `TestFlight upload failed` | Open `ios/ops/out/upload.log`. Usually Xcode is not signed in (Xcode, then Settings, then Accounts), or the build number was already used. |
| `no iPhone simulator installed` | Xcode, then Settings, then Components, then install an iOS simulator |

## Files

| File | Purpose |
|---|---|
| `daily.sh` | Runs steps 1 to 5 with the stop rules above |
| `01-sync.sh` … `05-release.sh` | The individual steps |
| `lib.sh` | Shared settings: fork, upstream, branch names, simulator, test runner |
| `contract-paths.txt` | Upstream files that define the app's protocol. A change in one makes the verdict YELLOW. |
| `QWEN_PROMPT.md` | Prompt that turns a local LLM into the daily operator |
| `out/` | Per-run output, git-ignored: `report.md`, `assessment.md`, `contract.diff`, `tokens.txt` and logs |
