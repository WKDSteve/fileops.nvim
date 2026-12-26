# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in fileops.nvim and where to read
more. How to use the commands is in [commands.md](commands.md).

- [Arguments and operations](#arguments-and-operations)
- [Safety](#safety)
- [Events and automatic features](#events-and-automatic-features)
- [Family plugins](#family-plugins)

## Arguments and operations

| Term | Meaning here | More |
| --- | --- | --- |
| **`!`** | Overrides the safety checks: the existing-file guard and the confirmation for a modified buffer. | [commands.md](commands.md) |
| **`%`** | An explicit "current file". It is implied when left out. | [commands.md](commands.md) |
| **`write`, `saveas`, `writeto`** | `write` names the buffer and writes it, `saveas` saves it under another name, `writeto` writes a copy and keeps the name. | [commands.md](commands.md#file-write-path) |
| **`rename`, `move`** | Both rename on disk and update the buffer name. `rename` reads the buffer from disk again, `move` keeps content and undo history as they are. | [commands.md](commands.md#file-move--dest) |
| **`duplicate`, `copy`** | Both copy the file. `duplicate` opens the copy, `copy` does not. | [commands.md](commands.md#file-duplicate--dest) |
| **Cycling** | `next`, `prev`, `first` and `last` step through the files of a directory, by default that of the buffer (`cycle.root`). | [NAVIGATION.md](FEATURES/NAVIGATION.md#directory-cycling-nextprevfirstlast) |
| **Open target** | Where a file opens: current window, split, vsplit, tab or background. | [commands.md](commands.md#target-values) |
| **Bulk rename** | Renames all files of one directory with a Lua pattern, after a preview and a confirmation. A Lua pattern is not a glob. | [BULK.md](FEATURES/BULK.md#bulk-rename) |
| **`cd` scope** | What `:File cd` changes: the window (`:lcd`, default), the tab (`:tcd`) or Neovim as a whole (`:cd`). | [commands.md](commands.md#file-cd-scope) |

## Safety

| Term | Meaning here | More |
| --- | --- | --- |
| **Trash / permanent** | `delete.mode`: by default a deleted file goes to the recycle bin of the system, `permanent` removes it for good. | [configuration.md](configuration.md) |
| **Git-aware** | Opt-in (`git_aware.enable`). Tracked files are only noted in the message, or handled with `git mv` and `git rm` when `warn_only = false`. | [SAFETY.md](FEATURES/SAFETY.md#git-aware-mutation) |
| **Sharing violation** | `EBUSY`, `EPERM` or `EACCES` because a process holds the file open. The operation is retried with a growing pause (`retry`). | [SAFETY.md](FEATURES/SAFETY.md#sharing-violation-retry) |
| **Lock diagnosis** | `:File lockinfo` tries whether the file can be renamed now and, on Windows, names the process that holds it. | [SAFETY.md](FEATURES/SAFETY.md#lock-diagnosis-file-lockinfo) |
| **libuv** | The I/O library of Neovim. The plugin does its file operations through it, not through a shell (trashing excepted). | [libuv](https://libuv.org/) |

## Events and automatic features

| Term | Meaning here | More |
| --- | --- | --- |
| **`User FileopsChanged`** | The autocommand event after every operation that changed the file tree, with action and path. | [autocommands.md](autocommands.md#user-fileopschanged) |
| **`User FileopsRetry`** | The event before each new attempt, so that a plugin can close its own handle on the file. | [autocommands.md](autocommands.md#user-fileopsretry) |
| **`auto_mkdir`** | Creates missing parent directories before a buffer is written. | [autocommands.md](autocommands.md) |
| **`on_hold`** | Opt-in preview of what the current line said before, shown when the cursor rests. | [autocommands.md](autocommands.md#on_hold) |
| **Conflict marks** | Highlighting of unresolved Git conflict markers (`conflict_marks`). | [autocommands.md](autocommands.md#conflict_marks) |

## Family plugins

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, keymaps, notifications, file primitives, trash. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Its `ui.kit` draws the confirmations and the prompts for a missing path or a rename pattern, and its context menu shows the file entries. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
