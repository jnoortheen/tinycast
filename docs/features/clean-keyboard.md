# Clean Keyboard

Locks keyboard input (`Clean Keyboard`) for a configurable duration (`15s`–`60m`, via presets or
typed durations like `45s` or `2m`) while showing a live countdown HUD with clickable `+15s` and
`Unlock` controls.

## Invariants

- **`Model/` stays Foundation-only.** `CleanKeyboardDuration` and `CleanKeyboardState` take `Date`
  and query strings as parameters and import only `Foundation`.
- **Pointer input stays unlocked.** `KeyboardLockTap` installs a `.cghidEventTap` for `keyDown`,
  `keyUp`, `flagsChanged`, and auxiliary media keys (`NX_SYSDEFINED`, subtype
  `NX_SUBTYPE_AUX_CONTROL_BUTTONS`), leaving mouse and trackpad clicks untouched so the HUD's
  `Unlock` and `+15s` buttons stay clickable.
- **No timer or HUD starts unless the tap installs.** `CleanKeyboardCoordinator.lock(for:)` checks
  Accessibility access and installs `KeyboardLockTap` synchronously first; refusal shows the
  Accessibility failure dialog without changing state.
- **Quit never strands a locked keyboard.** `AppCore.prepareForTermination()` calls
  `cleanKeyboardCoordinator.prepareForTermination()`, stopping any active tap immediately, and
  `KeyboardLockTap.isolated deinit` stops its worker run loop.
