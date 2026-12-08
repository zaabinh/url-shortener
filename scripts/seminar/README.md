# PowerShell seminar demos

Use Windows PowerShell 5.1 or PowerShell 7 with Docker Desktop running Linux
containers, Git, and Compose 2.24.4+ (for the replay port overlay). Keep this
checkout as the controller so all presentation scripts remain available.

## Demo only at chapter boundaries

For the 30-page `Seminar_N1.pdf`, follow the Vietnamese
[slide runbook](../../docs/SEMINAR_SLIDE_RUNBOOK.md). Finish the theory first,
then run one chapter command after slides 13, 18, 23, and at the demo slide 24:

```powershell
.\demo 1
# Later, after finishing each next chapter: .\demo 2, .\demo 3, .\demo 4.
```

The root `demo.cmd` launcher accepts a chapter number and forwards options:
`.\demo -ListSteps` lists chapters, `.\demo 1 -ListSteps` previews a chapter,
and `.\demo 1 -ShowDiff` includes source diffs. `-NonInteractive` runs a rehearsal without presentation
pauses. Chapters 1-4 must run in order. Chapter 5 is conclusion/Q&A and executes
no demo. Resource/port options are the same as `run.ps1`.

## Replay the historical source

`run.ps1` checks out the selected `seminar/*` tag in `.seminar/source`, a separate
Git worktree. Your current branch/commit and existing source edits stay in place.
Open `.seminar/source` in your editor to show the actual code for each phase.
The controller scripts execute against that source, even when a historical tag
does not contain presentation scripts yet.

```powershell
# List available checkpoints without preparing source or running Docker.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -ListSteps

# Preview the checkout command and all presentation steps for phase 8.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 8 -ListSteps

# Prepare only the source; show the commit and source diff from phase 7.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 8 -SourceOnly -ShowDiff

# Switch to phase 8, then pause before running each demo step.
# Run phases 2-7 first, in order, for the manual-container prerequisites.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 8
```

Without `-Phase`, the runner asks you to select 0-11. Use `-Phase` with
`-NonInteractive`. `-ShowDiff` shows changes from the preceding checkpoint;
`-SourceOnly` stops before configuration copying, image builds or demo actions.
`-FromStep N` and `-NonInteractive` are forwarded to the chosen phase.

The runner prints the exact Git command, checkpoint commit and changed files.
Each step displays its purpose before the Enter prompt. `-ListSteps` also shows
the step's script. Executed external commands expand their arguments on a `PS> ...` line, followed by `[OUTPUT]`
and `[EXIT N]`. Output stays visible even when a test captures it for an
assertion. SQL input and HTTP request/response JSON are displayed too. A nonzero
exit stops the demo unless the lesson explicitly expects failure.
Commands omit unnecessary quotes and use paths relative to the current directory
where possible. Internal PowerShell launcher lines are hidden; the commands and
output from the actual demo remain visible. Arguments with spaces or PowerShell
metacharacters retain the quoting needed to copy the command safely.

Defaults are project `url-shortener-replay`, manual prefix `seminar-replay`,
HTTP port `18080`, manual backend port `18001`, and manual PostgreSQL port `15433`.
Override these with `-ProjectName`, `-Prefix`, `-HttpPort`, `-BackendPort`, and
`-DatabasePort`; keep them consistent between phases. Phase 0 uses local API
port 8000. The runner writes `.seminar/compose.replay.yaml` for phases 8-11 to
set the HTTP port without editing historical Compose files. Historical phase 8
uses its native three-service Compose file; later checkpoints include Redis.
Images/build cache remain shared between projects; containers/networks/volumes
use the selected project or prefix.

Before a real demo, the runner copies controller `backend/.env` into the replay
backend if it exists and the destination is missing. It does not print the file
contents. Configure local database access there for phase 0. Local Python commands
reuse the controller's `backend/.venv/Scripts/python.exe` while running the replay
source; phase 0 prints the matching API startup command for another terminal.

The runner refuses missing tags, an unrelated source directory, or uncommitted
changes in the replay worktree. Commit/stash replay edits before switching again.
It does not reset Docker data or rewrite tags. Stop the demo stack before moving
backward to an earlier architecture; existing volumes and running services retain
their state. Use the reset instructions below when you need a clean rehearsal.
Only one phase can prepare/use the replay source at a time. A second invocation
reports `Another replay is using this source`; wait for the first one to finish.
Read-only previews can still run. For independent rehearsals, use a separate clone
or controller worktree with different Docker project/prefix/ports.

## Run a phase against the current checkout

Calling an individual script directly keeps the existing behavior: it uses the
current source and does not switch Git checkpoints.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1
```

Bypass applies only to this child process, not machine policy. Every numbered step
prints its purpose and commands, waits for Enter, then runs. The next prompt is a presentation
break. Q stops before an action; Ctrl+C interrupts execution. Exiting does not
remove the stack. Redis outage checks restore Redis in `finally` on ordinary errors.

| Script | Purpose and prerequisites |
|---|---|
| run.ps1 | Select a historical source checkpoint and execute its demo with visible commands/output |
| present.ps1 | Group historical phases into the four end-of-chapter demos from Seminar_N1.pdf |
| 00-local.ps1 | Existing backend/.venv, configured local PostgreSQL; start the local API in another terminal before its final step |
| 00-reset.ps1 | Preview/reset seminar resources; see reset instructions below |
| 01-problem.ps1 | Python on PATH; create ignored .venv-empty with no packages |
| 02-concepts.ps1 | Alpine image and short-lived process lifecycle |
| 03-image.ps1 | Build backend, run without publishing a host port, stop/start |
| 04-ports.ps1 | Continue phase 3; replace backend with published port |
| 05-registry-db.ps1 | Pull PostgreSQL, mount init SQL, wait and inspect schema |
| 06-network.ps1 | Continue phases 4-5; Docker DNS and real API smoke tests |
| 07-volume.ps1 | Continue phase 6; delete disposable data, prove named-volume persistence, export backup |
| 08-compose.ps1 | Stop manual containers; run three application services with Redis disabled |
| 09-redis.ps1 | MISS/HIT, outage, invalidation, expiration and integration checks |
| 10-architecture.ps1 | Networks, volume, direct/proxied HTTP tests, CI explanation |
| 11-final.ps1 | Final architecture, tests, recreation and persistence |
| test-scripts.ps1 | Parse/list scripts, check output/failure handling, and test real Git replay in a temporary repository; no Docker mutations |

Scripts are teaching sequences. Run manual phases 2-7 once in order after reset.
Name conflicts stop execution instead of silently removing an existing container.
Manual database credentials are shortener_user/shortener_password, database
url_shortener. Compose uses its POSTGRES_* settings. Changing initialized
credentials also requires updating the stored database.

## Select steps and rehearse

```powershell
# No demo actions, commands or HTTP requests are executed by ListSteps.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1 -ListSteps

# Section 9.6 creates independent records.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1 -FromStep 5

# Automated rehearsal deliberately skips all presentation pauses.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1 -NonInteractive

powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/test-scripts.ps1
```

FromStep skips actions; it does not restore in-memory variables. For the phase-9
HIT step start at step 2. For phase-11 persistence start at step 3. Interrupted runs
can leave demo records; later runs create fresh codes. Normal tests remove their
own records. These scripts are for demo environments, not production databases.

To use an isolated Compose project and port:

```powershell
$env:SEMINAR_HTTP_PORT = '18080'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1 `
  -ProjectName url-shortener-verify -BaseUrl http://localhost:18080
Remove-Item Env:SEMINAR_HTTP_PORT
```

Set the port consistently for every invocation. BaseUrl alone does not change the
published Docker port. Compose paths are resolved from the repository. Project
names isolate networks and volumes; image tags are shared between projects.
Manual phases accept Prefix (for example seminar-verify), BackendPort, and/or
DatabasePort where relevant. Keep these values consistent across related phases.

The phase-8 overlay disables Redis; phase 9 uses the main Compose file alone.
Do not run phase 8 over a phase-9 project without resetting or choosing another
project: an already running Redis container would remain.

## Reset before phase 0

For the replay runner's defaults, pass both resource selectors to the reset script:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1 `
  -ProjectName url-shortener-replay -Prefix seminar-replay
# Inspect the preview, then add -Apply (and -DeleteData only for disposable data).
```

Default invocation previews resources and removes nothing:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1
```

Remove seminar containers/networks/application image tags, keeping database volumes:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1 -Apply
```

Prepare all phases from empty seminar data, including the image-pull lesson:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1 `
  -Apply -DeleteData -IncludeBaseImages
```

DeleteData erases the selected Compose and manual seminar database volumes. Preview
first; preserve a backup if those records matter. Interactive execution requires
RESET, then still pauses before each step. NonInteractive only mutates Docker
when Apply is also explicitly selected.

Reset selects Compose containers by exact project label, manual containers by an
exact allowlist under Prefix, their networks, and their database volumes. It removes
application image tags across phases, including local backend registry aliases.
Optional base-image removal targets only six seminar image references. Images used
by any remaining containers are reported and skipped; image removal never uses
force. There is no global system/volume/builder prune. Other projects, local
PostgreSQL, source files and Git tags are retained.

Builder cache remains shared state. Removing tags does not ensure a cold build;
use docker build --no-cache for that separate lesson. Package cache mounts can
still reuse downloads. Shared image references may intentionally remain.

## Git snapshots

Tags identify the actual source revision; scripts provide the presentation sequence.
Both are used by `run.ps1`, so keep the existing `seminar/*` tags. If your clone
does not contain them, fetch them with `git fetch origin --tags` before replay.
Do not switch the controller checkout between tags while using the runner.
Use `run.ps1 -Phase N -SourceOnly` to inspect a checkpoint without Docker.
