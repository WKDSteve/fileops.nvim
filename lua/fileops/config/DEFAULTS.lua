---@module 'fileops.config.DEFAULTS'
---Immutable default configuration. Deep-merged with user opts in config/init.lua.

-- Retrying a sharing violation only pays off on Windows, where it is usually
-- a scanner/indexer/watcher holding the file for a moment. See FileOps.RetryConfig.
local is_windows = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1

---@type FileOps.Config
return {
  cycle = {
    open_target = "replace",
    keep_focus = true,
    include_hidden = false,
    wrap = true,
    follow_symlinks = true,
    root = "buffer_dir",
    confirm_on_modified = true,
    case_insensitive = true,
  },
  cd = {
    scope = "window", -- "window" (lcd) | "tab" (tcd) | "global" (cd)
    refresh_explorers = true, -- refresh neo-tree/nvim-tree/netrw after cd
  },
  explorer = {
    refresh_on_change = true, -- refresh neo-tree/nvim-tree after any file op
    -- (create/rename/move/duplicate/copy/delete)
  },
  delete = {
    -- "trash" (OS trash/recycle bin, cross-platform via lib.nvim.fs.trash) is
    -- the safer default; "permanent" (fs_unlink, no undo) is opt-in.
    mode = "trash", -- "trash" | "permanent"
    on_before_delete = nil, -- fun(path: string): boolean|nil — return false to abort
  },
  git_aware = {
    enable = false, -- master switch (opt-in — shells out to git); warns/uses git for tracked files
    -- on rename/move/duplicate/copy/delete
    warn_only = true, -- true: just note tracked-ness in the result message, still use libuv
    -- false: use `git mv`/`git rm` instead of libuv for tracked files
    git_cmd = "git", -- git executable to use
  },
  retry = {
    -- 6 tries with a doubling 60ms backoff spends at most ~1.9s before giving
    -- up — long enough to outlast a scanner pass, short enough that a genuinely
    -- locked file still reports back while you're looking at the screen.
    attempts = is_windows and 6 or 1,
    backoff_ms = 60,
  },
  -- Which hosts may drive this plugin. `ui_menu = false` keeps ui.nvim's
  -- right-click menu (ui.menu) from composing the File fly-out; the entries
  -- stay available to any other host through `items()`.
  integrations = {
    ui_menu = true,
  },
  session_compat = {
    enable = true, -- after rename/move, resave the active `:mksession` session
    -- (v:this_session) so it doesn't point at a stale path;
    -- no-op when no session is active. Other session managers
    -- (possession.nvim, sessions.nvim, ...) can hook the
    -- `User FileopsChanged` autocmd instead (see explorer.*).
  },
  keymaps = {
    -- `false` (or `keymaps = false`) binds no keymap at all; the actions stay declared.
    enable = true,
    cycle = true,
    delete = true,
    -- Individual lhs overrides. Set any entry to `false` to disable just that
    -- one keymap, or to a different string to remap it. Master switches above
    -- still gate the whole family.
    lhs = {
      next_replace = "<leader>nf",
      prev_replace = "<leader>pf",
      next_current = "<leader>nl",
      prev_current = "<leader>pl",
      next_background = "<leader>nF",
      prev_background = "<leader>pF",
      next_vsplit = "<leader>nv",
      prev_vsplit = "<leader>pv",
      delete = "<leader>fD",

      -- Unset by default. These actions were reachable only as `:File …`
      -- subcommands; making a key *possible* is a different thing from
      -- claiming one, so nothing new is bound unless you name it.
      --
      --   next_filtered / prev_filtered  prompt for a glob, then cycle within it
      --                                  (`:File next *.lua` as a key)
      --   delete_force                   the `:File! delete` form
      --   path / cd / info / lockinfo    the matching `:File` subcommands
      --   bulk_rename                    prompts for pattern + replacement, then
      --                                  previews and asks like `:File bulk rename`
      --
      -- next_filtered = "<leader>ng",
      -- prev_filtered = "<leader>pg",
      -- delete_force  = "<leader>fX",
      -- path          = "<leader>fp",
      -- cd            = "<leader>fd",
      -- info          = "<leader>fi",
      -- lockinfo      = "<leader>fl",
      -- bulk_rename   = "<leader>fR",
    },
  },
  commands = true,
  auto_mkdir = {
    enable = true,
    skip_remote = true,
    detect_remote_pattern = "^%w%w+:[\\/][\\/]", -- e.g. "ssh://", "http://", "file://" (both slash styles)
  },
  on_hold = {
    enable = false, -- master switch for this feature; opt-in explicitly in your setup() spec
    modes = "n", -- "n"|"v"|"i" (any combination) or array; nil = n+v
    delay = 3000, -- extra debounce (ms) beyond 'updatetime'
    throttle_ms = 1200, -- min time (ms) between triggers per window
    git_cmd = "git", -- git executable to use
    ignore_buftypes = { "nofile", "prompt", "terminal" },
    only_tracked = true, -- skip files not tracked by git
    require_clean_buffer = false, -- skip if buffer has unsaved changes
    prefix = "previous: ", -- prefix before fallback EOL preview text
    right_align = false, -- place virt_text right-aligned instead of eol
    max_len = 160, -- truncate fallback preview to this many characters
    hl_prev = "Comment", -- highlight group for fallback preview text
    virt_priority = 1000, -- extmark virt_text priority
    prefer_inline = true, -- prefer gitsigns.preview_hunk_inline() when available
    restore_view = true, -- save/restore winsaveview()+cursor to avoid scroll jumps
    events_override = nil, -- fully override auto-mapped events
  },
  conflict_marks = {
    enable = true,
    hl_a = "DiffDelete", -- "<<<<<<<" lines
    hl_b = "DiffChange", -- "=======" separator
    hl_c = "DiffAdd", -- ">>>>>>>" lines
  },
  gitsuite_events = {
    enable = true, -- refresh explorers on gitsuite.nvim's branch-switch/conflict-resolved events
  },
}
