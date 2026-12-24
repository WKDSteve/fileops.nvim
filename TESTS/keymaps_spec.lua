-- TESTS/keymaps_spec.lua — bindings/keymaps.lua: the named-action preset it
-- hands to lib.nvim's keymap registry, the two family switches, the per-key
-- overrides, and what each action's `rhs` actually does when invoked.
--
-- The registry answers with the list of declared actions (bound or not), so
-- the preset can be checked without reading `:map` output — and an action with
-- no key still shows up, which is exactly the distinction this module's header
-- makes between "switched off" and "does not exist".

local function spec(H)
  local eq, ok = H.eq, H.ok
  local fn = vim.fn
  local keymaps = require("fileops.bindings.keymaps")
  local config = require("fileops.config")

  ---@param entries table[]
  ---@return table<string, table>
  local function by_name(entries)
    local out = {}
    for _, e in ipairs(entries) do
      out[e.name] = e
    end
    return out
  end

  -- ── the default preset ───────────────────────────────────────────────────
  do
    local cfg = config.setup({})
    local entries = keymaps.setup(cfg)
    local actions = by_name(entries)

    for _, name in ipairs({
      "next_replace",
      "prev_replace",
      "next_current",
      "prev_current",
      "next_background",
      "prev_background",
      "next_vsplit",
      "prev_vsplit",
      "next_filtered",
      "prev_filtered",
      "delete",
      "delete_force",
      "path",
      "cd",
      "info",
      "lockinfo",
      "bulk_rename",
    }) do
      ok(actions[name] ~= nil, "the preset declares the action " .. name)
      ok(type(actions[name].rhs) == "function", name .. " has a callable rhs")
      ok(
        type(actions[name].desc) == "string" and actions[name].desc:find("fileops", 1, true) == 1,
        name .. "'s description is prefixed with the plugin name: " .. tostring(actions[name].desc)
      )
    end

    eq(entries[1].name, "next_replace", "the declared order is preserved (docs read top to bottom)")
    eq(actions.next_replace.lhs, "<leader>nf", "a configured key is bound to its action")
    eq(actions.delete.lhs, "<leader>fD", "…for every family")
    eq(actions.next_filtered.lhs, nil, "an action with no configured key is declared but unbound")
    eq(actions.bulk_rename.lhs, nil, "…and stays declared, so :checkhealth can report it")
    eq(actions.next_replace.mode, "n", "the preset binds in normal mode")

    -- The mapping really reached Neovim, not just the registry.
    local lhs = vim.keycode and vim.keycode("<leader>nf") or nil
    if lhs then
      local found = false
      for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
        if m.lhs == lhs then
          found = true
        end
      end
      ok(found, "the bound lhs is a real normal-mode mapping")
    end
  end

  -- ── no default key is the start of another one ─────────────────────────
  -- A key that is the start of a longer one waits 'timeoutlen' before it
  -- fires (the old `<leader>nf` / `<leader>nfn` pair did exactly that).
  do
    local cfg = config.setup({})
    local keys = {}
    for _, e in ipairs(keymaps.setup(cfg)) do
      if type(e.lhs) == "string" then
        keys[#keys + 1] = e.lhs
      end
    end
    local clashes = {}
    for _, a in ipairs(keys) do
      for _, b in ipairs(keys) do
        if a ~= b and b:sub(1, #a) == a then
          clashes[#clashes + 1] = a .. " < " .. b
        end
      end
    end
    eq(table.concat(clashes, ", "), "", "no default key is a prefix of another default key")
    local actions = by_name(keymaps.setup(cfg))
    eq(actions.next_current.lhs, "<leader>nl", "next_current moved off the nf prefix")
    eq(actions.prev_current.lhs, "<leader>pl", "prev_current moved off the pf prefix")
    eq(actions.next_vsplit.lhs, "<leader>nv", "next_vsplit is <leader>nv")
    eq(actions.prev_vsplit.lhs, "<leader>pv", "prev_vsplit is <leader>pv")
  end

  -- ── family switches ──────────────────────────────────────────────────────
  do
    local cfg = config.setup({ keymaps = { cycle = false } })
    local actions = by_name(keymaps.setup(cfg))
    eq(actions.next_replace.lhs, nil, "keymaps.cycle = false unbinds the whole cycle family")
    eq(actions.prev_vsplit.lhs, nil, "…every member of it")
    eq(actions.delete.lhs, "<leader>fD", "…and leaves the other families alone")
    ok(actions.next_replace ~= nil, "a switched-off family is still declared, not erased")

    -- The switch must not be written back into the live config: it would then
    -- be indistinguishable from a per-key opt-out on the next read.
    eq(
      config.get().keymaps.lhs.next_replace,
      "<leader>nf",
      "the family switch leaves the user's lhs table untouched"
    )

    cfg = config.setup({ keymaps = { delete = false } })
    actions = by_name(keymaps.setup(cfg))
    eq(actions.delete.lhs, nil, "keymaps.delete = false unbinds the delete family")
    eq(actions.delete_force.lhs, nil, "…including the forced form")
    eq(actions.next_replace.lhs, "<leader>nf", "…and leaves the cycle family alone")
  end

  -- ── per-key overrides ────────────────────────────────────────────────────
  do
    local cfg = config.setup({
      keymaps = {
        lhs = { next_replace = false, delete = "<leader>XX", bulk_rename = "<leader>fR" },
      },
    })
    local actions = by_name(keymaps.setup(cfg))
    eq(actions.next_replace.lhs, nil, "a single key set to false drops just that mapping")
    eq(actions.prev_replace.lhs, "<leader>pf", "…and its siblings keep theirs")
    eq(actions.delete.lhs, "<leader>XX", "a remapped key is bound where the user asked")
    eq(actions.bulk_rename.lhs, "<leader>fR", "an opt-in key with no default can be claimed")
  end

  -- ── what the actions do ──────────────────────────────────────────────────
  do
    local cfg = config.setup({})
    local actions = by_name(keymaps.setup(cfg))
    local dir = H.tmpdir()
    H.write_file(dir .. "a.lua", "-- a")
    H.write_file(dir .. "b.lua", "-- b")
    H.write_file(dir .. "c.lua", "-- c")

    -- cycle
    H.edit(dir .. "a.lua")
    actions.next_replace.rhs()
    eq(fn.expand("%:t"), "b.lua", "next_replace walks to the next file")
    actions.prev_replace.rhs()
    eq(fn.expand("%:t"), "a.lua", "prev_replace walks back")

    actions.next_background.rhs()
    eq(fn.expand("%:t"), "a.lua", "next_background does not move the current window")
    ok(
      fn.bufnr(fn.fnamemodify(dir .. "b.lua", ":p")) ~= -1,
      "…but the next file is on the buffer list"
    )

    vim.cmd("only")
    H.edit(dir .. "a.lua")
    actions.next_vsplit.rhs()
    eq(#vim.api.nvim_list_wins(), 2, "next_vsplit opens the next file in a vertical split")
    vim.wait(100)
    vim.cmd("only")

    -- A nameless buffer has no directory: the action warns instead of erroring.
    vim.cmd("enew")
    local warned = H.notifications(function()
      actions.next_replace.rhs()
    end)
    ok(H.notified(warned, "no file name"), "a cycle action on a nameless buffer explains itself")

    -- path / info / cd
    H.edit(dir .. "a.lua")
    actions.path.rhs()
    eq(
      fn.getreg('"'),
      fn.fnamemodify(dir .. "a.lua", ":p"),
      "the path action copies the absolute path"
    )

    local info = H.notifications(function()
      actions.info.rhs()
    end)
    ok(H.notified(info, "size:"), "the info action reports the file's stats")

    local prev_cwd = fn.getcwd()
    actions.cd.rhs()
    eq(
      vim.fs.normalize(fn.getcwd()),
      vim.fs.normalize(fn.fnamemodify(dir, ":p:h")),
      "the cd action changes directory to the buffer's folder"
    )
    vim.cmd("cd " .. fn.fnameescape(prev_cwd))

    -- lockinfo goes through the public entry point, which supplies the
    -- notify-based callback `ops.file.diagnose_lock` requires — calling the op
    -- bare (as an earlier version did) raised instead of reporting.
    local restore_lock = H.stub("lib.nvim.cross.fs.lock", {
      report = function(_, cb)
        cb({ "no holder found" })
      end,
    })
    local lock_out = H.notifications(function()
      actions.lockinfo.rhs()
    end)
    restore_lock()
    ok(H.notified(lock_out, "no holder found"), "the lockinfo action reports through notify")

    -- next_filtered prompts for a glob and remembers it for the next call.
    local prompts = {}
    local restore_kit = H.stub("ui.kit", {
      input = function(o)
        prompts[#prompts + 1] = { title = o.title, default = o.default }
        o.on_submit("*.lua")
      end,
    })
    H.write_file(dir .. "notes.md", "-- notes")
    H.edit(dir .. "notes.md")
    actions.next_filtered.rhs()
    eq(fn.expand("%:t"), "a.lua", "next_filtered navigates within the entered glob")
    eq(prompts[1].default, nil, "the first glob prompt starts empty")
    actions.prev_filtered.rhs()
    eq(prompts[2].default, "*.lua", "the next glob prompt is pre-filled with the last one used")

    -- An empty answer cancels rather than navigating with an empty pattern.
    restore_kit()
    restore_kit = H.stub("ui.kit", {
      input = function(o)
        o.on_submit("   ")
      end,
    })
    H.edit(dir .. "a.lua")
    actions.next_filtered.rhs()
    eq(fn.expand("%:t"), "a.lua", "a blank glob answer cancels the navigation")
    restore_kit()

    -- bulk_rename chains two prompts (pattern, then replacement), then goes
    -- through the preview and the dialog of `:File bulk rename`.
    local bdir = H.tmpdir()
    H.write_file(bdir .. "note_1.txt", "1")
    H.write_file(bdir .. "note_2.txt", "2")
    H.edit(bdir .. "note_1.txt")
    -- Headless: there is a UI as far as the dialog can tell, except where the
    -- no-UI path itself is checked.
    local real_list_uis = vim.api.nvim_list_uis
    local ui_attached = true
    vim.api.nvim_list_uis = function()
      return ui_attached and { {} } or {}
    end
    ---Press the key, answer both prompts, answer the dialog with `answer`.
    ---@param pattern string
    ---@param replacement string
    ---@param answer? string|integer  A choice or its index; nil leaves it open.
    ---@return table notes, string[] titles, table|nil asked
    local function press(pattern, replacement, answer)
      local titles, asked = {}, nil
      local replies = { pattern, replacement }
      local restore = H.stub("ui.kit", {
        input = function(o)
          titles[#titles + 1] = o.title
          o.on_submit(table.remove(replies, 1))
        end,
        confirm = function(o)
          asked = o
          if answer then
            o.on_answer(type(answer) == "number" and o.choices[answer] or answer)
          end
        end,
      })
      local notes = H.notifications(function()
        actions.bulk_rename.rhs()
      end)
      restore()
      return notes, titles, asked
    end

    local out, titles, asked = press("^note_", "memo_", nil)
    eq(#titles, 2, "bulk_rename asks for a pattern and a replacement")
    ok(titles[2]:find("^note_", 1, true) ~= nil, "…quoting the pattern in the second prompt")
    ok(asked ~= nil, "bulk_rename asks before renaming anything")
    ok(H.notified(out, "note_1.txt → memo_1.txt"), "…after previewing every planned rename")
    eq(fn.filereadable(bdir .. "note_1.txt"), 1, "an unanswered dialog renames nothing")

    -- The very dialog of the command, not a similar one.
    local from_cmd = nil
    require("fileops.bindings.usrcmds").register()
    local restore_cmd = H.stub("ui.kit", {
      confirm = function(o)
        from_cmd = o
      end,
    })
    local cmd_out = H.notifications(function()
      vim.cmd("File bulk rename ^note_ memo_")
    end)
    restore_cmd()
    eq(asked and asked.question, from_cmd.question, "the key asks the command's question")
    eq(
      vim.inspect(asked and asked.choices),
      vim.inspect(from_cmd.choices),
      "…with the command's choices"
    )
    eq(asked and asked.default, from_cmd.default, "…and the command's default")
    eq(vim.inspect(out), vim.inspect(cmd_out), "…after the command's preview")

    press("^note_", "memo_", "Cancel")
    eq(fn.filereadable(bdir .. "note_1.txt"), 1, "cancelling the dialog renames nothing")

    ui_attached = false
    out, titles, asked = press("^note_", "memo_", 1)
    ui_attached = true
    eq(#titles, 2, "no UI: the prompts are the key's own")
    eq(asked, nil, "…but no dialog is opened")
    ok(H.notified(out, "no UI to confirm it; nothing renamed"), "…the rename is refused")
    eq(fn.filereadable(bdir .. "note_1.txt"), 1, "…and nothing is renamed")

    out = press("^note_", "memo_", 1)
    eq(fn.filereadable(bdir .. "memo_1.txt"), 1, "confirming renames the matching files")
    ok(H.notified(out, "2 file(s) renamed"), "…and reports how many")

    -- A destination that exists: offered to skip first, as the command does.
    H.write_file(bdir .. "note_1.txt", "new")
    H.write_file(bdir .. "note_3.txt", "3")
    out, titles, asked = press("^note_", "memo_", 1)
    eq(#titles, 2, "a clash asks nothing extra before the dialog")
    eq(asked and asked.default, "Rename 1, skip 1 existing", "a clash starts on skipping it")
    eq(fn.readfile(bdir .. "memo_1.txt")[1], "1", "…which keeps the existing file")
    ok(H.notified(out, "kept note_1.txt"), "…and says so")

    -- `cycle.root` is about cycling: the key renames next to the file, as the
    -- command does, not in the working directory.
    config.setup({ cycle = { root = "cwd" } })
    H.write_file(bdir .. "note_4.txt", "4")
    press("^note_4", "memo_4", 1)
    eq(fn.filereadable(bdir .. "memo_4.txt"), 1, "cycle.root does not redirect the bulk rename")
    config.setup({})
    vim.api.nvim_list_uis = real_list_uis

    -- An empty pattern cancels before anything is planned.
    restore_kit = H.stub("ui.kit", {
      input = function(o)
        o.on_submit("")
      end,
    })
    actions.bulk_rename.rhs()
    restore_kit()
    eq(fn.filereadable(bdir .. "memo_1.txt"), 1, "a cancelled bulk_rename renames nothing")
  end

  -- ── delete: what the key actually deletes ────────────────────────────────
  do
    local cfg = config.setup({})
    local actions = by_name(keymaps.setup(cfg))
    eq(config.get().delete.mode, "trash", "setup: the configured delete mode is 'trash'")

    local dir = H.tmpdir()
    local victim = dir .. "keymap_victim.txt"
    H.write_file(victim, "bye")
    H.edit(victim)

    local trashed = false
    -- Only the async `trash` is stubbed: the key must not wait for the trash program.
    local victim_buf = vim.api.nvim_get_current_buf()
    local restore_trash = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        trashed = true
        fn.delete(path)
        cb(true, nil)
      end,
    })
    actions.delete.rhs()
    vim.wait(1000, function()
      return not vim.api.nvim_buf_is_valid(victim_buf)
    end)
    restore_trash()

    eq(fn.filereadable(victim), 0, "the delete key removes the file")
    -- Regression: the keymap used to call `delete_fn({})` and pass no config at
    -- all, so it kept unlinking permanently after the default flipped to
    -- "trash" — the documented safety net did not apply to the default key,
    -- and an `on_before_delete` hook never ran either.
    ok(trashed, "the delete key honours delete.mode = 'trash'")

    -- The same for the veto hook: it runs, and `false` stops the deletion.
    local hook_ran = false
    config.setup({
      delete = {
        mode = "permanent",
        on_before_delete = function()
          hook_ran = true
          return false
        end,
      },
    })
    actions = by_name(keymaps.setup(config.get()))
    local second = dir .. "hooked.txt"
    H.write_file(second, "bye")
    H.edit(second)
    actions.delete.rhs()
    ok(hook_ran, "the delete key consults delete.on_before_delete")
    eq(fn.filereadable(second), 1, "…and a vetoing hook keeps the file")

    -- The plain key on a modified buffer asks first instead of refusing
    -- outright -- and only deletes once that confirm comes back "yes".
    config.setup({ delete = { mode = "permanent" } })
    actions = by_name(keymaps.setup(config.get()))
    local dirty = dir .. "dirty.txt"
    H.write_file(dirty, "saved")
    H.edit(dirty)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })

    local asked = {}
    local restore_kit_delete = H.stub("ui.kit", {
      confirm = function(o)
        asked[#asked + 1] = o.question
      end,
    })
    actions.delete.rhs()
    eq(#asked, 1, "the plain delete key asks for confirmation on a modified buffer")
    ok(asked[1]:find("unsaved changes", 1, true) ~= nil, "…mentioning the unsaved changes")
    eq(fn.filereadable(dirty), 1, "…and the file survives until answered")
    restore_kit_delete()

    restore_kit_delete = H.stub("ui.kit", {
      confirm = function(o)
        o.on_answer(o.choices[1])
      end,
    })
    actions.delete.rhs()
    eq(fn.filereadable(dirty), 0, "…confirming the dialog deletes it")
    restore_kit_delete()

    -- delete_force still bypasses the confirm entirely -- no dialog needed
    -- to force-close what the key already means.
    local dirty2 = dir .. "dirty2.txt"
    H.write_file(dirty2, "saved")
    H.edit(dirty2)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
    actions.delete_force.rhs()
    eq(fn.filereadable(dirty2), 0, "the delete_force key deletes a modified buffer without asking")
  end

  -- ── the filetree.nvim cascade seam ───────────────────────────────────────
  -- The interactive delete keys are the common path, so they must ask the
  -- same cascade-delete-assets question `:File delete` asks.
  do
    local cfg = config.setup({ delete = { mode = "permanent" } })
    local actions = by_name(keymaps.setup(cfg))
    local dir = H.tmpdir()
    local victim = dir .. "linking.md"
    local asset = dir .. "assets/shot.png"
    H.write_file(victim, "# doc\n![shot](assets/shot.png)")
    H.write_file(asset, "png")
    H.edit(victim)

    local restore_refs = H.stub("filetree.refs", {
      outgoing_assets_mode = function()
        return "auto"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    })
    actions.delete.rhs()
    restore_refs()

    eq(fn.filereadable(victim), 0, "the delete key deleted the file")
    eq(fn.filereadable(asset), 0, "…and cascade-deleted the orphaned asset it linked to")
  end

  -- ── keymaps = false (REL-20, conformance K3) ────────────────────────────
  do
    for _, off in ipairs({ false, { enable = false, lhs = { path = "<leader>zp" } } }) do
      local cfg = config.setup({ keymaps = off })
      eq(cfg.keymaps.enable, false, "keymaps = false is normalized to { enable = false }")
      local actions = by_name(keymaps.setup(cfg))
      local bound = {}
      for name, e in pairs(actions) do
        if e.lhs ~= nil then
          bound[#bound + 1] = name
        end
      end
      eq(#bound, 0, "no action is bound with keymaps off: " .. table.concat(bound, ", "))
      ok(actions.next_replace ~= nil, "the actions stay declared")
    end
  end

  -- ── keymaps = false: no which-key group labels either ───────────────────
  -- The registry hands its which-key groups over once per plugin and skips
  -- that only for `enable = false`, so the flag has to reach it. A user who
  -- switched the preset off and claimed `<leader>n…` / `<leader>p…` for
  -- themselves must not see them labelled "fileops: next file" / "prev file".
  do
    local registry_name = "lib.nvim.bindings.keymap.registry"
    local saved_registry = package.loaded[registry_name]
    local added = {}
    local restore_wk = H.stub("which-key", {
      add = function(entries)
        added[#added + 1] = entries
      end,
    })

    ---@param opts table|boolean
    ---@return table[][] # every list of entries which-key was sent
    local function labels_sent(opts)
      added = {}
      -- A fresh registry: it remembers which plugins already handed their
      -- groups over, and the sections above have registered "fileops" already.
      package.loaded[registry_name] = nil
      keymaps.setup(config.setup({ keymaps = opts }))
      return added
    end

    local on = labels_sent({})
    eq(#on, 1, "control: the default preset labels its groups once")
    local prefixes = {}
    for _, entry in ipairs(on[1] or {}) do
      prefixes[#prefixes + 1] = entry[1]
    end
    table.sort(prefixes)
    eq(table.concat(prefixes, ","), "<leader>n,<leader>p", "…the next and the prev group")

    eq(#labels_sent(false), 0, "keymaps = false sends no which-key labels")
    eq(#labels_sent({ enable = false }), 0, "keymaps = { enable = false } sends none either")

    package.loaded[registry_name] = saved_registry
    restore_wk()
  end

  config.setup({})
end

return function(H)
  H.run_preserved(spec)
end
