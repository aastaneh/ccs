# ccs- Claude Code Sessions

Keep all your [Claude Code](https://claude.com/claude-code) sessions in one tmux session, one window per project, and see at a glance which ones are waiting for you.

![ccs demo: opening a project, then switching between sessions with the picker](demo/ccs.gif)

If you run Claude Code in a lot of projects at once, you end up with a dozen terminal windows scattered across your desktop, and you have to check each one to find out whether it's working, finished or stuck on a permission prompt. `ccs` replaces those windows with:

- **One tmux session called `claude`, with a window per project.** Run `ccs` in a project directory to open that project's window, or jump to it if it's already open.
- **Status markers driven by Claude Code hooks.** Every window shows whether Claude is working (`…`), finished (`✓`) or waiting for you (`●`). These come from Claude Code's own hooks rather than from reading the screen, so they're exact.
- **Desktop notifications, if you want them.** `ccs notify all` tells you when a session finishes or needs you, but not about the window you're looking at. Click one to jump to that window.
- **A picker.** `ccs pick` (or `prefix + g` inside tmux) lists every session with the waiting ones first, plus its git branch, how long since it was last active, and a live preview of its output.
- **Restore after a reboot.** Any window you didn't close on purpose comes back with `ccs restore`, resumed on the same conversation.
- **Migration.** `ccs migrate` moves Claude sessions already running in other terminals into tmux without losing their conversations.

It's a single bash script of about 900 lines on top of tmux, fzf and jq. It doesn't replace your terminal or your multiplexer.

## Requirements

- tmux 3.2 or later
- bash 4 or later, [jq](https://jqlang.github.io/jq/) and `flock` (from util-linux)
- Claude Code
- Optional: [fzf](https://github.com/junegunn/fzf) for the picker, and git for showing branches in it

Tested with tmux 3.4, 3.5 and 3.6. It's developed on Linux, but nothing in it is Linux-specific.

Each command checks for what it needs and tells you what's missing, and `ccs install` won't install the hooks without tmux, jq and flock. Run `ccs doctor` to check everything at once, including notifications.

## Install

```sh
git clone https://github.com/aastaneh/ccs ~/src/ccs
~/src/ccs/ccs install          # -n for a dry run
```

`ccs install` does the following, and is safe to run again:

1. **Links `ccs` onto your PATH**, as `~/.local/bin/ccs` (change the directory with `--bin-dir DIR`). Keep the clone where it is, because the link points into it; `git pull` then updates `ccs`. `ccs` is a single self-contained file, so if you'd rather not keep a clone, copy the script anywhere on your PATH and run `ccs install` from there.
2. **Adds the status hooks** to `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`). It saves a backup of the file first, replaces any earlier `ccs` hooks, and leaves every other setting and hook alone. The hooks do nothing in Claude sessions that `ccs` didn't start, and exit in a few milliseconds.

Claude sessions that are already running pick up the hooks once they're restarted.

<details>
<summary>The hooks it adds</summary>

```json
{
  "hooks": {
    "SessionStart":     [{ "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook -",       "timeout": 5 }] }],
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook running", "timeout": 5 }] }],
    "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook running", "timeout": 5 }] }],
    "PreToolUse":       [{ "matcher": "AskUserQuestion",
                           "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook waiting", "timeout": 5 }] }],
    "Notification":     [{ "matcher": "permission_prompt|elicitation_dialog",
                           "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook waiting", "timeout": 5 }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook idle",    "timeout": 5 }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "~/.local/bin/ccs hook clear",   "timeout": 5 }] }]
  }
}
```

`ccs install` writes the full path of the link instead of `~`.

</details>

### Uninstall

```sh
ccs uninstall           # -n for a dry run; --purge also deletes the restore list
```

This removes the `ccs` hooks (keeping all your other settings and hooks, and saving a backup first), and the link on your PATH. Your tmux session and Claude conversations are left alone. The restore list in `~/.local/state/ccs` is kept unless you pass `--purge`.

## Usage

| Command | What it does |
|---|---|
| `ccs [-d] [dir]` | Open the Claude window for `dir` (default: the current directory), or jump to it if it's open. A new window resumes the directory's most recent conversation (`claude --continue`). With `-d`, open it in the background without attaching, for example to open several projects from a script |
| `ccs new [-d] [dir]` | Open an extra window for `dir` with a fresh conversation |
| `ccs pick` | Picker over all windows, waiting ones first, with a preview of each. Type to search by name, branch or path. Enter switches, `Ctrl-x` closes a window for good, `Ctrl-r` refreshes |
| `ccs ls` | List windows with their status, branch and age |
| `ccs attach` | Attach to the `claude` session, first restoring it if it doesn't exist (for example after a reboot). Opens the picker if you're already inside tmux |
| `ccs done [window]` | Close a window for good (default: the current window) |
| `ccs restore [-n]` | Reopen windows that were open before a reboot or crash (`-n` shows what it would do) |
| `ccs save` | Record every open window's conversation for restore |
| `ccs orphans` | List Claude sessions running outside tmux |
| `ccs migrate [-n] [PID...]` | Move those sessions into tmux, resuming each one's exact conversation |
| `ccs restart [-n] [-a] [PID...]` | Restart idle sessions that aren't on the installed Claude Code version, in place (see [Updating Claude Code](#updating-claude-code)) |
| `ccs install [-n] [--bin-dir DIR]` | Link `ccs` onto your PATH and add the hooks (see [Install](#install)) |
| `ccs uninstall [-n] [--purge]` | Remove the link and hooks |
| `ccs notify [off\|waiting\|all\|status\|test]` | Turn desktop notifications on or off, see how they're sent, or send a test one (see [Notifications](#notifications)) |
| `ccs doctor` | Check dependencies and their versions, the hooks, and the session and restore list (see [Troubleshooting](#troubleshooting)) |

Inside tmux, `prefix + g` opens the picker in a popup.

### Status markers

| Marker | Meaning | Set by |
|---|---|---|
| `●` red | Waiting for you: a permission prompt or a question | `Notification`, `PreToolUse` on `AskUserQuestion` |
| `…` yellow | Working | `UserPromptSubmit`, `PostToolUse` |
| `✓` green | Finished its turn | `Stop` |

## Notifications

```sh
ccs notify all       # when a session finishes its turn or needs you
ccs notify waiting   # only when it needs you: a permission prompt or a question
ccs notify off       # the default
ccs notify test      # send one now, to check it works
```

The setting is saved in `~/.local/state/ccs/notify` and applies to running sessions straight away. Each notification names the window and shows the start of Claude's last reply, or the permission prompt or question it's waiting on.

There's no notification for the window you're looking at: a terminal attached to the `claude` session that shows that window and has focus. If you're in another window, another app, or not attached at all, you get one. tmux tracks terminal focus from version 3.3; with older versions, showing the window is enough.

How they're sent depends on where you are:

| Method | When | Notes |
|---|---|---|
| `notify-send` | Linux desktop | Click a notification to switch to its window (needs libnotify 0.7.9 or later). This switches the tmux client you used last; it can't bring the terminal window to the front |
| `osascript` | macOS | No click action |
| `osc9` | Over SSH | An escape code that the terminal turns into a notification on the machine you're sitting at. Works in kitty, Ghostty, WezTerm, iTerm2 and foot, among others. `osc777` is the alternative for terminals that support that one instead |

`ccs` picks one automatically. To choose yourself, set `CCS_NOTIFY_VIA` to `notify-send`, `osascript`, `osc9` or `osc777`. To send notifications anywhere else, such as your phone, set `CCS_NOTIFY_CMD` to a shell command. It gets `CCS_NOTIFY_TITLE`, `CCS_NOTIFY_BODY`, `CCS_NOTIFY_STATE` (`idle` or `waiting`) and `CCS_NOTIFY_WINDOW` as environment variables:

```sh
export CCS_NOTIFY_CMD='curl -s -d "$CCS_NOTIFY_BODY" -H "Title: $CCS_NOTIFY_TITLE" ntfy.sh/my-topic'
```

Use the variables as above rather than pasting text into the command, because the body is Claude's own output. These two variables are read by the hooks, which run inside Claude, so set them in your shell profile and restart the sessions (`ccs restart -a`) to pick them up. `ccs doctor` shows which method is in use and whether it can work.

## Closing sessions and restoring them

A window you close on purpose stays closed. Any other window comes back after a reboot.

A window counts as closed on purpose when you:

- quit Claude (`/exit` or `Ctrl-D`)
- press `Ctrl-x` in the picker
- run `ccs done`

Anything else, such as a reboot, a crash or the tmux server being killed, leaves the window on the restore list. `ccs restore` reopens each one with `claude --resume <conversation id>`. Closing a window never deletes the conversation: it stays in Claude Code's history, and `claude --resume` in that directory will still find it.

How this works:

- The hooks receive the conversation id from Claude Code and record each window's name, directory and conversation in `~/.local/state/ccs/sessions.tsv`. If you `/clear` or `/resume` inside a window, the list follows.
- When a session ends, Claude Code reports why. Only a deliberate quit (`prompt_input_exit` or `logout`) removes the window from the list; a session killed by a shutdown ends with a different reason.
- `restore` skips windows that are already open. If a directory no longer exists (for example something in `/tmp` after a reboot), it drops that entry and tells you. If a conversation was never saved because it had no messages, it starts a fresh `claude` instead.

When Claude exits cleanly, its window closes. If it exits with an error, the window stays open at a shell so you can read what happened.

## Moving existing sessions into tmux

```sh
ccs orphans        # Claude sessions running outside tmux, and whether each is busy or idle
ccs migrate -n     # dry run
ccs migrate        # move every idle one
```

`migrate` reads which conversation each process is on from `~/.claude/sessions/<pid>.json`, so even several sessions in the same directory each come back on the right conversation. For each one, it stops the old process cleanly, waits for it to exit, and reopens the conversation in a new window. It skips sessions that are busy and the session you run it from. Text typed into a prompt but not yet sent is lost; everything that was sent is kept.

The old terminal windows stay open at a shell prompt afterwards, and you can close them.

## Updating Claude Code

A running session stays on the version it started with. After an update, restart them all:

```sh
ccs restart -n     # dry run
ccs restart        # restart every idle session that's on another version
ccs restart -a     # also restart those already on the installed version
```

Each session is stopped cleanly, then resumed on the same conversation in the same window. As well as sessions already on the installed version, `restart` skips any that are busy or waiting for you, and the one you run it from. Give it PIDs to restart only those sessions, whatever version they're on. It only covers the `claude` tmux session; `ccs migrate` restarts the ones outside tmux as it moves them.

Text typed into a prompt but not yet sent is lost, and so are command-line options you started a session with, such as `--model`.

## A desktop shortcut

`ccs attach` is all a keyboard shortcut needs: it attaches to the `claude` session, restoring your windows first if there's no session yet, such as after a reboot. Point your window manager or desktop at a terminal running it, for example `kitty -e ccs attach` or `gnome-terminal -- ccs attach`.

With a tiling window manager, you'll usually want the shortcut to jump to the Claude terminal if it's already open, and only start one otherwise. In i3 or Sway, give the terminal its own window class and focus by that class:

```
# ~/.config/i3/config
bindsym $mod+grave exec --no-startup-id \
    i3-msg -q '[class="^ccs$"] focus' || kitty --class ccs -e sh -c 'ccs attach || ccs ~'
```

`i3-msg` fails when no window matches, so a new terminal starts only when there isn't one already. The `|| ccs ~` fallback opens a first window in your home directory when there's nothing to restore. For Sway, use `swaymsg` and `app_id` instead of `i3-msg` and `class`. Other terminals have their own options for setting the class, for example `alacritty --class ccs` or `wezterm start --class ccs`.

## tmux settings

When `ccs` creates the `claude` session, it applies a few tmux settings that are built into the script. They:

- sets a short `escape-time`, so pressing Esc to interrupt Claude feels immediate
- turns on `extended-keys`, so `Shift+Enter` works
- sets true colour and a 50,000-line scrollback
- adds the status markers to the window list
- binds `prefix + g` to the picker popup

These are global tmux options, so they also apply to your other tmux sessions on the same server. The markers only appear on windows `ccs` created.

To see exactly what's applied, look at `tmux_conf()` in the script. To use your own settings instead, set `CCS_TMUX_CONF=/path/to/file`. Set `CCS_TMUX_CONF=none` to apply nothing, for example if your `~/.tmux.conf` already covers it. Without the built-in settings you lose the status markers in the tab bar and the `prefix + g` binding, unless your own file sets them.

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `CCS_SESSION` | `claude` | Name of the tmux session |
| `CCS_CLAUDE` | `claude` | Command used to start Claude Code |
| `CCS_STATE_DIR` | `~/.local/state/ccs` | Where the restore list is kept |
| `CCS_TMUX_CONF` | (built in) | tmux settings to load when creating the session: a file path, or `none` |
| `CCS_DEBUG_LOG` | (unset) | If set to a file, the hooks log every payload Claude Code sends them |

## Troubleshooting

Start with `ccs doctor`:

```
dependencies
  ok    tmux 3.6
  ok    jq-1.8.1
  ok    flock
  ok    fzf 0.67.0
  ok    git version 2.53.0
  ok    claude 2.1.341 (Claude Code)
install
  ok    ccs on PATH: /home/you/.local/bin/ccs
  ok    hooks: all 7 in /home/you/.claude/settings.json
  ok    hooks run /home/you/.local/bin/ccs
state
  ok    tmux session 'claude': 5 windows
  ok    restore list: /home/you/.local/state/ccs/sessions.tsv (5 windows)

everything looks good
```

It exits with an error if anything is broken, and tells you how to fix most problems. It also points out windows in the `claude` session that weren't opened by `ccs`, since those won't come back after a reboot.

If the status markers or restore don't behave as you expect, set `CCS_DEBUG_LOG` to a file and restart a Claude session to see exactly what the hooks receive.

## Limitations

- **One view at a time, for now.** Every terminal attached to the `claude` session shows the same window. Side-by-side viewing across terminals, using a linked tmux session that shares the same windows, is planned (`ccs view`).
- **No pane support yet.** `ccs` keeps each project's directory, status and conversation per *window*, so a project has to stay in its own window. If you move one into another window with `join-pane`, the two projects' status markers will overwrite each other, and the moved project will drop off the restore list.
- **Running programs don't survive a reboot.** Only the Claude conversations come back.
- **Closing from tmux directly.** A window closed with tmux's own commands (rather than `/exit`, `Ctrl-x` or `ccs done`) drops off the restore list the next time any session finishes a turn.

## Development

```sh
make lint    # bash -n plus shellcheck
make test    # smoke test against your installed tmux
```

`make lint` runs the same pinned shellcheck version (in Docker) as the GitHub Actions check that runs on every pull request. Without Docker, it falls back to your local `shellcheck`.

`make test` runs `tests/smoke.sh`, which exercises opening windows, the hooks, the picker's list, `done`, `save`, `restore` and `restart`. It runs on its own private tmux server, so it's safe to run while you're using `ccs`. GitHub Actions runs it on every pull request too, with Ubuntu's tmux. Different tmux versions format their output differently, and that has broken `ccs` before, so run it against any tmux version you want to support.

## License

MIT
