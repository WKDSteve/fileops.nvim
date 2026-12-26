# Lua API

```lua
local fileops = require("fileops")

fileops.next(opts?, count?)          -- :File next equivalent
fileops.prev(opts?, count?)          -- :File prev equivalent
fileops.first(opts?)                 -- :File first equivalent
fileops.last(opts?)                  -- :File last equivalent
fileops.open(opts?)                  -- :File open equivalent
fileops.copy_path(mode?)             -- :File path equivalent
fileops.diagnose_lock(cb?, path?) -- :File lockinfo equivalent (async; cb(ok, report))
fileops.info()                       -- :File info equivalent
fileops.save(bufnr?, on_done?)       -- :File save ([No Name]: asks for name + folder)
fileops.save_as_prompt(bufnr?, on_done?) -- the name + folder prompt, for any buffer
fileops.new_file(path, opts?)        -- :File new
fileops.touch(path)                  -- :File touch
fileops.rename(path, opts?)          -- :File rename
fileops.move(path, opts?)            -- :File move
fileops.duplicate(path, opts?)       -- :File duplicate
fileops.copy(path, opts?)            -- :File copy
fileops.delete_current(opts?)        -- :File delete (opts.mode, else the configured delete.mode)
fileops.cd_here(opts?)               -- :File cd
```

See [Command reference](commands.md) for the behaviour of each subcommand. The
file functions do not behave exactly like it: they use only the `opts` you
pass, not your `setup()` options (the exceptions: `next`/`prev`/`first`/`last`/`open`
merge over `cycle`, and `delete_current` reads `delete.mode` and
`delete.on_before_delete`), and they never ask a question.

- `delete_current(opts)` takes `opts.mode`, and without one your `delete.mode`
  (default: the trash). Your `delete.on_before_delete` can veto it, as for
  `:File delete`; a hook passed in `opts` takes its place. It refuses a modified buffer unless `opts.force`.
- `rename`/`move`/`duplicate`/`copy` are not git-aware, do not resave the
  session and overwrite only with `opts.bang`, unless you pass `git_aware`,
  `session_compat` and so on.
- `cd_here(opts)` takes `opts.scope = "lcd"` (default), `"tcd"` or `"cd"` --
  not the `window`/`tab`/`global` words of `:File cd` -- and ignores `cd.*`.
