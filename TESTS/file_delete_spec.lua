-- TESTS/file_delete_spec.lua — ops/file.lua's destructive half: the
-- trash/permanent policy, `delete_path`, the unsaved-changes guard, the
-- window bookkeeping a delete has to do, and `diagnose_lock`.
--
-- The OS trash is never actually used: `lib.nvim.fs.trash` shells out to
-- PowerShell/osascript/`gio trash`, which is slow, environment-dependent, and
-- would leave fixtures in the machine's real recycle bin. It is stubbed at
-- `package.loaded` — resolved inside the delete call, so the stub is seen —
-- and the spec asserts the path fileops hands it.
--
-- Everything here operates strictly inside `vim.fn.tempname()` directories.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local fn = vim.fn

  -- ── trash mode ───────────────────────────────────────────────────────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "trashme.txt"
    H.write_file(victim, "bye")
    H.edit(victim)

    local trashed_path = nil
    local restore = H.stub("lib.nvim.fs.trash", {
      trash_blocking = function(path)
        trashed_path = path
        vim.fn.delete(path)
        return true, nil
      end,
    })

    local tok, tmsg = file.delete_current({ mode = "trash" })
    restore()

    ok(tok, "delete_current in trash mode succeeds: " .. tostring(tmsg))
    eq(trashed_path, fn.fnamemodify(victim, ":p"), "trash mode hands the OS trash the full path")
    ok(
      tostring(tmsg):find("trashed ", 1, true) ~= nil,
      "trash mode's message says 'trashed', not 'deleted': " .. tostring(tmsg)
    )
    eq(fn.filereadable(victim), 0, "trash mode: the file is gone from its original location")
  end

  -- A trash backend that refuses (no `gio`/`trash-put` on a headless Linux
  -- box, a locked file on Windows) must surface as fileops's own sentence.
  do
    local dir = H.tmpdir()
    local victim = dir .. "untrashable.txt"
    H.write_file(victim, "stay")
    H.edit(victim)

    local restore = H.stub("lib.nvim.fs.trash", {
      trash_blocking = function()
        return false, "EACCES: permission denied"
      end,
    })

    local tok, tmsg = file.delete_current({ mode = "trash" })
    restore()

    ok(not tok, "a failing trash backend is reported as a failure")
    ok(
      tostring(tmsg):find("trash failed:", 1, true) ~= nil,
      "the failure is worded as a trash failure: " .. tostring(tmsg)
    )
    ok(
      tostring(tmsg):find("another process is holding the file open", 1, true) ~= nil,
      "an EACCES from the trash backend is explained, not left as a bare code"
    )
    eq(fn.filereadable(victim), 1, "a failed trash leaves the file alone")
    ok(vim.api.nvim_buf_is_valid(vim.api.nvim_get_current_buf()), "a failed trash keeps the buffer")
  end

  -- The file lies under another name after the failure (Windows: its old place was taken
  -- meanwhile): the message says which. At its old place there is nothing to add.
  do
    local dir = H.tmpdir()
    local victim = dir .. "moved.txt"
    H.write_file(victim, "stay")
    H.edit(victim)
    for _, case in ipairs({ { dir .. ".kept-1", true }, { victim, false } }) do
      local said = { ok = false, err = "in use", path = case[1] }
      local restore = H.stub("lib.nvim.fs.trash", {
        trash_blocking = function()
          return false, said.err, said
        end,
        trash = function(_, cb)
          cb(false, said.err, said)
        end,
      })
      local _, blocking = file.delete_current({ mode = "trash" })
      local async
      file.delete_current_async({ mode = "trash" }, function(_, msg)
        async = msg
      end)
      vim.wait(1000, function()
        return async ~= nil
      end)
      restore()
      for how, msg in pairs({ blocking = blocking, async = async }) do
        local named = msg:find("it is now " .. case[1], 1, true) ~= nil
        eq(named, case[2], how .. ": where the file is: " .. msg)
      end
    end
  end

  -- ── delete_current_async: the trash program does not block the editor ──
  -- Regression: `:File delete` called `trash_blocking`, so the editor stood still for the whole
  -- PowerShell start plus `Add-Type` (about half a second, measured) on every delete.
  do
    local dir = H.tmpdir()
    local victim = dir .. "async_trash.txt"
    H.write_file(victim, "bye")
    H.edit(victim)
    local buf = vim.api.nvim_get_current_buf()

    local pending, trashed_path = nil, nil
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        trashed_path = path
        pending = cb -- the trash program "still runs": answered below
      end,
      trash_blocking = function()
        error("delete_current_async must not wait for the trash program")
      end,
    })

    local result = nil
    file.delete_current_async({ mode = "trash" }, function(d_ok, msg)
      result = { d_ok, msg }
    end)

    ok(pending ~= nil, "the trash program was started")
    eq(trashed_path, fn.fnamemodify(victim, ":p"), "with the file's full path")
    eq(result, nil, "the call returned before the trash program finished")
    ok(vim.api.nvim_buf_is_valid(buf), "the buffer stays open while the trash program runs")

    -- The key pressed again while the trash program runs: refused, no second trash call.
    local first_cb = pending
    local again = nil
    file.delete_current_async({ mode = "trash" }, function(d_ok, msg)
      again = { d_ok, msg }
    end)
    ok(
      again and not again[1],
      "a second delete of the same file is refused: " .. vim.inspect(again)
    )
    ok(tostring(again and again[2]):find("already being deleted", 1, true) ~= nil, "and says why")
    ok(pending == first_cb, "the trash program was not started twice")

    fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return result ~= nil
    end)
    restore()

    ok(result and result[1], "the delete reports success once trashed: " .. vim.inspect(result))
    ok(tostring(result and result[2]):find("trashed ", 1, true) ~= nil, "worded as trashed")
    ok(not vim.api.nvim_buf_is_valid(buf), "the buffer closes once the file is in the trash")
  end

  -- git_aware: the `git ls-files` that decides the " (git-tracked)" suffix runs in the background too,
  -- and the trash program starts only after it answered. Before, `delete_path_from_disk` asked
  -- `git.is_tracked` synchronously: a git start (80 ms and more, measured) with the editor frozen.
  do
    local dir = H.tmpdir()
    local victim = dir .. "git_async_trash.txt"
    H.write_file(victim, "bye")
    H.edit(victim)
    local buf = vim.api.nvim_get_current_buf()

    local git = require("fileops.util.git")
    local orig_sync, orig_async = git.is_tracked, git.is_tracked_async
    local answer_git = nil
    git.is_tracked = function()
      error("delete_current_async must not wait for git")
    end
    git.is_tracked_async = function(_, cb)
      answer_git = cb -- the git process "still runs": answered below
    end
    local pending = nil
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(_, cb)
        pending = cb
      end,
      trash_blocking = function()
        error("delete_current_async must not wait for the trash program")
      end,
    })

    local result = nil
    file.delete_current_async({ mode = "trash", git_aware = true }, function(d_ok, msg)
      result = { d_ok, msg }
    end)

    ok(answer_git ~= nil, "git is asked in the background")
    eq(pending, nil, "the trash program waits for git's answer")
    eq(result, nil, "the call returned before git answered")

    answer_git(true)
    ok(pending ~= nil, "git answered: the trash program started")
    fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return result ~= nil
    end)
    restore()
    git.is_tracked, git.is_tracked_async = orig_sync, orig_async

    ok(result and result[1], "the delete reports success: " .. vim.inspect(result))
    ok(
      tostring(result and result[2]):find("(git-tracked)", 1, true) ~= nil,
      "the message still says the file was git-tracked: " .. tostring(result and result[2])
    )
    ok(not vim.api.nvim_buf_is_valid(buf), "the buffer closes once the file is in the trash")
  end

  -- A trash program that cannot even be started (spawn throws) reports a failure and does not
  -- leave the file locked: before, every later delete of it answered "already being deleted".
  do
    local dir = H.tmpdir()
    local victim = dir .. "async_spawn_throws.txt"
    H.write_file(victim, "stay")
    H.edit(victim)

    local calls = 0
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function()
        calls = calls + 1
        error("spawn failed: ENOENT")
      end,
      trash_blocking = function()
        error("delete_current_async must not wait for the trash program")
      end,
    })

    local first = nil
    local ok_call = pcall(file.delete_current_async, { mode = "trash" }, function(d_ok, msg)
      first = { d_ok, msg }
    end)
    local second = nil
    file.delete_current_async({ mode = "trash" }, function(d_ok, msg)
      second = { d_ok, msg }
    end)
    restore()

    ok(ok_call, "a throwing trash start does not escape delete_current_async")
    ok(first and not first[1], "it is reported as a failure: " .. vim.inspect(first))
    ok(
      tostring(first and first[2]):find("trash failed:", 1, true) ~= nil,
      "worded as a trash failure"
    )
    eq(calls, 2, "a second delete of the same file starts the trash again")
    ok(
      tostring(second and second[2]):find("already being deleted", 1, true) == nil,
      "instead of being refused as still running: " .. vim.inspect(second)
    )
    eq(fn.filereadable(victim), 1, "the file is still there")
  end

  -- Typed into the buffer while the trash program ran: the buffer stays, with the edit, and the
  -- message says so. Before, a plain delete failed to close it silently and still reported
  -- "trashed" as if it were gone; a forced one closed it and threw the edit away.
  for _, force in ipairs({ false, true }) do
    local dir = H.tmpdir()
    local victim = dir .. "async_edited.txt"
    H.write_file(victim, "bye")
    H.edit(victim)
    local buf = vim.api.nvim_get_current_buf()

    local pending = nil
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(_, cb)
        pending = cb
      end,
      trash_blocking = function()
        error("delete_current_async must not wait for the trash program")
      end,
    })
    local result = nil
    file.delete_current_async({ mode = "trash", force = force }, function(d_ok, msg)
      result = { d_ok, msg }
    end)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "typed meanwhile" })
    fn.delete(victim)
    pending(true, nil)
    vim.wait(1000, function()
      return result ~= nil
    end)
    restore()

    local label = force and "forced: " or "plain: "
    ok(result and result[1], label .. "the file is in the trash: " .. vim.inspect(result))
    ok(vim.api.nvim_buf_is_valid(buf), label .. "the buffer edited meanwhile is kept, not closed")
    if vim.api.nvim_buf_is_valid(buf) then
      eq(
        vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1],
        "typed meanwhile",
        label .. "with the edit"
      )
      vim.cmd("silent! bwipeout! " .. buf)
    end
    ok(
      tostring(result and result[2]):find("buffer kept open", 1, true) ~= nil,
      label .. "and the message says the buffer stayed open: " .. vim.inspect(result)
    )
  end

  -- The delete key pressed twice: the second press is answered before the orphaned-assets prompt
  -- (and the unsaved-changes one), not after it was asked a second time.
  do
    local dir = H.tmpdir()
    local victim = dir .. "double_press.txt"
    H.write_file(victim, "bye")
    H.edit(victim)
    local buf = vim.api.nvim_get_current_buf()

    local asked, pending = 0, nil
    local restore_trash = H.stub("lib.nvim.fs.trash", {
      trash = function(_, cb)
        pending = cb
      end,
      trash_blocking = function()
        error("the delete binding must not wait for the trash program")
      end,
    })
    local restore_assets = H.stub("fileops.integrations.filetree_assets", {
      confirm = function(_, cb)
        asked = asked + 1
        cb(nil)
      end,
      delete = function() end,
    })
    -- delete_confirm captures filetree_assets when it is loaded.
    local saved = package.loaded["fileops.bindings.delete_confirm"]
    package.loaded["fileops.bindings.delete_confirm"] = nil
    local ok_run, run_err = pcall(function()
      local delete_confirm = require("fileops.bindings.delete_confirm")
      delete_confirm.run({ mode = "trash" })
      delete_confirm.run({ mode = "trash" })
    end)
    package.loaded["fileops.bindings.delete_confirm"] = saved

    ok(ok_run, "both presses run: " .. tostring(run_err))
    eq(asked, 1, "the assets prompt is asked once, not again for the second press")
    ok(
      file.is_deleting(fn.fnamemodify(victim, ":p")),
      "is_deleting reports the file while the trash runs"
    )

    fn.delete(victim)
    if pending then
      pending(true, nil)
    end
    vim.wait(1000, function()
      return not vim.api.nvim_buf_is_valid(buf)
    end)
    restore_assets()
    restore_trash()
    ok(not file.is_deleting(fn.fnamemodify(victim, ":p")), "and no longer once it is done")
  end

  -- The checks before the delete answer through the callback as well, without starting anything.
  do
    local dir = H.tmpdir()
    local victim = dir .. "async_dirty.txt"
    H.write_file(victim, "saved")
    H.edit(victim)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })

    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function()
        error("a refused delete must not start the trash program")
      end,
    })
    local result = nil
    file.delete_current_async({ mode = "trash" }, function(d_ok, msg)
      result = { d_ok, msg }
    end)
    restore()

    ok(result and not result[1], "a modified buffer is refused at once: " .. vim.inspect(result))
    eq(fn.filereadable(victim), 1, "and the file stays")
    vim.cmd("silent! bwipeout!")
  end

  -- ── the unsaved-changes guard ────────────────────────────────────────────
  do
    local dir = H.tmpdir()
    local victim = dir .. "dirty.txt"
    H.write_file(victim, "saved content")
    local buf = H.edit(victim)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved edit" })
    ok(vim.bo[buf].modified, "setup: the buffer really is modified")

    local dok, dmsg = file.delete_current({ mode = "permanent" })
    ok(not dok, "delete_current refuses a modified buffer without force")
    ok(
      tostring(dmsg):find(":File! delete", 1, true) ~= nil,
      "the refusal points at the forced form: " .. tostring(dmsg)
    )
    eq(fn.filereadable(victim), 1, "the refused delete left the file on disk")
    ok(vim.api.nvim_buf_is_valid(buf), "the refused delete left the buffer open")

    -- Which is the point of refusing rather than deleting: the follow-up
    -- `:File! delete` still has a file to delete.
    local fok = file.delete_current({ mode = "permanent", force = true })
    ok(fok, "delete_current with force=true deletes the modified buffer's file")
    eq(fn.filereadable(victim), 0, "forced delete removed the file")
  end

  -- ── window bookkeeping ───────────────────────────────────────────────────
  -- Deleting the current buffer must not leave the window on a throwaway
  -- no-name buffer while other real buffers exist: `switch_windows_off` steers
  -- every window showing it onto an alternate first.
  do
    local dir = H.tmpdir()
    local keeper = dir .. "keeper.txt"
    local goner = dir .. "goner.txt"
    H.write_file(keeper, "keep")
    H.write_file(goner, "go")

    local keeper_buf = H.edit(keeper)
    H.edit(goner)
    local win = vim.api.nvim_get_current_win()

    ok(file.delete_current({ mode = "permanent" }), "delete_current succeeds")
    eq(fn.filereadable(goner), 0, "the deleted file is gone")
    eq(
      vim.api.nvim_win_get_buf(win),
      keeper_buf,
      "the window fell back to the alternate file, not to an empty scratch buffer"
    )
    ok(vim.api.nvim_buf_get_name(0) ~= "", "the current buffer still has a file name")
  end

  -- ── delete_path ──────────────────────────────────────────────────────────
  do
    local dir = H.tmpdir()

    local missing = dir .. "never_existed.txt"
    local mok, mmsg = file.delete_path(missing, { mode = "permanent" })
    ok(not mok, "delete_path refuses a path that does not exist")
    ok(
      tostring(mmsg):find("path does not exist", 1, true) ~= nil,
      "delete_path names the missing path: " .. tostring(mmsg)
    )

    local asset = dir .. "assets/orphan.png"
    H.write_file(asset, "png")
    local events = {}
    local group = vim.api.nvim_create_augroup("fileops_delete_path_spec", { clear = true })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "FileopsChanged",
      callback = function(ev)
        events[#events + 1] = ev.data
      end,
    })

    local aok, amsg = file.delete_path(asset, { mode = "permanent" })
    ok(aok, "delete_path removes a file that has no buffer of its own: " .. tostring(amsg))
    eq(fn.filereadable(asset), 0, "delete_path: the file is gone")
    eq(#events, 1, "delete_path fires FileopsChanged so explorers still refresh")
    eq(events[1].action, "delete", "delete_path's event action is 'delete'")

    -- A failed delete must NOT announce a change.
    local failed_count = #events
    file.delete_path(missing, { mode = "permanent" })
    eq(#events, failed_count, "a failed delete_path fires no FileopsChanged event")

    -- the async one: a folder does not stop the editor, a start that raises is a failure
    local pending
    local restore = H.stub("lib.nvim.fs.trash", {
      trash = function(path, cb)
        if path:find("raises", 1, true) then
          error("no program")
        end
        pending = cb
      end,
    })
    local folder, said = dir .. "folder", nil
    local function keep(p_ok, p_msg)
      said = { p_ok, p_msg }
    end
    fn.mkdir(folder, "p")
    fn.mkdir(dir .. "raises", "p")
    local before = #events
    file.delete_path_async(folder, {}, keep)
    eq(said, nil, "delete_path_async returns before the program is done")
    fn.delete(folder, "d")
    pending(true)
    vim.wait(1000, function()
      return said ~= nil
    end)
    ok(said and said[1], "delete_path_async: done: " .. vim.inspect(said))
    eq(#events, before + 1, "delete_path_async fires FileopsChanged")
    file.delete_path_async(dir .. "raises", {}, keep)
    ok(
      not said[1] and said[2]:find("no program", 1, true),
      "delete_path_async: a start that raises"
    )
    file.delete_path_async(folder, {}, keep)
    ok(said[2]:find("does not exist", 1, true), "delete_path_async: nothing there")
    eq(#events, before + 1, "delete_path_async: a failure fires nothing")
    restore()

    -- several: one program where lib.nvim has `trash_many`, one after the other where not
    for _, many in ipairs({ true, false }) do
      local names, calls, results = { "m1", "none", "m2", "m3" }, 0, nil
      for _, name in ipairs({ "m1", "m2", "m3" }) do
        H.write_file(dir .. name, "x")
      end
      local function answer(path)
        local p_ok = path:sub(-2) ~= "m2"
        return { ok = p_ok, err = not p_ok and "no trash for it" or nil }
      end
      restore = H.stub("lib.nvim.fs.trash", {
        trash_many = many and function(paths, cb)
          calls = calls + 1
          cb(vim.tbl_map(answer, paths))
        end or nil,
        trash = function(path, cb)
          calls = calls + 1
          cb(answer(path).ok, answer(path).err)
        end,
      })
      local fired = #events
      file.delete_paths_async(
        vim.tbl_map(function(name)
          return dir .. name
        end, names),
        {},
        function(got)
          results = got
        end
      )
      vim.wait(1000, function()
        return results ~= nil
      end)
      restore()
      local how = many and "trash_many: " or "one by one: "
      eq(calls, many and 1 or 3, how .. "programs")
      eq(#events, fired + 2, how .. "FileopsChanged for each that went")
      eq(results[1].msg, "trashed m1", how .. "the first")
      ok(results[2].msg:find("does not exist", 1, true), how .. "one that is not there")
      eq(results[3].msg, "trash failed: no trash for it", how .. "one that stays")
      eq(results[4].ok, true, how .. "the last")
    end
    vim.api.nvim_del_augroup_by_id(group)

    -- Regression: `delete_path`'s existence check accepts a directory
    -- (`fn.isdirectory(path) ~= 1` is half of its guard, and
    -- `filetree_assets` can hand it any resolved link target), but the
    -- permanent deletion is `fsops.delete_file` → `uv.fs_unlink`, which can
    -- never remove one. libuv answers EPERM there, lib.nvim's retry loop read
    -- that as a transient sharing violation and burned the whole retry budget,
    -- and `explain_fs_error` then blamed a virus scanner for what is really
    -- "this is a directory". It is refused up front now, with that reason.
    local adir = dir .. "a_directory"
    fn.mkdir(adir, "p")
    local dok, dmsg = file.delete_path(adir, { mode = "permanent", retry = { attempts = 1 } })
    ok(not dok, "delete_path refuses a directory on the permanent path")
    eq(fn.isdirectory(adir), 1, "and leaves it alone")
    ok(
      tostring(dmsg):find("is a directory", 1, true) ~= nil,
      "saying so, rather than blaming a process holding it open: " .. tostring(dmsg)
    )
  end

  -- ── the on_before_delete veto runs before anything touches the disk ──────
  do
    local dir = H.tmpdir()
    local victim = dir .. "vetoed.txt"
    H.write_file(victim, "keep")
    H.edit(victim)

    local restore = H.stub("lib.nvim.fs.trash", {
      trash_blocking = function()
        error("the trash backend must not be reached once the hook vetoed")
      end,
    })
    local vok, vmsg = file.delete_current({
      mode = "trash",
      on_before_delete = function()
        return false
      end,
    })
    restore()

    ok(not vok, "a vetoing hook aborts the delete")
    ok(
      tostring(vmsg):find("cancelled by on_before_delete", 1, true) ~= nil,
      "the veto is named in the message: " .. tostring(vmsg)
    )
    eq(fn.filereadable(victim), 1, "the vetoed file is untouched")

    -- Only an explicit `false` vetoes; a hook that returns nothing is the
    -- common "just observe it" case and must not block the delete.
    local observed = nil
    local rok = file.delete_current({
      mode = "permanent",
      on_before_delete = function(p)
        observed = p
      end,
    })
    ok(rok, "a hook returning nil does not veto")
    eq(observed, fn.fnamemodify(victim, ":p"), "the hook was handed the absolute path")
    eq(fn.filereadable(victim), 0, "the delete went through")
  end

  -- ── diagnose_lock ────────────────────────────────────────────────────────
  -- The holder lookup spawns a helper process, so the real
  -- `lib.nvim.cross.fs.lock` is stubbed: what is under test is fileops's own
  -- path resolution and callback contract, not lib.nvim's process code.
  do
    local dir = H.tmpdir()
    local locked = dir .. "locked.txt"
    H.write_file(locked, "x")
    H.edit(locked)

    local asked_for = nil
    local restore = H.stub("lib.nvim.cross.fs.lock", {
      report = function(path, cb)
        asked_for = path
        cb({ "line one", "line two" })
      end,
    })

    local seen_ok, seen_msg
    file.diagnose_lock(function(o, m)
      seen_ok, seen_msg = o, m
    end)
    eq(asked_for, fn.fnamemodify(locked, ":p"), "diagnose_lock defaults to the buffer's own file")
    eq(seen_ok, true, "diagnose_lock reports success once lib.nvim answered")
    eq(seen_msg, "line one\nline two", "diagnose_lock joins the report lines")

    -- A holder called nvim is explained, another holder or a path that names nvim is not.
    local hint = "leaked watcher"
    for _, case in ipairs({
      { "  pid 42  nvim.exe  [Neovim]", true },
      { "  pid 42  nvim  [nvim]", true },
      { "  pid 42  nvim-qt.exe  [nvim-qt]", false },
      { "  pid 42  Code.exe  [nvim]", false },
      { "path:   C:/pid 42 nvim/x.txt", false },
    }) do
      local with_holder = H.stub("lib.nvim.cross.fs.lock", {
        report = function(_, report_cb)
          report_cb({ case[1] })
        end,
      })
      local text
      file.diagnose_lock(function(_, m)
        text = m
      end)
      with_holder()
      eq(text:find(hint, 1, true) ~= nil, case[2], "lock report hint for: " .. case[1])
    end

    -- An explicit path wins over the buffer's file.
    local other = dir .. "other.txt"
    H.write_file(other, "x")
    file.diagnose_lock(function() end, other)
    eq(asked_for, other, "diagnose_lock uses an explicitly passed path as-is")

    restore()

    -- The hint reads lib.nvim's rendered holder line, so the line it matches must be the one
    -- lib.nvim really writes: the real report, only the slow holder lookup stubbed (lib.nvim
    -- lists holders on Windows only).
    if fn.has("win32") == 1 then
      local lock = require("lib.nvim.cross.fs.lock")
      local real_who = lock.who
      lock.who = function(_, who_cb)
        who_cb({ { pid = 42, name = "nvim", app = "nvim" } }, nil)
      end
      local text
      local rok, rerr = pcall(file.diagnose_lock, function(_, m)
        text = m
      end, other)
      lock.who = real_who
      ok(rok, tostring(rerr))
      ok(
        text ~= nil and text:find(hint, 1, true) ~= nil,
        "lib.nvim's own holder line gets the hint"
      )
    end

    vim.cmd("enew")
    local nok, nmsg
    file.diagnose_lock(function(o, m)
      nok, nmsg = o, m
    end)
    eq(nok, false, "diagnose_lock on a nameless buffer answers through the callback")
    eq(nmsg, "current buffer has no file name", "diagnose_lock names the missing file name")
  end

  -- ── a source that vanished under an open buffer ──────────────────────────
  -- Every buffer-bound op has to notice that the file it is about to touch is
  -- no longer there, and say so in its own words.
  do
    local dir = H.tmpdir()
    local ghost = dir .. "ghost.txt"
    H.write_file(ghost, "x")
    H.edit(ghost)
    fn.delete(ghost)

    local cok, cmsg = file.copy(dir .. "ghost_copy.txt")
    ok(not cok, "copy notices the vanished source")
    ok(tostring(cmsg):find("source file does not exist", 1, true) ~= nil, "copy says so: " .. cmsg)

    local rok, rmsg = file.rename(dir .. "ghost_renamed.txt")
    ok(not rok, "rename notices the vanished source")
    ok(
      tostring(rmsg):find("source file does not exist or is not readable", 1, true) ~= nil,
      "rename says so: " .. tostring(rmsg)
    )

    local dok, dmsg = file.delete_current({ mode = "permanent" })
    ok(not dok, "delete_current notices the vanished file")
    ok(
      tostring(dmsg):find("file does not exist or is not readable", 1, true) ~= nil,
      "delete_current says so: " .. tostring(dmsg)
    )

    eq(fn.filereadable(dir .. "ghost_copy.txt"), 0, "nothing was created from a vanished source")
  end
end

return function(H)
  H.run_preserved(spec)
end
