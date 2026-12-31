# How PowerWatch learns

**A quiet process can still matter.** Imagine a local server you leave running between builds. It may do nothing for two hours and then handle your next test. Another server with the same quiet time might belong to a project you finished yesterday.

PowerWatch uses two small statistical models on your Mac. A model is a calculation that uses previous examples to estimate something you can't see directly. Here, those calculations answer different questions.

| What you see | What it estimates | What teaches it |
| --- | --- | --- |
| History | Will activity resume in the next two hours? | Previously observed quiet periods |
| Personalized | Would you usually keep a session like this? | Your **Keep** and **Would close** answers |

You can use PowerWatch from the first check. General rules flag groups for inspection after a long quiet period and a large memory footprint. **Neither model can tell you a session is safe to close.** PowerWatch never stops a monitored process.

## Will it become active again?

PowerWatch follows a development tool and its child processes as a group. A quiet parent with a busy child is still waiting on work. An *episode* is one continuous stretch of quiet that crosses your idle threshold. Five hours of quiet counts once, even if the app checked 300 times.

Suppose a session has been quiet for an hour. PowerWatch looks for other launches that were still quiet after an hour. Of 100 such episodes, imagine 20 resumed in the next two hours and 80 remained quiet throughout. With complete follow-up, the estimate would be 20 in 100.

What if the laptop fell asleep halfway through? PowerWatch knows what happened before sleep. It has no evidence about the rest. **Kaplan–Meier survival analysis** lets each episode contribute while it is observed. At each return time, the calculation updates the fraction still quiet using only episodes still being followed. A lost observation leaves the calculation at its last known time. The technical term is *right censoring*. An exit never becomes a vote to close.

PowerWatch uses a tool family such as Node when it has at least 50 comparable episodes. Otherwise it combines families. It hides the estimate when fewer than 50 qualify, fewer than 30 outcomes are observed through return or the end of the window, or follow-up ends too early to estimate the full window. The current launch is excluded. Missing network counters, brief work between checks and repeated sessions from the same project can all limit the estimate.

## Would I keep it?

Open **Processes** and select an eligible development group. By default, feedback appears after 30 continuous quiet minutes. Each answer describes what you would prefer *at the time you answer*.

- **Keep** teaches a preference and excludes this episode from cleanup. Use **Protect** to exclude the entire launch.
- **Would close** teaches the opposite preference. No command runs.
- **Unsure** skips an example or removes its earlier answer. Changing an answer replaces it.

**Logistic regression** learns a small scoring formula from those answers. It looks at quiet time, memory footprint, whether a terminal is attached and the number of child processes. For example, if you often keep groups connected to a terminal, that detail may shift future scores toward Keep. A *weight* is how much the formula changes its score for a change in one input, with the others fixed. A pattern in your choices does not tell us what caused them.

The model is small enough to run locally and easy to inspect. It needs no subscription, language model or conversation contents. In batch review, PowerWatch prioritizes examples where the model is most undecided. Either answer is equally useful.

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

- [Process grouping and quiet time](../Sources/PowerWatchCore/Sessions.swift) uses PID and launch time to distinguish two processes that reuse an ID. Memory is the estimated footprint of the tree. Shared resources can stay in use after a process exits.
- [Return estimates and preference scoring](../Sources/PowerWatchCore/Learning.swift) contains the two calculations. The preference formula squashes a weighted sum into a score between zero and one. Training gently penalizes large weights to limit overreaction to a few examples. The formula caps quiet time at eight hours and child count at ten, and uses a logarithm so one enormous footprint does not dominate.
- Scores at or below 0.2 suggest Keep. A score of at least 0.8 can suggest investigation only for a group that already meets the review rules. Otherwise the app can report no clear preference. The score is not the probability that closing a process is safe.
- [Local storage](../Sources/PowerWatchCore/History.swift) saves numeric changes, hashed launch identifiers, tool families and learning examples in SQLite. It does not store raw PIDs, arguments, process names, network destinations or chat text. [Tests](../Tests/PowerWatchTests/MonitoringTests.swift) cover disappearing observations, PID reuse, feedback edits and failing models.

## Your controls

In **Settings → Processes**, turn learning off to pause collection of new examples and hide estimates. Existing examples expire with your selected history window. **Reset learning** removes episodes and answers while keeping charts and protected launches. Pruning a date range also removes overlapping examples, so progress can go down.

Learning stays local. **AI reports** is a separate opt-in feature. Copying a request puts it on your clipboard. If you paste a cleanup request into another assistant, that assistant may act on it. Choose **Copy investigation** for inspection only.
