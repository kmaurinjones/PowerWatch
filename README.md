<!-- @repo-map: Explains PowerWatch, its charts, privacy boundaries and installation. -->
<p align="center">
  <img src="docs/PowerWatch.png" width="94" alt="">
</p>

<h1 align="center">PowerWatch</h1>

<p align="center"><strong>See what was running when your Mac’s power use spiked.</strong></p>

<p align="center">
  Apple silicon &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Swift &nbsp; · &nbsp; Local SQLite history &nbsp; · &nbsp; <a href="LICENSE">MIT</a>
</p>

<p align="center">
  <a href="https://github.com/kmaurinjones/PowerWatch/archive/refs/heads/main.zip"><strong>Download source ZIP</strong></a> &nbsp; · &nbsp;
  <a href="#build-and-install">Install</a> &nbsp; · &nbsp;
  <a href="#read-the-chart">Read the chart</a> &nbsp; · &nbsp;
  <a href="#processes-and-learning">Processes &amp; learning</a> &nbsp; · &nbsp;
  <a href="CHANGELOG.md">Changelog</a> &nbsp; · &nbsp;
  <a href="#privacy">Privacy</a> &nbsp; · &nbsp;
  <a href="#contribute">Contribute</a>
</p>

![PowerWatch showing green battery readings and blue plugged-in power in the same one-hour window](docs/all.png)

PowerWatch lives in the menu bar. It shows how fast your battery is draining, what changed during a spike and whether a change helped. The desktop widget and all monitoring features work offline. No analytics, ads or PowerWatch account.

## Build and install

PowerWatch ships as source. Building on your Mac is free. You’ll need an Apple silicon Mac, macOS 14 or later, and Xcode 16 or later with its command line tools. The first build downloads [Sparkle](https://sparkle-project.org/) and verifies the pinned checksum.

1. [Download the source ZIP](https://github.com/kmaurinjones/PowerWatch/archive/refs/heads/main.zip) and double-click it to extract **PowerWatch-main**.
2. Open Terminal and run the commands below. If you moved the folder, adjust the first line.
3. Finder will select **PowerWatch.app**. Drag it into **Applications**, then open it. Click the watt reading in the menu bar to return to the dashboard.

```sh
cd ~/Downloads/PowerWatch-main
make app
open -R .build/PowerWatch.app
```

Closing the window keeps recording. Choose **Quit PowerWatch** from the menu bar to stop. To update from source, build a fresh download, quit the running app and replace it in the same location. Your history stays in Application Support.

## Read the chart

PowerWatch starts on **All · 30m**. Choose **Plugged in** or **Battery** to isolate a source. Use the arrows to step through earlier windows and **Back to now** to resume live updates.

Overview, the menu and the desktop widget read the same local snapshot. Compare **Now** with the current reading, or hover over the same minute in both charts. The compact charts show the current power source. The five-minute average ends at the displayed minute. The 30-minute average covers the full chart. Refresh updates all three views without adding a history sample.

**30m and 1h** show individual readings on a one-minute grid. If you sample every five minutes, you’ll see only those readings. **24h** averages 15 minutes at a time, **7d** one hour and **30d** four hours. SQLite averages each power source separately before loading the chart. A peak average is the highest interval average. Zoom in to find short spikes.

| On screen | What it means |
| --- | --- |
| Green trace | Battery discharge. The menu bar also estimates the percentage of a full charge used per hour. |
| Blue trace | System power on AC, when the Mac exposes it. Adapter input can be higher while charging. |
| White line | Simple average of five consecutive one-minute readings on the same power source. |
| Dashed line | Your runtime goal. A 60 Wh battery needs an average of 10 W to last six hours. |
| Source and test tracks | The power source and number of Python test runs observed alongside the readings. |

Hover over a spike for the time, draw, five-minute average and recorded workloads. Click to pin the details. The camera copies the window as a PNG. A busy process at the same time is a lead to investigate. The Overview measures system power.

<table>
  <tr>
    <th>Battery · six-hour goal</th>
    <th>Plugged in · pinned sample</th>
  </tr>
  <tr>
    <td width="50%"><a href="docs/battery.png"><img src="docs/battery.png" alt="Battery session with a 36.7 W average and an 11.1 W goal"></a></td>
    <td width="50%"><a href="docs/plugged-in.png"><img src="docs/plugged-in.png" alt="PowerWatch tooltip showing CPU, memory pressure and test counts at 12:51"></a></td>
  </tr>
</table>

In the battery session, average draw was **36.7 W** against an **11.1 W** budget. In the plugged-in view, the pinned reading reached **36.4 W** while two Python tests and five temporary PostgreSQL servers were running. Both screenshots use real measurements.

### Keep the build running

In **Settings → On battery**, choose how long you’d like a full charge to last. Six hours is the starting preference. PowerWatch uses it to calculate a watt budget. It never changes charging or throttles your Mac.

**Learn** uses 60 eligible readings from the last seven days on that power source. That takes about 60 minutes at one-minute checks or five hours at five-minute checks. **Fixed** lets you choose the warning threshold. **Plugged in** starts on **Unlimited**, which skips watt warnings.

For a long compile, set a higher warning threshold for five hours under **Temporary override**. Recording continues on both sources. PowerWatch excludes these readings from learning and skips automatic reports. **End now** restores the usual policy immediately.

**Patterns** shows average draw by day and hour, recent alerts and monitor events. An unplug forecast appears only after three comparable on-battery sessions. A missing sensor, sleep or time spent with the app quit leaves an honest gap.

### Check whether a change helped

1. Open **Activity → Start comparison**. Look at memory pressure, swap and the busiest processes. One fully occupied CPU core reads as 100%.
2. Use Activity Monitor or the explained commands under **AI reports → Local checks**. The Copy buttons never run those commands.
3. After making a change, click **Refresh**. Compare power, CPU, pressure, swap and the largest resident set under similar conditions. **End comparison** discards the baseline.

**Copy cleanup prompt** copies the displayed snapshot and its timestamp. Only Refresh and scheduled checks update the rankings. It includes process names and IDs and asks your assistant to stop only verified stale jobs. Review it before pasting. An agent receiving that prompt can make real changes.

## Processes and learning

A quiet parent process can still have busy children. In this capture, the selected Claude group has **60 descendants**. PowerWatch detected activity in the tree and recommends keeping the group running.

![PowerWatch Processes showing an active Claude group using 2,988 MiB, with CPU and memory history and cleanup disabled](docs/processes.png)

Search **Processes** by chat title, process name or process ID (PID). Expand **Process tree** to see which child is busy. **Keep** teaches PowerWatch to leave that PID alone and excludes its group from cleanup suggestions. The lock also blocks manual Quit for that group. **Copy investigation** asks an assistant to inspect it without making changes.

**Quit…** asks once before sending a normal quit request to the selected PID. Even one PID can serve several chats. Save your work first. Apps can decline and tools can restart. PowerWatch never quits workloads automatically.

For Claude Code and Codex, hover over a truncated title or expand **Conversation** for message times and turn status. When several chats share a worker, the group shows one memory total. Some labels and times are unavailable in local records. Use **Settings → Processes** to hide titles or times before screen sharing. Message previews start off.

You can choose immediately. By default, a quiet episode begins after 30 minutes. A group qualifies for review after two quiet hours if its footprint reaches 250 MiB. Adjust these thresholds in **Settings → Processes**.

### Which chat is using memory?

Expand **CPU and memory breakdown**. Each process counts once. If a worker has one linked chat, that conversation shows the worker and its children. A nested chat worker gets its own total. If several chats share a worker, PowerWatch keeps its cost under **Shared**. **Helpers** covers processes it cannot assign to one chat. A dash means there is no separate measurement.

### Why are there so many MCP processes?

Open **Processes → MCP servers** for all groups, or click the MCP row in one group. MCP servers connect an app to tools. Some apps start a separate connection for each chat. A package manager can also stay open alongside each server. Eight launches can therefore appear as sixteen process IDs.

![MCP servers with separate Keep and Quit controls for a launcher and its server, shown with sample data](docs/mcp-servers.png)

**Repeated tools** highlights matching launch commands under the same parent. Projects and connections can still differ. The memory shown here is already included in the process totals. It won’t necessarily be released if you close a chat.

1. Compare parent IDs and start times. Check whether several tools started together.
2. Check whether you enabled the same tool globally and through a plugin. For occasional tools, consider enabling the server only in trusted projects that need it. Codex supports a project-level MCP configuration. If launchers account for much of the footprint, check whether the server supports running its installed executable directly.
3. Use **Copy investigation** for a read-only handoff. Compare the totals again after a planned restart, once active work is saved.

PowerWatch recognizes common local launch commands. Remote servers, custom wrappers and hidden arguments may be missing. Detection runs during scheduled checks. Each launcher and server has separate controls. Quitting either can disconnect clients. PowerWatch leaves client settings alone.

### How PowerWatch learns

Both models run on your Mac. No AI account is required.

- **How likely is this process to become active again?** Survival analysis looks at other groups that stayed quiet this long. How many got busy again in the next two hours?
- **Would you normally want to close it?** Think of logistic regression as a scorecard. Your **Keep** choices and confirmed **Quit** requests teach it how much weight to give quiet time, memory, an attached terminal and child processes. For a single linked chat, timing and turn state can help too.

<table>
  <tr>
    <th>How it works</th>
    <th>Progress and checks</th>
  </tr>
  <tr>
    <td width="50%"><a href="docs/learning.png"><img src="docs/learning.png" alt="Learning details explaining the two estimates with a development server example"></a></td>
    <td width="50%"><a href="docs/learning-progress.png"><img src="docs/learning-progress.png" alt="Learning progress at Level 1, Observing, with the five milestones and general rules in use"></a></td>
  </tr>
</table>

Cancelling Quit gives a strong Keep hint. Selecting a process and moving on gives a weak hint. Background scans never cast votes. The bar tracks examples collected. Personalized advice appears only after the model beats simple rules on separate launches and passes a false-alarm check.

[Read the full learning guide](docs/Learning.md) for the 100-session example, a sample scorecard and the checks behind personalized advice.

## What does PowerWatch itself use?

**App usage** shows PowerWatch’s CPU, completed helpers’ CPU, memory footprint, disk activity, database size and estimated CPU power. Hover over a bar to compare all six at that time. Each row has its own scale.

![PowerWatch measuring its own resource use on a plugged-in Mac](docs/app-usage.png)

In a development session on an M4 Pro MacBook Pro running macOS 26.1, we measured 106 intervals totaling 106 minutes on AC. One-minute checks ran alongside other work. These figures include app interaction and testing across development builds.

| Measurement | Average |
| --- | ---: |
| PowerWatch CPU | 0.40% of one core |
| Completed helpers’ CPU | 0.09% of one core |
| PowerWatch memory footprint | 49.7 MB |
| Estimated PowerWatch CPU power | 5.0 mW |

CPU and power are weighted by measured time. Memory is the mean of the recorded footprints. These are plugged-in measurements. They don’t establish how much battery life the app uses.

Battery energy counts measured intervals that start and end on battery. It estimates the app’s CPU cost in milliwatt-hours and as a fraction of a full charge. It excludes graphics, display power and separate helpers. Missing counters and gaps stay blank.

## Updates and release notes

**Settings → Updates** shows your version, build number and last update check. PowerWatch checks daily by default. [Sparkle](https://sparkle-project.org/) verifies the signed release feed and download, then normally installs the update when you quit PowerWatch. macOS may require permission. Turning off **Automatically install updates** stops future scheduled checks and automatic downloads. An update already staged may still install when you quit. **Check for Updates** works manually either way.

The first time you open the dashboard in a new version, **What’s New** shows that release’s changes. Background login launches stay quiet. Reopen the notes or browse the full [changelog](CHANGELOG.md) offline under **Settings → Updates**.

The update feed requires a published, signed release. Until one is available, use the [source install](#build-and-install) steps to update. An unavailable feed leaves monitoring running. See [Publishing](docs/Publishing.md#releasing-powerwatch) for packaging details.

## Privacy

PowerWatch keeps readings in `~/Library/Application Support/PowerWatch.sqlite` for 30 days by default. Set retention to 7, 14 or 30 days. Older battery-only history imports on first launch. **Clear history** removes readings, events, idle episodes, feedback, comparisons and the current report while preserving usage limits.

**Settings → Storage** shows the total database footprint, last measurement and average growth per hour across up to 60 intervals. The total includes temporary SQLite files. The growth rate excludes log churn, pruning and deletions. At 10 MB, PowerWatch offers a review. Choose a different limit or switch reminders off. Preview which charts, baselines and forecasts a date range affects before confirming removal. The size reminder never deletes anything automatically.

Update checks contact GitHub for the signed release feed. GitHub receives normal request metadata such as your IP address and app version. Sparkle system profiling is off. Readings, process information and reports stay out of update requests.

Process arguments are inspected locally to recognize workloads. The database stores measurements, counts, alert and override state, and workload categories. It also keeps hashed launch keys, numeric tree activity and local feedback. Changes and hourly checkpoints stay detailed for seven days, followed by hourly summaries within your retention window. Pruning removes overlapping summaries and learning examples. PowerWatch keeps conversation titles, text and chat IDs out of its database, reports and clipboard prompts. The database excludes raw process names, command lines, PIDs, window titles, file paths and AI responses.

<details>
<summary><strong>Optional Claude Code and Codex reports</strong></summary>

Automatic analysis starts off. **Analyze now** shows what will be shared and asks for confirmation. Your selected, signed-in CLI sends the aggregate snapshot to its provider. This uses your account allowance and is subject to that provider’s policies. Clipboard instructions, process names, IDs and command lines stay out of the report prompt.

PowerWatch displays advice as text. It never executes suggested changes. Five attempts per rolling day is the default cap, including cancelled or failed reports. Automatic requests wait at least 30 minutes between similar incidents. Reports on AC require separate opt-in.

Install and sign in to the CLI separately. Missing sign-in, incompatible CLI flags or timeouts leave local monitoring available.

</details>

## Contribute

Please open pull requests as drafts unless you own the repository. Describe the behavior you observed and the checks you ran. Use the [issue template](.github/ISSUE_TEMPLATE.md) for bugs.

Read the [product requirements](docs/PRD.md) and [publishing rules](docs/Publishing.md). Use synthetic measurements for tests. Never post private session links, raw diagnostic dumps or identifying screenshots.

After inspecting the hooks, enable them in each clone and run the offline checks.

```sh
ruby hooks/guard.rb install
ruby hooks/test.rb
swift test -j 2 --filter MonitoringTests
```

Automatic code reviews stay off. No AI subscription is needed to build the app or run the tests.

[MIT license](LICENSE) · [Report a bug](https://github.com/kmaurinjones/PowerWatch/issues/new) · [Product requirements](docs/PRD.md)
