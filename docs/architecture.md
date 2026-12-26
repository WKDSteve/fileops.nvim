# Architecture

```
lua/fileops/
  init.lua              Public API + setup()
  config/
    init.lua             Merge user opts over DEFAULTS, expose get()
    DEFAULTS.lua          Immutable default configuration
  @types/init.lua        LuaLS type annotations
  bindings/
    init.lua              Orchestrates usrcmds + keymaps + autocmds
    usrcmds.lua           Single :File command with subcommand dispatch
    bulk_confirm.lua      Bulk-rename preview + dialog, shared by the command
                          and the bulk_rename keymap
    cd.lua                `:File cd` and the cd keymap (cd.scope,
                          cd.refresh_explorers)
    keymaps.lua           Per-key configurable keymap registrations (the
                           which-key group labels are a field of the spec)
    delete_confirm.lua    Unsaved-changes question + delete, shared by the
                          command and the delete keys
    autocmds.lua           auto_mkdir/on_hold/conflict_marks/gitsuite_events
                          registration
  integrations/
    menu.lua               Context-menu entries
    filetree_assets.lua    Orphaned-assets question (filetree.nvim)
  health.lua             :checkhealth fileops
  util/
    notify.lua            "[fileops] " prefixed notifier; upgrades to
                           lib.nvim.notify when lib.nvim is installed
    git.lua                Argv-only git helpers (is_tracked/mv/rm) for git_aware,
                           plus is_tracked_async
    entries.lua            Entries of a folder, read under exactly its name
    excmd.lua              File-taking Ex commands run on the path as given
                           (nvim_cmd with magic.file = false), so an already
                           resolved path is not expanded a second time; cd into
                           exactly the folder given
    origin.lua             The buffer/window a prompt was opened for
    rebuffer.lua           Re-points other buffers of a renamed/moved file
  ops/
    cycle.lua              Directory listing, indexing, navigation, open_path,
                            jump_edge (first/last)
    file.lua               Create/rename/move/duplicate/copy/delete/touch/
                            info/copy_path operations
    bulk.lua                Bulk-rename plan (pure) + execute
  features/
    on_hold.lua             Ambient CursorHold line-diff preview
    conflict_marks.lua      Conflict-marker highlighting
    save_prompt.lua         `:File save`: ask for name and folder
plugin/
  fileops.lua        Load guard
docs/
  BINDINGS.md             Cheatsheet of every keymap, user command, autocmd
TESTS/                    Headless spec suite (see TESTS/README.md)
```

File operations use `vim.uv` (libuv) — no shell, no injection risk, fully
cross-platform; trashing a file (lib.nvim's trash helper, a system program)
and the opt-in git commands are the exceptions. `lib.nvim` is a **required** dependency (see
[Requirements](installation.md#requirements)): it supplies the `:File`
command layer (`lib.nvim.bindings.usercmd.composer`), the injection-safe file
primitives behind create/rename/duplicate/delete (`lib.nvim.cross.fs.mutate`),
and background buffer opening (`lib.nvim.buffer.open_background`). Only
notifications are a genuinely soft, cosmetic fallback: if `lib.nvim.notify`
is present it is used for styling; otherwise fileops.nvim falls back to
plain `vim.notify`.
