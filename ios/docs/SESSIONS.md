# When a new session doesn't start

**New session here** asks the dashboard on your computer to start pi in that folder. PiGo Mobile opens the session page straight away and shows **Starting new session…** with a timer. As soon as pi is ready, the page turns into the session.

## Why a start can fail

When pi starts, it has to connect back to the dashboard. If it doesn't connect within the dashboard's **+Session register timeout**, the dashboard stops it and reports a failure. The default is 30 seconds.

The usual reason is a project that **sets itself up on first start**. A project's pi settings (`.pi/settings.json` → `worktreeInit`) can run commands before pi connects, such as installing packages, building or indexing. The first time, that can take longer than 30 seconds.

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

> On *pi.gitrealm.com* this is set to **120000 ms (2 minutes)**. It was changed on 21 Dec 2026 so that projects with a first-run setup can start.

## If it still doesn't start

If a project needs more than 2 minutes before pi connects, the start keeps failing however often you retry. Ways out:

- Start the session once on the computer itself. A terminal there has no time limit; the setup runs to the end, and later starts are fast.
- Make the project's `worktreeInit` step faster, or move it out of pi start-up.
