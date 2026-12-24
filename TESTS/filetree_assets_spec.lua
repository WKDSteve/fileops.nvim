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
        { { resolved = dir .. "a.png" }, { resolved = dir .. "gone.png" } },
        { mode = "trash" }
      )
      vim.wait(200) -- the program is slow
      pending(false, "there is no trash for it")
      vim.wait(200)
    end)
    local quick = H.notifications(function()
      require("fileops.integrations.filetree_assets").delete(
        { { resolved = dir .. "gone.png" } },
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

    vim.cmd("File delete")

    ok(not confirm_called, "still_referenced: no dialog shown -- nothing qualified")
    eq(vim.fn.filereadable(victim), 0, "still_referenced: victim still deleted")
    eq(vim.fn.filereadable(asset), 1, "still_referenced: asset never touched")
    cleanup_stubs()
  end
end

return function(H)
  H.run_preserved(spec)
end
