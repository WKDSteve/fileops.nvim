---@meta
---@module 'fileops.@types'

---@alias FileOps.OpenTarget "replace"|"current"|"split"|"vsplit"|"tab"|"background"
---@alias FileOps.CycleRoot  "buffer_dir"|"cwd"|"buffer_dir_recursive"|"cwd_recursive"
---@alias FileOps.Direction  "next"|"prev"
---@alias FileOps.CdScope    "window"|"tab"|"global"

---@class FileOps.CycleConfig
---@field open_target?         FileOps.OpenTarget   How to open the target file.
---@field keep_focus?          boolean              Return focus to origin window after split.
---@field include_hidden?      boolean              Include dot-files.
---@field wrap?                boolean              Wrap at directory boundary.
---@field follow_symlinks?     boolean              Resolve symlinks for comparisons.
---@field root?                FileOps.CycleRoot    Which directory to list; the "_recursive" variants also walk subdirectories (symlinked dirs are never descended into).
---@field confirm_on_modified? boolean              Prompt when current buffer is modified.
---@field discard?             boolean              Read the file again over unsaved changes (":File! open").
---@field case_insensitive?    boolean              Sort and compare paths case-insensitively.
---@field pattern?             string|nil           Glob filter (e.g. "*.lua") applied to file names; matched via `vim.fn.glob2regpat`. Default: nil (no filter).

---@class FileOps.CdConfig
---@field scope?             FileOps.CdScope  cd scope: window (lcd), tab (tcd), global (cd).
---@field refresh_explorers? boolean          Refresh neo-tree/nvim-tree/netrw after cd.

---@class FileOps.ExplorerConfig
---@field refresh_on_change? boolean  Refresh neo-tree/nvim-tree after any file op that changes the tree (create/rename/move/duplicate/copy/delete). Default: true. Also emits a `User FileopsChanged` autocmd regardless of this setting.

---@alias FileOps.DeleteMode "permanent"|"trash"

---@class FileOps.DeleteConfig
---@field mode?              FileOps.DeleteMode  "trash" (OS trash/recycle bin, cross-platform via lib.nvim.fs.trash) or "permanent" (fs_unlink, no undo). Default: "trash".
---@field on_before_delete?  fun(path: string): boolean|nil  Called before deletion; return `false` to abort. Default: nil.

---@class FileOps.GitAwareConfig
--- Warns (or, opt-in, uses `git mv`/`git rm`) when rename/move/duplicate/copy/delete
--- act on a git-tracked file. Tracked-ness is checked synchronously via `git ls-files`.
---@field enable?    boolean  Master switch. Default: false (opt-in — shells out to git).
---@field warn_only? boolean  true: just note tracked-ness in the result message, still use libuv. false: use `git mv`/`git rm` for tracked files (delete only applies this when `delete.mode == "permanent"`). Default: true.
---@field git_cmd?   string   Git executable to use. Default: "git".

---@class FileOps.SessionCompatConfig
--- After `:File rename`/`:File move`, resave the active `:mksession` session
--- (`v:this_session`) so it doesn't keep pointing at the old path. No-op when
--- no session is active. Other session managers (possession.nvim,
--- sessions.nvim, ...) can hook the `User FileopsChanged` autocmd instead.
---@field enable? boolean  Master switch. Default: true.

---@class FileOps.RetryConfig
--- How hard rename/move/copy/delete retry a *transient sharing* failure
--- (`EBUSY`/`EPERM`/`EACCES`). On Windows those are routinely returned for a
--- file another process has open without `FILE_SHARE_DELETE` — an AV scanner,
--- the search indexer, OneDrive, a directory watcher — and the file is
--- perfectly renameable a moment later. On POSIX they mean what they say, so
--- retrying is off by default there.
---@field attempts?   integer  Total tries, including the first. Default: 6 on Windows, 1 elsewhere.
---@field backoff_ms? integer  Base delay; doubles each round (60/120/240/…). Default: 60.

---@class FileOps.KeymapLhs
---@field next_replace?    string|false  Next file, replace buffer.
---@field prev_replace?    string|false  Previous file, replace buffer.
---@field next_current?    string|false  Next file, edit in-place.
---@field prev_current?    string|false  Previous file, edit in-place.
---@field next_background? string|false  Next file, load into buffer list only.
---@field prev_background? string|false  Previous file, load into buffer list only.
---@field next_vsplit?     string|false  Next file, vertical split.
---@field prev_vsplit?     string|false  Previous file, vertical split.
---@field next_filtered?   string|false  Next file matching a prompted glob.
---@field prev_filtered?   string|false  Previous file matching a prompted glob.
---@field delete?          string|false  Delete current file + close buffer.
---@field delete_force?    string|false  Delete + force-close even with unsaved changes (the `:File! delete` form).
---@field path?            string|false  Copy the current path to the clipboard.
---@field cd?              string|false  cd to the current file's directory.
---@field info?            string|false  Show file info.
---@field lockinfo?        string|false  Diagnose which process locks this file.
---@field bulk_rename?     string|false  Bulk rename in this directory (prompts for pattern + replacement, then previews and asks).

---@class FileOps.KeymapConfig
---@field enable? boolean          Master switch for all keymaps; `false` (or `keymaps = false`) binds none.
---@field cycle?  boolean          Master switch: register cycle (next/prev) keymaps.
---@field delete? boolean          Master switch: register delete-current-file keymap.
---@field lhs?    FileOps.KeymapLhs  Per-key lhs overrides; `false` disables a single key.

---@class FileOps.AutoMkdirConfig
---@field enable?                boolean  Auto-create parent dirs on BufWritePre. Default: true.
---@field skip_remote?           boolean  Skip remote/URL-style buffers (e.g. scheme://). Default: true.
---@field detect_remote_pattern? string   Lua pattern to detect remote buffers. Default: "^%w%w+:[\\/][\\/]".

---@alias FileOps.OnHoldMode
---| '"n"'  # Normal mode
---| '"v"'  # Visual mode
---| '"i"'  # Insert mode

---@class FileOps.OnHoldConfig
--- Ambient, mode-aware line-diff preview on CursorHold/CursorHoldI. Prefers
--- gitsigns' `preview_hunk_inline()`; falls back to rendering the previous
--- committed content of the current line as EOL/right-aligned virtual text.
---@field enable?               boolean  Master switch for this feature. Default: false (opt-in).
---@field modes?                (FileOps.OnHoldMode|string)[]|string|nil  Mode filter (any combination, e.g. "nv") or array. Default: nil (Normal+Visual).
---@field events_override?      string[]|nil  Fully replace the auto-mapped events, e.g. { "CursorHold", "CursorHoldI" }.
---@field delay?                integer|nil  Extra debounce (ms) beyond 'updatetime'. Default: 3000.
---@field throttle_ms?          integer|nil  Min time (ms) between triggers per window. Default: 1200.
---@field git_cmd?              string|nil  Git executable to use. Default: "git".
---@field ignore_buftypes?      string[]|nil  Skip these buftypes. Default: { "nofile", "prompt", "terminal" }.
---@field only_tracked?         boolean|nil  Skip files not tracked by git. Default: true.
---@field require_clean_buffer? boolean|nil  Skip if buffer has unsaved changes. Default: false.
---@field prefix?               string|nil  Prefix before the fallback EOL preview. Default: "previous: ".
---@field right_align?          boolean|nil  Place virt_text right-aligned instead of eol. Default: false.
---@field max_len?              integer|nil  Truncate fallback preview to this many characters. Default: 160.
---@field hl_prev?              string|nil  Highlight group for fallback preview text. Default: "Comment".
---@field virt_priority?        integer|nil  Extmark virt_text priority. Default: 1000.
---@field prefer_inline?        boolean|nil  Prefer gitsigns.preview_hunk_inline() when available. Default: true.
---@field restore_view?         boolean|nil  Save/restore winsaveview()+cursor around the inline preview. Default: true.

---@class FileOps.ConflictMarksConfig
--- Highlight Git conflict markers (<<<<<<< / ======= / >>>>>>>) per-window.
---@field enable? boolean     Master switch for this feature. Default: true.
---@field hl_a?   string|nil  Highlight group for "<<<<<<<" lines. Default: "DiffDelete".
---@field hl_b?   string|nil  Highlight group for "=======" separator. Default: "DiffChange".
---@field hl_c?   string|nil  Highlight group for ">>>>>>>" lines. Default: "DiffAdd".

---@class FileOps.GitsuiteEventsConfig
--- Refresh open explorers on gitsuite.nvim's `User GitsuiteBranchSwitched`/
--- `GitsuiteConflictsResolved` events (GS-25). No dependency either way --
--- these autocmds simply never fire without gitsuite.nvim installed.
---@field enable? boolean  Master switch for this feature. Default: true.

---@class FileOps.IntegrationsConfig
---@field ui_menu? boolean  Let ui.nvim's right-click menu (`ui.menu`) compose the File fly-out. Default: true.

---@class FileOps.Config
---@field integrations?   FileOps.IntegrationsConfig   Which hosts may drive this plugin (`ui_menu`).
---@field cycle?          FileOps.CycleConfig          File-cycle options.
---@field cd?             FileOps.CdConfig             Change-directory options.
---@field explorer?       FileOps.ExplorerConfig       Tree-explorer refresh options.
---@field delete?         FileOps.DeleteConfig         Delete-mode and pre-delete hook options.
---@field git_aware?      FileOps.GitAwareConfig       Git-tracked-file warnings/git mv/git rm (default: disabled; opt-in).
---@field session_compat? FileOps.SessionCompatConfig  Resave the active :mksession session after rename/move (default: enabled).
---@field retry?          FileOps.RetryConfig          Retry budget for transient Windows sharing violations on rename/move/copy/delete.
---@field keymaps?        FileOps.KeymapConfig|boolean Keymap registration flags.
---@field commands?       boolean                      Register all user commands (default: true).
---@field auto_mkdir?     FileOps.AutoMkdirConfig      Auto-create parent dirs before writing (default: enabled).
---@field on_hold?        FileOps.OnHoldConfig         Ambient CursorHold line-diff preview (default: disabled; opt-in).
---@field conflict_marks? FileOps.ConflictMarksConfig  Conflict-marker highlighting (default: enabled).
---@field gitsuite_events? FileOps.GitsuiteEventsConfig Explorer refresh on gitsuite.nvim post-action events (default: enabled).

return {}
