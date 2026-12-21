# When a new session doesn't start

**New session here** asks the dashboard on your computer to start pi in that folder. PiGo Mobile opens the session page straight away and shows **Starting new session…** with a timer. As soon as pi is ready, the page turns into the session.

## Projects with a setup step

A project can declare a first-run setup in its pi settings (`.pi/settings.json` → `worktreeInit`): installing packages, building, indexing. pi doesn't run it by itself, and a project that needs it often can't start without it. For example, pi stops with `Cannot find module …` when `node_modules` is missing.

So before starting pi, PiGo Mobile asks the dashboard whether the folder still needs its setup:

- **Already set up, or no setup:** pi starts at once.
- **Never allowed:** the page shows the exact script with **Allow and run setup** or **Start without setup**. The dashboard remembers the approval, just like the web dashboard's Initialize button.
- **Needs to run:** the dashboard runs it on your computer, and the page shows its live output. The session starts as soon as the setup finishes. The setup has no time limit, because it's no longer part of pi's start.
- **Setup fails:** the page shows why, with the last output, and offers **Start session anyway**, **Try setup again** or **Back**. If you start anyway, the app does that for that folder from then on: it still tries the setup, and if it fails again it starts the session and tells you.

<img src="sessions/phone-setup-approve.png" width="260" alt="Set up the project first? with the setup script and Allow and run setup"> <img src="sessions/phone-setup-running.png" width="260" alt="Setting up the project, with live output">

## Why a start can fail

When pi starts, it has to connect back to the dashboard. If it doesn't connect within the dashboard's **+Session register timeout**, the dashboard stops it and reports a failure. The default is 30 seconds.

Common reasons: the project's setup hasn't run (see above), or pi is slow to load the project's extensions on a busy computer.

## What PiGo Mobile does

If the dashboard gives up, the session page shows why, including pi's last output, and offers:

<img src="sessions/phone-start-failed.png" width="300" alt="Couldn't start the session, with Try again with more time">

| Button | What it does |
|---|---|
| **Try again with more time (2 min)** | Raises the dashboard's wait to its maximum, 120 s, then starts again. Shown only when the dashboard waited less than that. |
| **Try again** | Starts again with the same settings. Setup work already done (for example, downloaded packages) usually carries over, so each try gets further. |
| **Back** | Returns to the list. |

If the dashboard never answers at all (for example, the connection dropped), PiGo Mobile stops waiting a little after the dashboard's own limit and says so.

## Changing the wait on the dashboard

On your computer, in pi-dashboard:

1. Open **Settings** → **Sessions** (1).
2. Under *Lifecycle & recovery*, set **+Session register timeout** (2) in milliseconds. The allowed range is 5000–120000, and the default is 30000.
3. Click **Save changes**. The new wait applies to the next session you start.

<img src="sessions/dash-start-timeout.png" width="720" alt="Settings ▸ Sessions ▸ +Session register timeout set to 120000">

> On *pi.gitrealm.com* this is set to **120000 ms (2 minutes)**. It was changed on 21 Dec 2026, before the app ran project setups as their own step.

## If it still doesn't start

If pi itself needs more than 2 minutes to connect, the start keeps failing however often you retry. Start pi once in that folder on the computer itself; its error message there shows what it's stuck on.
