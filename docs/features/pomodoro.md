# Pomodoro

A focus and break timer (`Pomodoro Timer`) with configurable work, short break, long break, and
session-count intervals, plus a live menu bar countdown while active.

## Invariants

- **`Model/` stays Foundation-only.** `PomodoroConfiguration`, `PomodoroPhase`,
  `PomodoroTransition`, `PomodoroTimerState`, and `PomodoroFormat` take `Date` and configuration as
  parameters and import only `Foundation`.
- **Countdown tracks wall-clock `endDate`, not decremented ticks.** When running, remaining time is
  `max(0, endDate.timeIntervalSince(now))`, so system sleep never loses track of elapsed time.
- **Menu bar visibility mirrors active state.** `PomodoroCoordinator` creates
  `PomodoroMenuBarController` (`NSStatusItem`) when `settings.pomodoroEnabled && state.isActive`
  (running or paused) and removes it immediately on reset or disable.
- **Disabling Pomodoro stops the session.** Turning off `pomodoroEnabled` hides its commands from
  `AppIndex`, resets any active timer, cancels the tick task, and removes the menu bar item.
- **Completion sound and persistent alert.** `PomodoroSoundRunner` constructs a fresh
  `AVAudioPlayer` per chime (falling back to `NSSound` and `NSSound.beep()`) so output device
  changes do not leave a stale sink. When `pomodoroPersistentAlert` is enabled and a completed phase
  does not auto-start the next one, `PomodoroCoordinator` presents a non-activating dialog with
  `dismissesOnResignKey = false` so it stays visible across focus changes until answered or cleared
  by a manual timer action.
