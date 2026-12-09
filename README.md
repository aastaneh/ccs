# ccs — Claude Code Sessions

Keep all your [Claude Code](https://claude.com/claude-code) sessions in one tmux session, one window per project, and see at a glance which ones are waiting for you.

```
[claude] 0:bodhi ✓  1:cm-ansible …  2:ravenetes ●  3:opsreportcard ✓  4:api ✓
```

If you run Claude Code in a lot of projects at once, you end up with a dozen terminal windows scattered across your desktop, and you have to check each one to find out whether it's working, finished or stuck on a permission prompt. `ccs` replaces those windows with:

- **One tmux session called `claude`, with a window per project.** Run `ccs` in a project directory to open that project's window, or jump to it if it's already open.
- **Status markers driven by Claude Code hooks.** Every window shows whether Claude is working (`…`), finished (`✓`) or waiting for you (`●`). These come from Claude Code's own hooks rather than from reading the screen, so they're exact.
- **A picker.** `ccs pick` (or `prefix + g` inside tmux) lists every session with the waiting ones first, plus its git branch, how long since it was last active, and a live preview of its output.
- **Restore after a reboot.** Any window you didn't close on purpose comes back with `ccs restore`, resumed on the same conversation.
- **Migration.** `ccs migrate` moves Claude sessions already running in other terminals into tmux without losing their conversations.

It's a single bash script of about 400 lines on top of tmux, fzf and jq. It doesn't replace your terminal or your multiplexer.

## Requirements

- tmux 3.2 or later
- bash 4 or later, `flock` (from util-linux), [fzf](https://github.com/junegunn/fzf) and [jq](https://jqlang.github.io/jq/)
- Claude Code
- Optional: git (for showing branches in the picker), and i3 plus kitty for the window-manager shortcut

It's developed on Linux. Apart from the optional i3 shortcut, nothing in it is Linux-specific.

## Install

1. Put `ccs` on your PATH. Keep `tmux.conf` next to the real script, because `ccs` reads it from the same directory:

   ```sh
   git clone https://github.com/<you>/ccs ~/src/ccs
   ln -s ~/src/ccs/ccs ~/.local/bin/ccs
   ```

2. Add the status hooks to `~/.claude/settings.json`. Merge them into any `hooks` you already have:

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

   The hooks do nothing in Claude sessions that `ccs` didn't start, and exit in a few milliseconds.

3. Optional, for i3: add a keybinding that focuses the Claude terminal, or opens one (restoring your windows first if there's no `claude` session yet):

   ```
   bindsym $mod+grave exec --no-startup-id ~/.local/bin/ccs i3
   ```

## Usage

| Command | What it does |
|---|---|
| `ccs [dir]` | Open the Claude window for `dir` (default: the current directory), or jump to it if it's open. A new window resumes the directory's most recent conversation (`claude --continue`) |
| `ccs new [dir]` | Open an extra window for `dir` with a fresh conversation |
| `ccs pick` | Picker over all windows. Enter switches, `Ctrl-x` closes a window for good, `Ctrl-r` refreshes |
| `ccs ls` | List windows with their status, branch and age |
| `ccs attach` | Attach to the `claude` session (opens the picker if you're already inside tmux) |
| `ccs done [window]` | Close a window for good (default: the current window) |
| `ccs restore [-n]` | Reopen windows that were open before a reboot or crash (`-n` shows what it would do) |
| `ccs save` | Record every open window's conversation for restore |
| `ccs orphans` | List Claude sessions running outside tmux |
| `ccs migrate [-n] [PID...]` | Move those sessions into tmux, resuming each one's exact conversation |
| `ccs i3` | Focus the Claude terminal in i3, or open one |

Inside tmux, `prefix + g` opens the picker in a popup.

### Status markers

| Marker | Meaning | Set by |
|---|---|---|
| `●` red | Waiting for you: a permission prompt or a question | `Notification`, `PreToolUse` on `AskUserQuestion` |
| `…` yellow | Working | `UserPromptSubmit`, `PostToolUse` |
| `✓` green | Finished its turn | `Stop` |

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

## tmux settings

When `ccs` creates the `claude` session, it loads `tmux.conf` from its own directory. That file:

- sets a short `escape-time`, so pressing Esc to interrupt Claude feels immediate
- turns on `extended-keys`, so `Shift+Enter` works
- sets true colour and a 50,000-line scrollback
- adds the status markers to the window list
- binds `prefix + g` to the picker popup

These are global tmux options, so they also apply to your other tmux sessions on the same server. The markers only appear on windows `ccs` created.

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `CCS_SESSION` | `claude` | Name of the tmux session |
| `CCS_CLAUDE` | `claude` | Command used to start Claude Code |
| `CCS_STATE_DIR` | `~/.local/state/ccs` | Where the restore list is kept |
| `CCS_TERMINAL` | `kitty` | Terminal that `ccs i3` opens |
| `CCS_I3_CLASS` | `ccs` | Window class that `ccs i3` uses to find its terminal |
| `CCS_DEBUG_LOG` | (unset) | If set to a file, the hooks log every payload Claude Code sends them |

## Limitations

- **One view at a time, for now.** Every terminal attached to the `claude` session shows the same window. Side-by-side viewing across terminals, using a linked tmux session that shares the same windows, is planned (`ccs view`).
- **No pane support yet.** `ccs` keeps each project's directory, status and conversation per *window*, so a project has to stay in its own window. If you move one into another window with `join-pane`, the two projects' status markers will overwrite each other, and the moved project will drop off the restore list.
- **Running programs don't survive a reboot.** Only the Claude conversations come back.
- **Closing from tmux directly.** A window closed with tmux's own commands (rather than `/exit`, `Ctrl-x` or `ccs done`) drops off the restore list the next time any session finishes a turn.

## License

MIT
