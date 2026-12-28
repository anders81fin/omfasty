# omfasty

An intermittent-fasting timer for the [Omarchy](https://omarchy.org) shell bar. Tracks both sides of the clock — the fast and the eating window that follows it — with a playful, physiology-flavored commentary track instead of a plain countdown.

![omfasty](omfasty-logo.png)

## Features

- **Bar pill** showing elapsed time next to an icon that changes with state: utensils while eating, utensils struck through while fasting, a checkmark once the target is hit.
- **Fasting : eating ratio presets** — 14:10, 16:8, 18:6, 20:4, 22:2, and UMAD? (24:0, the joke option).
- **Eating-window tracking** — once a fast ends, the same pill counts up the time since, against the eating-window target implied by the ratio you picked (`24 - fasting hours`).
- **Fix the start time** — forgot to press the button? While fasting, the pencil next to "Started" lets you type the real time (`HH:MM`). The nearest such moment to the current start is previewed before you save, and the arrows beside it step to an earlier or later day; it cannot be in the future, before your previous fast ended, or more than 14 days back.
- **Stop whenever you like** — the clock is not a one-way street. "Discard" abandons a running fast without writing it to history (so a mistaken start cannot pad your streak), and "Stop" closes the eating window. Either leaves the pill quiet until you start the next fast.
- **Progress bar** and a **streak counter** for fasts that hit their target.
- **Physiology-stage commentary** — a tongue-in-cheek line that updates through the fast (blood sugar, glycogen, the metabolic switch, ketosis, autophagy) and through the eating window (fueling up, window closing, into overtime). Not medical advice — it's a bar widget, not a lab.
- **Only real fasts count** — a fast ended before 12h is not saved: "End fast" then behaves like "Discard", and it affects neither the history, the streak nor the eating window.
- **Recent history** — the last three completed fasts, with actual vs. target hours.
- **Longest fasts** — the three longest fasts ever measured, regardless of when they happened.
- **Hourly nudges** — a desktop notification every hour on the clock, both while fasting (a short encouragement) and during the eating window (a reminder to eat before the next fast starts). Requires `notify-send` and a running notification daemon; silently skipped if neither is available.

Click the bar pill to open the popup; pick a ratio, then "Start fast" to begin. The ratio presets lock once a fast is running — end the fast to pick a different target.

"End fast" is the normal way to finish: it records the fast and opens the eating window. The narrower button beside it never records anything — it reads "Discard" during a fast and "Stop" during the eating window, and both stop the clock entirely.

## Installing

```
omarchy plugin add https://github.com/anders81fin/omfasty.git --enable --yes
```

Or by hand: drop this folder into `~/.config/omarchy/plugins/anders81fin.omfasty/`, run `omarchy-shell shell rescanPlugins`, then `omarchy plugin enable anders81fin.omfasty`.

## How it works

State lives outside the shell, in `fasting-cli.py` (a small Python script writing to `~/.local/state/omarchy-fasting/`), so it survives shell restarts and stays simple to inspect or edit by hand.

That directory is created `0700` and is tightened to `0700` if it is looser, since it holds a health log. The script opens it once as a descriptor it has checked with `fstat` — owned by you, not a symlink — and every read, write and delete afterwards is made relative to that descriptor rather than by path, so nothing in there can be turned into a lever on a file elsewhere. `python3 test-fasting-cli.py` covers this along with the ordinary start/stop behaviour; it needs no dependencies and no test runner. The QML side (`Panel.qml`) just shells out to it and renders the result. The hourly nudges go through it too (`fasting-cli.py nudge`), so that with one bar per monitor each notification is still sent only once.

## License

MIT — see [LICENSE](LICENSE).
