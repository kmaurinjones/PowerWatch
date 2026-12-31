<!-- @repo-map: User-facing release notes bundled with PowerWatch. -->
# PowerWatch changelog

PowerWatch follows [Semantic Versioning](https://semver.org/). Dates refer to builds. [Download the source](https://github.com/kmaurinjones/PowerWatch/archive/refs/heads/main.zip) and follow the [install guide](README.md#build-and-install).

## 0.8.0 · 2026-12-31

- **Keep or Quit** Choose beside a process or MCP server. Quit asks once and targets a single PID. Quitting a shared worker can interrupt several chats.
- **Local learning** Cancelling Quit gives a strong hint to keep that process. Inspecting a PID and moving on gives a weak hint. Only explicit decisions advance the bar.
- **Lock a group** The lock replaces Protect. It blocks Quit and excludes that launch and its children from cleanup suggestions.

## 0.7.0 · 2026-12-31

- **CPU and memory breakdown** Expand a conversation to see the cost of its worker and children. Shared workers and helpers with no clear owner have separate totals.
- **MCP servers** See how many times each local tool started, which app launched it and how much memory its launchers use. Filter for repeated commands or inspect one process group.
- **Investigate safely** Copy a read-only request to check why a tool started several times. PowerWatch never stops a server or changes your settings.

## 0.6.0 · 2026-12-31

- **Find a conversation** Search Processes by Claude Code or Codex chat title. Hover for full names or expand a group for message times and status. Some workers have no matching local record.
- **Shared workers** One group can host several chats. Memory counts once. A pending turn keeps the group out of cleanup suggestions.
- **Local learning** For one linked chat, feedback can use recent activity, the last speaker and turn completion. Message previews start off. Change visibility in Settings → Processes.

## 0.5.1 · 2026-12-30

- **How PowerWatch learns** Open Processes → Learning details for an example of how the app estimates returning activity and learns your preferences. See how it tests its guesses or open the guide on GitHub.

## 0.5.0 · 2026-12-30

- **Processes** Inspect quiet time, memory history and child activity. Protect a launch or copy a request for investigation. PowerWatch never closes your work.
- **Learning** Teach PowerWatch with Keep or Would close. Both count equally. Personalized advice must beat simple rules on separate sessions first.
- **Reminders** Choose when quiet groups deserve review. The menu bar works without notification permission.

## 0.4.2 · 2026-12-30

- **Updates** PowerWatch now checks the renamed GitHub repository for signed releases.

## 0.4.1 · 2026-12-30

- **Source installation** Build from an extracted ZIP even if the folder has a different name.
- **Sleep and wake** Scheduled checks pause during sleep. A warning from before sleep can’t count toward a new warning after wake.
- **History** Waking in a minute that already has a reading keeps the original record.

## 0.4.0 · 2026-12-30

- **Automatic updates** PowerWatch checks daily and installs signed updates when you quit. You can turn this off in Settings → Updates.
- **Release notes** See what changed the first time you open a new version. Revisit any version in the built-in changelog.
- **A quieter desktop** Alerts stay in the menu bar and PowerWatch. The widget stays behind your windows, even during a memory warning.

## 0.3.0 · 2026-12-30

- **App usage** Track PowerWatch’s own CPU, memory, disk usage and estimated CPU energy.
- **Consistent readings** The widget, menu and Overview share a snapshot. Longer charts average readings separately by power source.
- **Predictable controls** Copy leaves rankings alone. Settings explains learning time, runtime preferences and temporary changes.

## 0.2.0 · 2026-12-30

- **Local history** Explore up to 30 days of readings in SQLite, review storage use and preview the effects of pruning.
- **Power profiles** Compare plugged-in and battery usage and choose separate warning thresholds.
- **Patterns** Inspect hourly trends, recorded alerts and estimates of battery life after unplugging.

## 0.1.0 · 2026-12-30

- **Menu bar monitoring** See watts, estimated battery drain, CPU load and memory pressure.
- **Warnings** Learn a threshold or set your own. Temporarily change alerts during heavy work.
- **Diagnostics** Copy a cleanup prompt, compare readings or opt into an advisory AI report.
