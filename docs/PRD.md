# PowerWatch product requirements

**Source release 0.8.0 · macOS 14 and later · MIT**

## Why people need this

A developer starts a build, plugs into a meeting and notices the battery dropping by a percentage point a minute. Activity Monitor shows several busy database workers. Which ones still belong to a test? Would stopping anything help? A process that looks idle might be waiting on a pull request, a database response or a child worker.

PowerWatch should let someone see the drain, gather evidence and compare the effect of a change without interrupting active work. It must stay useful on a Mac with no developer tools or AI subscription. The project is free, with no analytics, ads, upsell, hosted account or automatic calls to external models by default.

## Process review and local learning

See [How PowerWatch learns](Learning.md) for the in-app guide’s examples, limits and source links.

Group processes owned by the current user under the outermost recognized development ancestor. Inspect CPU, memory footprint, observed disk and network transfers, terminal attachment and child activity at the existing sampling cadence. Show other user processes in All. A launch is identified by PID and start time. Store a hash of that pair, numeric tree changes and hourly checkpoints in SQLite. Keep seven days of detail, then aggregate older points hourly within normal retention. Range pruning removes overlapping hours and episodes. Never save arguments, endpoints or private session identifiers.

Show a matched Claude Code or Codex title beside the tool and PID. Check Claude records against launch time and Codex transcripts against the worker’s open files. For shared groups, show a chat count, the most recent available named conversation and one combined footprint. Never guess ownership from a working directory. Show available speaker timestamps and turn state, with short previews off by default. Keep titles, chat IDs, transcript paths and message text out of SQLite, reports and clipboard prompts. A new message interrupts quiet time. A pending turn prevents a cleanup recommendation.

Attribute each visible process once to the closest conversation worker. Show separate totals for workers with one linked chat, the app and shared workers, and helpers without a verified owner. Never divide a worker’s footprint by the number of conversations. Use the same CPU interval as the group and mark partial memory totals.

Identify local MCP tools from launch commands during the existing scan. Show a cross-group inventory and a view limited to the selected tree. Count a recognized launcher and direct matching server child together. Flag additional copies of a matching command under the same parent for review. Show process IDs, launch times, activity, launcher overhead and client-specific checks. Do not persist arguments or comparison keys. Investigation requests must be read-only, omit raw arguments and avoid recommending termination based on a repeated launch.

A quiet parent with busy children is waiting. A changed tree, unknown counters, sleep or interrupted sampling breaks continuity. A zombie already exited. Default to a 30-minute idle threshold, 120 minutes before review and 250 MiB minimum tree footprint. Remind in the menu at a combined 1,024 MiB, halved under memory pressure, up to once every four hours. OS notifications require opt-in. Never stop a workload automatically. Offer Keep and Quit beside eligible PIDs, including individual MCP launchers and servers. Require confirmation and recheck ownership, launch identity, parent and protection. Send only a normal app quit request or an identity-bound SIGTERM. No retries or force quit. Lock excludes the group from cleanup and prevents manual Quit. Keep excludes the group from cleanup while the choice is retained. Clipboard investigation and cleanup stay separate.

Count one episode per continuous idle stretch in a recognized development tree. Estimate two-hour return from conditional survival, censoring missing follow-up. Require 50 comparable episodes and sufficient follow-up. Prefer the same family, otherwise pool families. Disappearance never means a user wanted to close the session.

Store a single current preference per hashed PID and launch time. Keep and successfully sent Quit requests are explicit. Treat cancelled requests as strong Keep hints and moving on after deliberate inspection as weak Keep hints. Omit hints from milestones and evaluation. Ignore unattended scans. Preserve prior episode labels. Train regularized logistic regression after 200 episodes and 50 labels, using quiet time, footprint, terminal attachment and child count. For groups with one linked chat, feedback can also include numeric recency, the latest observed speaker and turn completion. Preserve older examples with only the original inputs. Reserve the newest quarter of decisions for evaluation, excluding their launches from training. Show personalized preferences only after 500 episodes and 100 labels, at least 20 test decisions with five per choice, accuracy above both an always-keep and a two-hour rule, and a false positive rate of at most ten percent among Keep decisions. At 2,000 episodes and 300 labels, allow separate family fits with 100 labels and the same validation gates. Roll back to general rules if evidence expires. The collection bar and validation status are independent. Support disabling and resetting learning.

## Who uses it

| Person | Question | First useful action |
| --- | --- | --- |
| Laptop owner | Will I make it through my trip? | Read estimated drain against a full-charge goal. |
| Developer | Which build or local service should I investigate? | Inspect leaders and overlapping runs, then take a baseline. |
| Remote agent user | Can an assistant help without losing my work? | Preview or copy a scoped request with explicit protection for active work. |
| Maintainer | Can I review a contribution without spending a subscription allowance? | Use local checks and leave provider workflows disabled. |

## Scope and trust boundaries

PowerWatch includes the native app, desktop panel, settings, alerts, local comparisons, manual clipboard handoff and opt-in CLI reports. It has no privileged helper, automatic remediation, account service or network dependency for core use. No built-in facility runs a remediation command or stops another workload. Cancelling a report affects only its own CLI process.

An external agent receiving a pasted cleanup request may act on it. Tell users that before they copy. The explicitly requested cleanup path and the advisory report path must remain separate. Never use the clipboard prompt as an automatic diagnostic prompt.

## Main flows

### 1. Notice and explain power draw

1. Open the app. Show the current power source immediately. Offer a movable desktop panel and a menu bar item. Closing the main window must leave monitoring active.
2. While discharging, display watts, estimated percent of a full charge per hour and the multiple of the user's runtime budget. Keep remaining charge distinct from hourly drain.
3. Start on All with 30m selected. Arrange filters left to right as All, Plugged in (blue), Battery (green). Keep the selection across tab changes during the session. Offer rolling 30m, 1h, 24h, 7d and 30d windows. Previous and next step by the selected duration. Back to now resumes live updates. If a range is empty, offer the last recorded window explicitly. State the displayed date range and resolution. Use one-minute detail for 30m and 1h. Average 24h in 15-minute intervals, 7d in hourly intervals and 30d in four-hour intervals. Group in SQLite by interval and source before loading results. Weight the overall mean by the number of nonmissing readings. Label the highest interval average separately from a raw peak. Keep gaps visible. Filtering the chart never changes alert policy.
4. Plot five-minute averages only for consecutive, same-source one-minute samples. Show the battery budget in Battery view and system watts in Plugged in view. Use CPU when the source has no watt sensor. Align the power source and test-count tracks. Default to peak details. Hover to inspect a point, click to pin and click again to release. The camera copies the visible overview to the clipboard without uploading it.
5. Identify busy processes by name, PID, CPU per core and resident memory. Keep the three CPU leaders and the three largest resident sets accessible from the menu. Display system memory pressure, swap, CPU count, installed RAM, battery cycles, capacity and estimated health when available.
6. Show the age of the sample. Refresh updates the display without counting a new minute, training the baseline or dispatching analysis.

### 2. Respond without losing work

1. Start a comparison before changing anything. Keep the snapshot in memory. Refresh to compare watts, estimated aggregate CPU, pressure, swap and largest resident size.
2. Inspect the top processes. Recognize independent Python test roots, temporary PostgreSQL servers, Node, browser, Docker and virtual machine process families. Avoid counting each child of a test coordinator as an independent run.
3. Explain every local command next to its Copy button. Say what information it returns or which app it opens. Copy only reviewed, static commands. Do not interpolate process names or model output into shell text.
4. **Copy cleanup prompt** uses the displayed snapshot and original timestamp. Copying changes only the clipboard and button feedback. It includes process names, PIDs, CPU and resident sizes, and optional local instructions. Ask the receiving assistant to verify identities again, check descendants, worktrees and database clients, preserve unresolved work, stop only verified stale jobs, then measure again. Keep credentials and full command lines out.
5. End comparison to release the baseline. A change in charge state, sampling conditions or foreground work can confound comparisons. Never label a reduction as proven savings from one process.

### 3. Adjust monitoring for a planned workload

Change PowerWatch’s warning threshold for a five-hour build. Explain each option inline and on hover, including its duration and what it affects. No setting changes macOS power policy or charging. Show the active limit and end time immediately on the dashboard and make **End now** available from the menu. Restore the normal policy on expiry, cancellation or the first eligible sample after a restart. Do not train on an override.

| Setting | Initial value | Behavior |
| --- | --- | --- |
| Sampling | Every minute | One or five minutes while awake. Never wake the computer for a sample. |
| Preferred runtime | Six hours | One to 24 hours. Changing it updates the target and comparison immediately. |
| AC policy | Unrestricted watts | Opt in to a fixed limit or learn a ceiling of 1.5 times the AC median. Require 60 samples. Overlap alerts and automatic reports start off on AC. |
| Battery power ceiling | Adaptive | Fixed option from 5 to 200 W. The fixed starting value is 25 W. |
| Sensitivity | Balanced | Early, balanced or relaxed multiply the adaptive limit by 0.8, 1 or 1.25. |
| Memory | Elevated and critical | Elevated warnings can be disabled. Critical warnings remain available during a pause. |
| Test overlap | Enabled | More than one detected Python test root on battery. |
| Override | None | Temporary ceiling, pause noncritical alerts or exclude a named process from rankings. |
| Duration | Five hours | 30 minutes, one, two or five hours, custom five-minute increments up to a day, or until unplugged while on AC. |
| Desktop panel | Visible | Hide it without stopping the menu bar monitor. Explain all indicators on hover. |
| Login | User choice | Start in the background, without an extra menu item. Recover from abnormal exit with throttling. Respect Quit. |
| Local readings | 30 days | Seven, 14 or 30 days. Clear history without resetting the provider budget. |

### Measurement contract

Use the built-in battery controller where available. Voltage in mV times the magnitude of discharging current in mA divided by one million gives watts. Estimate full Wh from the current voltage and the controller's full capacity in mAh using the same divisor. Percent per hour is 100 times watts divided by estimated Wh. The goal in watts is Wh divided by desired hours. For a 60 Wh battery, 30 W is 50% per hour and three times a six-hour goal.

These estimates vary with voltage and the controller's update cadence. They do not measure wall power, predict exact remaining time or identify per-process wattage. On AC, read system watts and adapter watts independently when available. The system sensor is an estimate and unsupported machines may have no reading. Never convert charging current into system consumption. Never substitute an invented battery size.

The typical value is the median of at least 60 eligible samples from the last seven days. Show the number of eligible readings and estimated time remaining for each source. Explain that 60 readings represent about 60 minutes or five hours at the selected interval. The initial balanced ceiling is 2.5 times the runtime budget with an 8 W floor, or 25 W without a capacity estimate. Once learned, use the smaller of that upper bound and 1.5 times the median with the same floor. Apply sensitivity last. This keeps a sustained high load from permanently normalizing itself. A user override always takes precedence. The runtime goal stays visible.

macOS pressure is the primary memory signal. Swap can remain elevated after work finishes. Resident sets can include shared pages. Estimate overall CPU by dividing summed per-core CPU percentages by logical processor count. A single 100% reading represents one busy core. Treat workload names as hints. A Docker helper does not prove a container is running, and a server with zero clients can still be needed.

### Alert state

- Two consecutive samples of the same warning within one interval plus 40 seconds record an alert. Critical pressure may trigger on the first sample.
- Cool down each warning for ten minutes. A single transient spike, a sleep gap or two unrelated warnings must not count as sustained load.
- Keep a visible warning in the menu while the condition persists. Alerts never raise or unhide the desktop panel. A temporary ceiling applies only to watts. Pausing alerts suppresses routine warnings. A process exclusion affects displayed rankings, never total system draw.
- Power and test alerts have independent settings for each source. Memory pressure applies on either source by default. Report missing data without interpreting missing readings as healthy zeros.

## Optional AI diagnostics

### Consent, budgets and privacy

Automatic analysis defaults off. Manual **Analyze now** works independently and requires a one-time confirmation. Select the signed-in Claude Code or Codex CLI. Show the exact type of data, provider, remaining quota and subscription implications before enabling. Disable provider switching during analysis or while automation is enabled.

The app builds a separate aggregate prompt from measurements and a fixed list of workload families. Send no raw process names, IDs, paths, usernames, environment values, clipboard content, project text or custom cleanup instructions. Use standard input, an unrelated empty working directory and an explicit environment. Disable command tools, connectors and session persistence through supported CLI flags. Do not fall back to a less restricted invocation. Provider terms and account settings govern their own processing.

At most one report may run at a time. Reserve the attempt before launch, persist the rolling 24-hour ledger and count manual, cancelled and failed launches. Default and maximum are five attempts. Users may reduce the cap to one. Suppress repeat automatic reports for the same reason for 30 minutes. Skip automated calls during overrides. No automatic retries. Reject requests when a trustworthy budget cannot be loaded or saved. App limits count CLI launches, not provider billing units.

### Report experience

Explain likely cause, supporting measurements, uncertainty and a safe next step. Never claim a job is stale from utilization alone. Present the last result as plain text as soon as it arrives, with an in-progress state if still pending at the next scan. Let the user cancel. Time out after two minutes. Mark a new report in the menu. Failures should identify the provider and suggest checking sign-in, CLI compatibility or allowances without exposing error logs.

Local checks are maintained separately from model text. The user chooses whether to copy a command and whether to run it. The first version offers battery status, swap usage, busiest processes with parent IDs and opening Activity Monitor. Destructive actions remain outside the app.

## Local storage and reliability

Keep settings and the minimal provider usage ledger in app preferences. Store readings and events in a local SQLite database. Use transactions, write-ahead logging and a unique minute key. Verify the one-time import of the original battery-only measurements before retiring the old key. Imported rows lack historical workload and CPU context.

Each check updates the SQLite `display_metrics` table in the same transaction as its scheduled reading. Keep the latest 60 minutes, including live values from Refresh. Overview, the desktop widget and the menu share this snapshot. Manual readings never enter `samples` or train a median. Keep overrides visible, exclude them from learning, and include four earlier minutes when computing the first visible average. Invalidate the snapshot on pruning.

Keep source, system or discharge watts, aggregate CPU, pressure, swap, battery percentage, workload families and counts, override flag, alert and sampling cadence. Save monitor events such as launch, sleep, wake and override changes. The menu process continues sampling with its window closed. A stopped app cannot measure missing minutes. Respect the selected retention window for all records, including summaries.

Patterns shows an hour-by-day heatmap, recent alerts and lifecycle events. Compute a local unplug forecast only on AC with a usable charge estimate and at least three battery sessions containing five similar samples apiece. Match CPU within ten points and exact test and database counts. Estimate minutes from current available Wh and the middle range of per-session mean draws. Hide unsupported predictions.

Do not persist raw process listings, dashboard comparisons, terminal output or provider responses. On a history reset, clear readings, comparison and report. Preserve usage accounting. On an invalid ledger, block analysis and continue local monitoring. Distinguish controller data unavailable, plugged in, a first sample, learning and a missing CLI.

A login launch must remain in the background. A second launch should bring the first instance forward. Keep alerts short and avoid stealing focus. Preserve settings and absolute override expiry across launches. Avoid persistent polling loops between samples. Aim for near-zero idle CPU, no unbounded log growth and less than 150 MiB resident memory in a normal session. Measure extended operation locally before making performance claims.

### PowerWatch’s own resource use

At scheduled checks, read the app’s macOS process counters without another timer or command. Keep memory footprint, database bytes, elapsed seconds, CPU as a percentage of one core, completed child CPU, disk bytes read and written, estimated CPU milliwatts and measured battery CPU energy in mWh. Leave unavailable data blank. Preserve existing history with nullable columns. Rebase interval counters after launch, sleep, deletion or a long gap.

App usage shares the Overview’s resolutions. Weight CPU and power by elapsed time, average memory and database sizes, and sum disk transfers and battery energy. Show CPU energy only for intervals observed on battery at both ends, with the equivalent share of current estimated full capacity. Explain that the estimate excludes separate processes, graphics and display costs. Keep all app usage data local and subject to the same retention and pruning rules.

### Storage controls

Show the main file, write-ahead log and shared-memory file as one total. Include a breakdown on hover, the last successful measurement time and **Measure now**. Sample on each scan. The growth figure is a simple moving average over the last 60 eligible intervals, normalized to bytes per hour. Measure live pages to avoid mistaking log file reuse for database growth. Rebase after manual pruning and exclude negative changes, restart gaps and automatic retention cleanup. Keep the short list of rates in preferences. A full clear resets it.

Offer a reminder at 10 MB by default, adjustable or off. A size reminder must never authorize a deletion. **Review and prune** includes both endpoints at minute resolution. Show how many readings and events would be removed, which seven-day medians or learning counts are affected, and whether unplug forecast coverage might change. Require a separate destructive confirmation. Delete readings and events in one transaction, then compact and remeasure. If compaction fails, distinguish committed removal from an inability to reclaim space. Cancel must change nothing. Retention by age is separate. Confirm before shortening it when existing records would be lost.

## Acceptance checks

| Scenario | Expected result |
| --- | --- |
| Realistic 60 Wh fixture and a missing controller | Correct readings and a clear unavailable state, respectively. |
| Five consecutive samples, a gap and a return | Correct average, then a gap until five new consecutive minutes exist. |
| High historical median | Learned ceiling stays bounded by hardware and runtime goal. |
| Five-hour override, app restart and expiry | The same end time survives. Default resumes and override samples do not train the baseline. |
| Critical pressure while paused | Critical warning remains eligible. |
| Multiple test worktrees and one parent with many children | Count independent runs. Never stop tests or databases automatically. |
| Before and after | Refresh produces comparable readings. End comparison clears the baseline. |
| Sensitive strings in simulated process arguments | No raw arguments in copied text. No names or PIDs in the provider prompt. |
| Provider missing, unresponsive or over quota | Explain failure, stay responsive, never retry automatically. |
| Cold start without an AI client | All monitoring, charts, settings and local handoff work offline. |
| Relaunch after Quit or sign-in | One instance and one status item, correct preferences and no surprise report. |
| Size review and pruning | Confirm the file total and timestamp. Use a disposable SQLite fixture to verify inclusive endpoints, retained neighbors, compaction and the growth average. |
| Native interaction | Verify settings, desktop visibility, command descriptions, tooltip text and clipboard actions using the installed app. |

## Distribution and stewardship

The source is available under MIT. No analytics, advertising, paid edition or compulsory updates. Document source builds, system requirements, measurements and all data flows in the README.

Use stable MAJOR.MINOR.PATCH versions with an increasing macOS build number. Package the changelog with the app. Show the installed release once per version when the user opens PowerWatch, never at background login. Keep the full changelog accessible offline.

Check daily and automatically install signed updates on quit by default. A single switch disables future checks and automatic downloads. Keep manual checks available. Show scheduled reminders inside PowerWatch. Require signed feeds bound to the bundle ID and a verified archive before extraction. Never include system profiling or monitoring data. Keep sampling available when GitHub or the updater is unavailable.

Users can build locally from the source archive without paid membership. A separately distributed, ready-to-run Mac download requires a Developer ID Application signature, hardened runtime, notarization, stapling, Gatekeeper verification, clean-machine install and an independently verified checksum. Publish the DMG on GitHub Releases only after those checks. Add an optional Homebrew cask referencing the immutable artifact and checksum. Keep signing and provider access away from contributor jobs.

Follow [Publishing](Publishing.md). Own-agent submissions require checks before transmission. Public GitHub submissions cannot be pre-screened by repository hooks. The review service excludes this repository. Leave automatic reviews disabled. Do not enable third-party PR workflows that expose account credentials.

## Follow-up validation before binary distribution

- Test extended monitoring, sleep, wake, charger transitions, login recovery, multiple displays, VoiceOver, light and dark appearances, older supported systems and Intel hardware. Publish only the architectures verified.
- Compare process-family heuristics with actual workloads. Consider opt-in, read-only container inventory and stronger parent attribution without storing command lines. Do not infer job ownership from a name.
- Evaluate recurring workload duration and richer local incident comparisons. Keep the six-hour goal independent of learned behavior.
- Consider a small reviewed catalog of additional actions with side effects and evidence requirements. Never convert arbitrary model output into executable shell text.
