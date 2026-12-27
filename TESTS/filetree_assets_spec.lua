-- TESTS/filetree_assets_spec.lua — integrations/filetree_assets.lua: the
-- soft cascade-delete-assets seam `:File delete` uses. filetree.nvim is not
-- on this suite's runtimepath, so every scenario below stubs
-- `package.loaded["filetree.refs"]` directly rather than requiring the real
-- plugin — the point of this spec is "does :File delete drive the seam
-- correctly", not "does filetree.refs' own classifier work" (that lives in
-- filetree.nvim's own TESTS/refs/run.lua).

local function spec(H)
  local eq, ok = H.eq, H.ok

  -- `delete.mode = "permanent"` on purpose: the default is "trash" (a real
  -- OS trash/recycle bin call), and this spec's `:File delete` calls exist
  -- to exercise the cascade-delete-assets SEAM, not to shell out to
  -- PowerShell/osascript/gio on every run (slow, environment-dependent, and
  -- would leave test fixtures in the machine's real trash).
  require("fileops.config").setup({ delete = { mode = "permanent" } })

  -- Deliberately a plain `require` (no `package.loaded[...] = nil` first,
  -- unlike usrcmds_spec.lua): that spec runs before this one and changes
  -- cwd via `:cd` without restoring it, which — combined with this suite's
  -- `set rtp+=.` (a RELATIVE runtimepath entry) — breaks a fresh require
  -- from finding the module again. The `:File` command is already
  -- registered by usrcmds_spec.lua by the time this spec runs; `register()`
  -- on the already-loaded module just redefines it again (composer.verb is
  -- safe to call more than once), so nothing here needs a reload.
  require("fileops.bindings.usrcmds").register()

  local function cleanup_stubs()
    package.loaded["filetree.refs"] = nil
    package.loaded["ui.kit"] = nil
  end

  -- ── absent: filetree.nvim not installed -> :File delete unaffected ───────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    H.write_file(victim, "# Victim")
    H.edit(victim)

    vim.cmd("File delete")

    eq(vim.fn.filereadable(victim), 0, "absent: victim deleted normally")
  end

  -- ── present, feature off: outgoing_assets must never even be called ──────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    H.write_file(victim, "# Victim")
    H.edit(victim)

    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "off"
      end,
      outgoing_assets = function()
        error("outgoing_assets must not be called when the mode is off")
      end,
    }

    vim.cmd("File delete")

    eq(vim.fn.filereadable(victim), 0, "off: victim still deleted normally")
    cleanup_stubs()
  end

  -- ── present, auto mode: orphaned asset cascade-deleted, no dialog ────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    local asset = dir .. "assets/shot.png"
    H.write_file(victim, "# Victim\n![shot](assets/shot.png)")
    H.write_file(asset, "x")
    H.edit(victim)

    local confirm_called = false
    package.loaded["ui.kit"] = {
      confirm = function()
        confirm_called = true
      end,
    }
    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "auto"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    }

    vim.cmd("File delete")

    eq(vim.fn.filereadable(victim), 0, "auto: victim deleted")
    eq(vim.fn.filereadable(asset), 0, "auto: orphaned asset cascade-deleted")
    ok(not confirm_called, "auto: no confirm dialog shown")
    cleanup_stubs()
  end

  -- ── buffer edited while the trash program runs: kept open, assets left alone ──
  -- The buffer can be written back with `:w`, so its assets are not orphaned;
  -- before, the cascade trashed them as soon as the main file was in the trash.
  do
    require("fileops.config").setup({ delete = { mode = "trash" } })
    local dir = H.tmpdir()
    local victim = dir .. "victim_edited.md"
    local asset = dir .. "assets/kept.png"
    H.write_file(victim, "# Victim\n![kept](assets/kept.png)")
    H.write_file(asset, "x")
    H.edit(victim)
    local buf = vim.api.nvim_get_current_buf()

    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "auto"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    }
    local pending, trashed = nil, {}
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        trashed[#trashed + 1] = path
        if pending == nil then
          pending = cb -- the main file: answered below
        else
          cb(true, nil)
        end
      end,
      trash_blocking = function(path)
        trashed[#trashed + 1] = path
        return true, nil
      end,
    })

    vim.cmd("File delete")
    ok(pending ~= nil, "edited: the trash program was started for the main file")
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "typed while the trash ran" })
    vim.fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return not require("fileops.ops.file").is_deleting(vim.fn.fnamemodify(victim, ":p"))
    end)
    vim.wait(100)
    restore()

    ok(vim.api.nvim_buf_is_valid(buf), "edited: the buffer stays open")
    eq(#trashed, 1, "edited: only the main file went to the trash: " .. vim.inspect(trashed))
    eq(vim.fn.filereadable(asset), 1, "edited: the asset is not cascade-deleted")
    cleanup_stubs()
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    require("fileops.config").setup({ delete = { mode = "permanent" } })
  end

  -- ── assets that stay: one warning with the reason of each ─────────────────
  -- before, only "cascade-deleted 0/2 asset(s)" was said, and the editor stood still for each
  do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.png", "a")
    -- an asset is only deleted when a fresh look says it is still the one that was offered
    local function looked_at(name)
      return {
        resolved = dir .. name,
        fileops_unchanged = function()
          return true
        end,
      }
    end
    local pending
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(_, cb)
        pending = cb
      end,
      trash_blocking = function()
        error("an asset must not wait for the trash program")
      end,
    })
    local slow = require("fileops.util.notify")
    local real_ms = slow.SLOW_MS
    slow.SLOW_MS = 20
    local seen = H.notifications(function()
      require("fileops.integrations.filetree_assets").delete(
        { looked_at("a.png"), looked_at("gone.png") },
        { mode = "trash" }
      )
      vim.wait(200) -- the program is slow
      pending(false, "there is no trash for it")
      vim.wait(200)
    end)
    local quick = H.notifications(function()
      require("fileops.integrations.filetree_assets").delete(
        { looked_at("gone.png") },
        { mode = "trash" }
      )
      vim.wait(100)
    end)
    ok(not H.notified(quick, "still deleting"), "assets: a quick one is not called slow")
    slow.SLOW_MS = real_ms
    restore()
    eq(#seen, 3, "assets that stay: slow, the summary and one warning")
    ok(seen[1].msg:find("still deleting 2", 1, true), "assets that stay: it says that it runs")
    eq(seen[3].level, vim.log.levels.WARN, "assets that stay: a warning")
    ok(
      seen[3].msg:find("a.png: trash failed: there is no trash for it", 1, true)
        and seen[3].msg:find("gone.png: path does not exist", 1, true),
      "assets that stay: each with its reason: " .. seen[3].msg
    )
  end

  -- ── present, ask mode, user confirms: both deleted, dialog shown ─────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    local asset = dir .. "assets/shot.png"
    H.write_file(victim, "# Victim\n![shot](assets/shot.png)")
    H.write_file(asset, "x")
    H.edit(victim)

    local captured_question
    package.loaded["ui.kit"] = {
      confirm = function(opts)
        captured_question = opts.question
        opts.on_answer(opts.choices[1]) -- "Delete assets"
      end,
    }
    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "ask"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    }

    vim.cmd("File delete")

    ok(
      captured_question ~= nil and captured_question:find("asset", 1, true) ~= nil,
      "ask+confirm: the dialog asked about the asset: " .. tostring(captured_question)
    )
    eq(vim.fn.filereadable(victim), 0, "ask+confirm: victim deleted")
    eq(vim.fn.filereadable(asset), 0, "ask+confirm: asset deleted after confirming")
    cleanup_stubs()
  end

  -- ── present, ask mode, user declines: victim gone, asset survives ────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    local asset = dir .. "assets/shot.png"
    H.write_file(victim, "# Victim\n![shot](assets/shot.png)")
    H.write_file(asset, "x")
    H.edit(victim)

    package.loaded["ui.kit"] = {
      confirm = function(opts)
        opts.on_answer(opts.choices[2]) -- "Keep assets"
      end,
    }
    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "ask"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    }

    vim.cmd("File delete")

    eq(vim.fn.filereadable(victim), 0, "ask+decline: victim still deleted")
    eq(vim.fn.filereadable(asset), 1, "ask+decline: asset left alone")
    cleanup_stubs()
  end

  -- ── still_referenced asset: never offered, no dialog, survives ───────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "victim.md"
    local asset = dir .. "assets/shared.png"
    H.write_file(victim, "# Victim\n![shared](assets/shared.png)")
    H.write_file(asset, "x")
    H.edit(victim)

    local confirm_called = false
    package.loaded["ui.kit"] = {
      confirm = function()
        confirm_called = true
      end,
    }
    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "ask"
      end,
      outgoing_assets = function(_path, _opts, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = true } })
      end,
    }

    local seen = H.notifications(function()
      vim.cmd("File delete")
    end)

    ok(not confirm_called, "still_referenced: no dialog shown -- nothing qualified")
    eq(vim.fn.filereadable(victim), 0, "still_referenced: victim still deleted")
    eq(vim.fn.filereadable(asset), 1, "still_referenced: asset never touched")
    ok(
      H.notified(seen, "still referenced elsewhere, left alone: shared.png"),
      "still_referenced: an engine that says nothing itself leaves the saying to fileops: "
        .. vim.inspect(seen)
    )
    cleanup_stubs()
  end

  -- ── what the newer engine keeps and names, and what changes while open ───

  ---A note and the assets it links, all on disk.
  ---@param names string[]
  local function fixture(names)
    local dir = H.tmpdir()
    local victim = dir .. "note.md"
    H.write_file(victim, "# Note")
    local paths = {}
    for i, name in ipairs(names) do
      paths[i] = dir .. "assets/" .. name
      H.write_file(paths[i], "x")
    end
    H.edit(victim)
    return victim, paths
  end

  ---Candidates as filetree.refs hands them out.
  local function candidates(paths, extra)
    local out = {}
    for i, path in ipairs(paths) do
      out[i] = vim.tbl_extend(
        "force",
        { resolved = path, is_asset = true, still_referenced = false },
        extra or {}
      )
    end
    return out
  end

  ---A `filetree.refs` double. `assets` is nil for a filetree.nvim that has
  ---neither `assets.report_kept` nor `assets.unchanged`.
  local function engine(mode, list, assets)
    package.loaded["filetree.refs"] = {
      outgoing_assets_mode = function()
        return mode
      end,
      -- like the real engine, one with `report_kept` reports from in here
      outgoing_assets = function(_path, _opts, cb)
        if assets and assets.report_kept then
          assets.report_kept()
        end
        cb(list)
      end,
      assets = assets,
    }
  end

  ---Answer the assets question with "Delete assets", after `meanwhile()`.
  local function answer_delete(meanwhile)
    package.loaded["ui.kit"] = {
      confirm = function(opts)
        meanwhile()
        opts.on_answer(opts.choices[1])
      end,
    }
  end

  local function count(seen, needle)
    local n = 0
    for _, entry in ipairs(seen) do
      if entry.msg:find(needle, 1, true) then
        n = n + 1
      end
    end
    return n
  end

  -- the engine has said why it keeps an asset: fileops neither repeats it nor
  -- calls an asset "referenced" that merely could not be ruled out
  do
    local victim, paths = fixture({ "unsure.png" })
    local list = candidates(paths, {
      still_referenced = true,
      keep_reason = "the reference search could not look everywhere",
    })
    engine("ask", list, {
      report_kept = function()
        vim.notify("1 asset(s) kept, the reference search could not look everywhere: unsure.png")
      end,
    })
    local seen = H.notifications(function()
      vim.cmd("File delete")
    end)

    eq(vim.fn.filereadable(victim), 0, "unsure: the note is deleted")
    eq(vim.fn.filereadable(paths[1]), 1, "unsure: the asset stays")
    eq(count(seen, "still referenced"), 0, "unsure: not called referenced: " .. vim.inspect(seen))
    eq(count(seen, "unsure.png"), 1, "unsure: named once: " .. vim.inspect(seen))
    cleanup_stubs()
  end

  -- a reason to keep counts on its own, as in the engine's own `assets.split`
  do
    local _, paths = fixture({ "reason.png" })
    engine("auto", candidates(paths, { keep_reason = "its name appears elsewhere" }))
    vim.cmd("File delete")
    eq(vim.fn.filereadable(paths[1]), 1, "keep_reason: never deleted")
    cleanup_stubs()
  end

  -- the engine's own `unchanged` decides, asked right before the delete
  for _, case in ipairs({
    {
      name = "changed",
      answer = function()
        return false, "it changed after it was checked"
      end,
      left = 1,
      says = "asset left in place, it changed after it was checked: ",
    },
    {
      name = "broken",
      answer = function()
        error("boom")
      end,
      left = 1,
      says = "asset left in place, it could not be checked",
    },
    {
      name = "same",
      answer = function()
        return true
      end,
      left = 0,
    },
  }) do
    local _, paths = fixture({ case.name .. ".png" })
    local list = candidates(paths)
    local asked, answered = {}, false
    engine("ask", list, {
      unchanged = function(c)
        asked[#asked + 1] = { c = c, late = answered }
        return case.answer()
      end,
    })
    answer_delete(function()
      answered = true
    end)

    local seen = H.notifications(function()
      vim.cmd("File delete")
    end)

    eq(#asked, 1, case.name .. ": the engine was asked once")
    ok(asked[1].c == list[1], case.name .. ": about the candidate it handed out")
    ok(asked[1].late, case.name .. ": asked after the question, not before")
    eq(vim.fn.filereadable(paths[1]), case.left, case.name .. ": asset on disk")
    if case.says then
      ok(H.notified(seen, case.says), case.name .. ": says why: " .. vim.inspect(seen))
    end
    cleanup_stubs()
  end

  -- a filetree.nvim without `unchanged`: what changed while the question was
  -- open stays. "replaced" keeps size and mtime, only the file is another one.
  for _, case in ipairs({
    {
      name = "rewritten",
      meanwhile = function(path)
        H.write_file(path, "a new screenshot under the old name")
      end,
    },
    {
      name = "replaced",
      -- a whole second, so the other file can be given the very same time
      prepare = function(path)
        assert((vim.uv or vim.loop).fs_utime(path, 1e9, 1e9))
      end,
      meanwhile = function(path)
        local uv = vim.uv or vim.loop
        local before = assert(uv.fs_stat(path))
        local other = path .. ".new"
        H.write_file(other, "y")
        assert(uv.fs_utime(other, 1e9, 1e9))
        assert(uv.fs_rename(other, path))
        local after = assert(uv.fs_stat(path))
        eq(after.size, before.size, "replaced: same size")
        ok(vim.deep_equal(after.mtime, before.mtime), "replaced: same mtime")
      end,
    },
  }) do
    local victim, paths = fixture({ case.name .. ".png" })
    if case.prepare then
      case.prepare(paths[1])
    end
    engine("ask", candidates(paths))
    answer_delete(function()
      case.meanwhile(paths[1])
    end)

    local seen = H.notifications(function()
      vim.cmd("File delete")
    end)

    eq(vim.fn.filereadable(victim), 0, case.name .. ": the note is deleted")
    eq(vim.fn.filereadable(paths[1]), 1, case.name .. ": the asset stays")
    ok(
      H.notified(seen, "asset left in place, it changed after it was checked: " .. paths[1]),
      case.name .. ": named: " .. vim.inspect(seen)
    )
    cleanup_stubs()
  end

  -- the question comes when the search is done, under hands that may be typing:
  -- neither a quickly typed hotkey nor a plain <CR> may delete. Asked by the real
  -- dialog, so without a test hook that answers it in front.
  do
    local hook = require("lib.nvim.ui.kit.hook")
    local previous = hook.get()
    hook.set(nil)
    package.loaded["ui.kit"] = nil
    local dialog = require("lib.nvim.ui.kit.confirm")

    local victim, paths = fixture({ "typed.png" })
    engine("ask", candidates(paths))
    vim.cmd("File delete")
    local opened = dialog.is_open()
    vim.api.nvim_feedkeys("d", "xt", false)
    local open_after_hotkey = dialog.is_open()
    -- past the grace time, so that <CR> answers with every version of the kit
    vim.wait(700)
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
    local open_after_enter = dialog.is_open()
    dialog.close()
    hook.set(previous)

    ok(opened, "typed ahead: the question was asked")
    ok(open_after_hotkey, "typed ahead: a hotkey right as it appears does not answer")
    ok(not open_after_enter, "typed ahead: <CR> answers once the question has been up a moment")
    eq(vim.fn.filereadable(victim), 0, "typed ahead: the note is deleted")
    eq(vim.fn.filereadable(paths[1]), 1, "typed ahead: a plain <CR> keeps the asset")
    cleanup_stubs()
  end

  -- each asset is looked at right before its own delete: one changes while the
  -- note goes to the trash, one while the asset before it does
  do
    require("fileops.config").setup({ delete = { mode = "trash" } })
    local victim, paths = fixture({ "during_note.png", "first.png", "after_first.png" })
    engine("auto", candidates(paths))

    -- a double: nothing reaches the machine's trash
    local pending, trashed = nil, {}
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        if pending == nil then
          pending = cb -- the note: answered below
          return
        end
        trashed[#trashed + 1] = vim.fn.fnamemodify(path, ":t")
        vim.fn.delete(path)
        H.write_file(paths[3], "rewritten while first.png went")
        cb(true, nil)
      end,
      trash_blocking = function()
        error("an asset must not wait for the trash program")
      end,
    })

    vim.cmd("File delete")
    ok(pending ~= nil, "per asset: the trash program was started for the note")
    H.write_file(paths[1], "rewritten while the note went to the trash")
    vim.fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return not require("fileops.ops.file").is_deleting(vim.fn.fnamemodify(victim, ":p"))
    end)
    vim.wait(1000, function()
      return #trashed > 0
    end)
    vim.wait(200)
    restore()

    eq(table.concat(trashed, ","), "first.png", "per asset: only the unchanged one went")
    eq(vim.fn.filereadable(paths[1]), 1, "per asset: changed during the note's delete, stays")
    eq(vim.fn.filereadable(paths[3]), 1, "per asset: changed during another asset's delete, stays")
    cleanup_stubs()
    require("fileops.config").setup({ delete = { mode = "permanent" } })
  end

  -- git is asked before the trash program: what changes while it answers stays, too
  do
    require("fileops.config").setup({ delete = { mode = "trash" }, git_aware = { enable = true } })
    local victim, paths = fixture({ "during_git.png" })
    engine("auto", candidates(paths))

    local git = require("fileops.util.git")
    local is_tracked_async = git.is_tracked_async
    git.is_tracked_async = function(path, cb)
      if vim.fs.basename(path) == "during_git.png" then
        H.write_file(paths[1], "rewritten while git was asked")
      end
      cb(false)
    end
    local trashed = {}
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        trashed[#trashed + 1] = vim.fn.fnamemodify(path, ":t")
        vim.fn.delete(path)
        cb(true, nil)
      end,
    })

    local seen = H.notifications(function()
      vim.cmd("File delete")
      vim.wait(1000, function()
        return vim.fn.filereadable(victim) == 0
      end)
      vim.wait(200)
    end)
    restore()
    git.is_tracked_async = is_tracked_async

    eq(table.concat(trashed, ","), "note.md", "during git: only the note went to the trash")
    eq(vim.fn.filereadable(paths[1]), 1, "during git: the changed asset stays")
    ok(
      H.notified(seen, "asset left in place, it changed after it was checked"),
      "during git: it is named"
    )
    ok(not H.notified(seen, "not deleted:"), "during git: a kept one is no failure")
    cleanup_stubs()
    require("fileops.config").setup({
      delete = { mode = "permanent" },
      git_aware = { enable = false },
    })
  end

  -- the same with one program for all of them, from the question to the delete
  do
    require("fileops.config").setup({ delete = { mode = "trash" } })
    local victim, paths = fixture({ "one.png", "rewritten.png", "two.png" })
    engine("auto", candidates(paths))

    local pending, given = nil, {}
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(_path, cb)
        pending = cb -- the note: answered below
      end,
      trash_many = function(list, cb)
        local results = {}
        for i, path in ipairs(list) do
          given[i] = vim.fn.fnamemodify(path, ":t")
          results[i] = { ok = true }
        end
        cb(results)
      end,
    })

    vim.cmd("File delete")
    ok(pending ~= nil, "one program: the trash program was started for the note")
    H.write_file(paths[2], "rewritten while the note went to the trash")
    vim.fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return #given > 0
    end)
    vim.wait(200)
    restore()

    eq(
      table.concat(given, ","),
      "one.png,two.png",
      "one program: the rewritten one is not handed over"
    )
    eq(vim.fn.filereadable(paths[2]), 1, "one program: it stays")
    cleanup_stubs()
    require("fileops.config").setup({ delete = { mode = "permanent" } })
  end

  -- one trash program for all of them: what is handed to it was looked at just before
  do
    local dir = H.tmpdir()
    local assets, given = {}, {}
    for i, name in ipairs({ "one.png", "changed.png", "two.png" }) do
      H.write_file(dir .. name, name)
      assets[i] = {
        resolved = dir .. name,
        fileops_unchanged = function()
          return name ~= "changed.png", "it changed after it was checked"
        end,
      }
    end
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function()
        error("several assets go with one program")
      end,
      trash_many = function(paths, cb)
        local results = {}
        for i, path in ipairs(paths) do
          given[i] = vim.fn.fnamemodify(path, ":t")
          results[i] = { ok = true }
        end
        cb(results)
      end,
    })
    local seen = H.notifications(function()
      require("fileops.integrations.filetree_assets").delete(assets, { mode = "trash" })
      vim.wait(200)
    end)
    restore()
    eq(
      table.concat(given, ","),
      "one.png,two.png",
      "trash_many: the changed one is not handed over"
    )
    ok(
      H.notified(seen, "asset left in place, it changed after it was checked"),
      "trash_many: it is named"
    )
    ok(H.notified(seen, "cascade-deleted 2/3 asset(s)"), "trash_many: the summary")
    ok(not H.notified(seen, "not deleted:"), "trash_many: a kept one is no failure")
  end
end

return function(H)
  H.run_preserved(spec)
end
