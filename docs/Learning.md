# How PowerWatch learns

PowerWatch uses two small models to answer two different questions. One watches what your processes do. The other learns what you prefer.

## 1. How likely is this process to become active again?

Imagine 100 Claude sessions that have each been quiet for 30 minutes. You want to know how many will get busy again in the **next two hours**.

| Time from now | Started working again during this interval | Still quiet |
| --- | ---: | ---: |
| 30 minutes | 60 | 40 |
| 1 hour | 20 more | 20 |
| 2 hours | 10 more | 10 |

In this example, 90 of 100 sessions resumed work. For a similar session that’s been quiet for 30 minutes, that gives a **90% chance of returning within two hours**. If yours has already been quiet for four hours, PowerWatch looks at sessions that stayed quiet that long.

What if you close your laptop halfway through? PowerWatch still knows what happened before sleep. It uses that part of the observation and leaves the rest unknown. That’s the useful trick behind **Kaplan–Meier survival analysis**. Here, “survival” simply means staying quiet.

PowerWatch follows a development tool and its child processes together. A busy child can mean the group is still working even when the parent looks idle. One continuous stretch of quiet counts as one *episode*, even if PowerWatch checked it 300 times.

## 2. Would you normally want to close it?

Imagine a scorecard that learns from your **Keep** choices and confirmed **Quit** requests. Positive points lean toward Would close. Negative points lean toward Keep.

| What PowerWatch sees | Example points |
| --- | ---: |
| Quiet for four hours | +30 |
| Using 2 GB of memory | +20 |
| Terminal attached | −25 |
| Several child processes | −15 |

These numbers are made up to show how the clues add up. In this example, the attached terminal and child processes offset most of the points for quiet time and memory. If you often keep sessions with a terminal attached, that clue can pull future guesses further toward Keep.

**Logistic regression** learns how much weight to give each clue from your answers. It combines them into a score between zero and one. Higher scores mean the group looks more like ones you’d choose to close.

### What changes for AI conversations?

For a group with one linked chat, your feedback can include three more clues. How recently did someone send a message? Who spoke last? Did the tool report a finished turn? If several conversations share a process, PowerWatch leaves these clues out of the score. Older feedback still counts.

Open **Processes** and expand the conversation row to check what PowerWatch saw. A new message breaks quiet time. A turn reported as working or waiting for input keeps the group out of cleanup suggestions. A finished reply can still leave work waiting for you.

## Both answers together for a different session

> This group has an estimated 8% chance of resuming activity in the next two hours. It also resembles groups you’ve chosen to close.

You might still want to keep it. A server you need tomorrow could easily stay quiet all evening. **Neither model knows what’s safe to close. Only you can confirm a quit request.**

Both models run on your Mac without a language model, GPU, internet connection or subscription.

## How to give feedback

Select a process in **Processes**, or expand a specific PID in **MCP servers**. You can choose immediately.

- **Keep** records your preference. PowerWatch excludes the group from cleanup suggestions while that choice is saved.
- **Quit…** asks once. PowerWatch verifies the selected launch and asks the app to quit or sends the command-line process SIGTERM. It records Would close when it sends the request. The process can stay open. A shared worker can disconnect several chats.
- **Cancel** leaves the process alone and gives a strong hint that you want to keep it for now. You may simply have clicked by accident, so the model gives it less weight than Keep.
- **Move on** after selecting a process or opening an individual MCP PID to give a weak Keep hint. Seeing a list, an automatic selection or another scan adds nothing.
- **Lock** blocks manual Quit and cleanup suggestions for that group without training the model.

Each launch gets one current choice. Selecting it repeatedly adds no votes. Keep or a sent Quit request replaces a hint. Previously recorded episode answers still count.

An explicit choice has weight 1. Cancel has weight 0.8. Moving on has weight at most 0.1, with all such hints together capped at a tenth of the explicit training weight. These are starting weights. Only explicit choices count toward progress and test accuracy. The model learns from hints only when they predate the test period and belong to other launches.

## When can I trust a suggestion?

The bar in **Processes → Learning details** measures data collected. Half fills over 500 episodes and half over 100 decisions. A full bar says nothing about accuracy.

| Level | What changes |
| --- | --- |
| 1 · Observing | Time and memory rules work immediately. |
| 2 · Recognizing patterns | At 50 episodes, the return estimate can appear if enough examples match. |
| 3 · Learning your habits | At 200 episodes and 50 decisions, PowerWatch can fit a preference model if it has enough of each answer. |
| 4 · Personalized | At 500 episodes and 100 decisions, advice can appear if it passes the checks below. |
| 5 · Fine-tuned | At 2,000 episodes and 300 decisions, a tool family with 100 decisions can earn its own model by passing the same checks. |

PowerWatch sets aside roughly the newest quarter of answers as a practice test. It also removes earlier answers from those same launches from the training set. This prevents the formula from scoring well just because it has seen the same launch before. It needs at least eight of each answer left to learn from.

The test needs at least 20 decisions, including five of each answer. The model must get more right than both simple alternatives, always choosing Keep and choosing Would close after two quiet hours. A *false alarm* means it predicted Would close when you answered Keep. At most one in ten Keep answers may be false alarms. For example, two false alarms on 12 Keep answers fail the check even with high overall accuracy.

These checks measure how well the model matches your previous feedback. They cannot predict unsaved work. PowerWatch falls back to general rules if the checks fail or enough examples expire.

## Under the hood

PowerWatch uses a tool family such as Node when it has at least 50 comparable episodes. Otherwise it combines families. It hides the estimate when fewer than 50 qualify, fewer than 30 outcomes are observed through return or the end of the window, or follow-up ends too early to estimate the full window. The current launch is excluded. Missing network counters, brief work between checks and repeated sessions from the same project can all limit the estimate.

- [Process grouping and quiet time](../Sources/PowerWatchCore/Sessions.swift) uses PID and launch time to distinguish two processes that reuse an ID. Memory is the estimated footprint of the tree. Shared resources can stay in use after a process exits.
- [Return estimates and preference scoring](../Sources/PowerWatchCore/Learning.swift) contains the two calculations. The preference formula squashes a weighted sum into a score between zero and one. Training gently penalizes large weights to limit overreaction to a few examples. The formula caps quiet time at eight hours and child count at ten, and uses a logarithm so one enormous footprint does not dominate.
- Scores at or below 0.2 suggest Keep. A score of at least 0.8 can suggest investigation only for a group that already meets the review rules. Otherwise the app can report no clear preference. The score is not the probability that closing a process is safe.
- [Conversation matching](../Sources/PowerWatchCore/Conversations.swift) checks the process and launch time for Claude Code and open conversation files for Codex. At each scheduled check it looks for local titles and recent message times. It reads at most the last 1 MiB of a changed Claude transcript or 4 MiB of a changed Codex transcript. A dash means the time could not be verified. Titles, chat identifiers and words stay out of learning data.
- [Local storage](../Sources/PowerWatchCore/History.swift) saves numeric changes, hashed launch identifiers, tool families and learning examples in SQLite. It does not store raw PIDs, arguments, process names, network destinations or chat text. [Tests](../Tests/PowerWatchTests/MonitoringTests.swift) cover disappearing observations, PID reuse, feedback edits and failing models.

## Your controls

**Settings → Processes** lets you hide conversation titles and turn off message times and turn status. Previews are optional and can show private text on screen. Turning off both titles and times stops conversation lookups.

In **Settings → Processes**, turn learning off to pause collection of new examples and hide estimates. Existing examples expire with your selected history window. **Reset learning** removes episodes and answers while keeping charts and protected launches. Pruning a date range also removes overlapping examples, so progress can go down.

Learning stays local. **AI reports** is a separate opt-in feature. Copying a request puts it on your clipboard. If you paste a cleanup request into another assistant, that assistant may act on it. Choose **Copy investigation** for inspection only.
