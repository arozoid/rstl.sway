# ratl settings

`rstl-tune` is the settings control panel for rstl.sway. It uses ratl 0.6+
dialogs (theme preset + overrides, row/column layout, flex spacers) and is
designed as a compact, keyboard-first, single-page TUI.

## Design

- Single-page hub: all settings are listed in one continuous, searchable view
  (no sidebar, tabs, or nested category pages).
- Sectioned by domain in the list (`display / ...`, `input / ...`, `power / ...`, `system / ...`).
- Keyboard-first: `Up/Down` move, `Enter` open, `/` search/filter, `Esc` close.
- Compact layout: minimal padding/gaps, inline labels/values, consistent controls.

Note: individual setting editors open as focused dialogs because ratl is a
declarative dialog runner and each page has apply/validation logic in shell.
The hub itself stays a single control panel (not an app-navigation tree).

## Usage

```sh
bin/rstl-tune                 # open settings control panel
bin/rstl-tune display         # open a setting page directly
```

## Pages

| script | what it changes |
| --- | --- |
| `rstl-display` | output mode, scale and orientation (applies now + saves to `local/display.conf`) |
| `rstl-wallpaper` | wallpaper image/solid color per output or all outputs (with preview) |
| `rstl-input` | keyboard layout/repeat, pointer/touchpad settings |
| `rstl-keys` | top-level Sway keybindings (saved to `local/keys.conf`, validated + reloaded) |
| `rstl-power` | idle timers, lid action, power profile |
| `pages/peripherals` | independent Wi-Fi and Bluetooth radio toggles |
| `bin/rstl-bt` | BlueZ Bluetooth settings with a blue theme, file sending, and temporary discoverability |
| `bin/rstl-wifi` | opens NetworkManager's `nmtui` |
| `rstl-changes` | merge FRUGAL RAM overlay into persistent profile |
| `pages/<category>` | standalone category launchers (brightness, appearance, apps, etc.) |

## Shared helpers

`lib.sh` provides shared helpers:
- terminal/TTY checks
- `ratl_run` wrapper (injects rstl theme preset/overrides, symbols, default gap/buttons alignment)
- common dialogs (`ratl_select`, `ratl_message`, `ratl_confirm`)
- system helpers (sway/jq/rsync checks, atomic writes, validation)

All dialogs go through `ratl_run`, which pipes JSON to ratl v1 on stdin.
