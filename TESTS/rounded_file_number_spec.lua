-- TESTS/rounded_file_number_spec.lua — two files can show the same file number: Windows' are often above 2^53 and
-- arrive rounded. The stat results are stand-ins here, so this runs everywhere.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local bulk = require("fileops.ops.bulk")
  local git = require("fileops.util.git")
  local uv = vim.uv or vim.loop
  local fn = vim.fn

  local BIG = 2 ^ 55

  ---Run `body` with stand-ins for fields of `tbl`.
  local function with(tbl, stubs, body)
    local saved = {}
    for name, stub in pairs(stubs) do
      saved[name], tbl[name] = tbl[name], stub
    end
    local called, err = pcall(body)
    -- over `stubs`: an entry that was not there before is nil again, too
    for name in pairs(stubs) do
      tbl[name] = saved[name]
    end
    if not called then
      error(err, 0)
    end
  end

  -- ── bulk rename: does the folder fold case? ──────────────────────────────
  -- `a.txt` and `A.TXT` as two files with one rounded number, where case counts.
  do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "mine\n")
    local real_stat, real_lstat = uv.fs_stat, uv.fs_lstat
    local real_scandir, real_next = uv.fs_scandir, uv.fs_scandir_next
    local function look(real)
      return function(path, ...)
        local name = path:match("[^/\\]+$")
        if name == "a.txt" or name == "A.TXT" then
          local st = real(dir .. "a.txt")
          st.ino = BIG
          return st
        end
        return real(path, ...)
      end
    end
    local listed
    local stubs = {
      fs_stat = look(real_stat),
      fs_lstat = look(real_lstat),
      fs_scandir = function(path)
        if uv.fs_realpath(path) == uv.fs_realpath(dir) then
          return { left = vim.list_slice(listed) }
        end
        return real_scandir(path)
      end,
      fs_scandir_next = function(handle)
        if type(handle) == "table" then
          return table.remove(handle.left, 1)
        end
        return real_next(handle)
      end,
    }
    local plan = { { old = dir .. "a.txt", new = dir .. "A.TXT" } }
    with(uv, stubs, function()
      listed = { "a.txt", "A.TXT" }
      local two = bulk.analyze(plan)
      eq(two.case_insensitive, false, "two entries: the folder knows the case")
      eq(two.status[1], "exists", "two entries: the other file is not taken for the source")
      listed = { "a.txt" }
      eq(bulk.analyze(plan).case_insensitive, true, "one entry under both spellings")
    end)
  end

  -- ── git mv that fails: only the own placeholder is removed ───────────────
  local function git_in(dir, ...)
    return vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
  end
  local dir = H.tmpdir()
  H.write_file(dir .. "a.txt", "mine\n")
  if fn.executable("git") ~= 1 or git_in(dir, "init", "-q").code ~= 0 then
    print("skip  rounded_file_number_spec.lua: git not usable")
    return
  end
  git_in(dir, "add", "a.txt")
  H.edit(dir .. "a.txt")

  local real_lstat, real_fstat = uv.fs_lstat, uv.fs_fstat
  local function rounded(st)
    if st then
      st.ino, st.birthtime, st.mtime = BIG, { sec = 1, nsec = 0 }, { sec = 2, nsec = 0 }
    end
    return st
  end
  ---A git mv that fails; `meanwhile` happens at the name before. Numbers and times are all one: they cannot tell.
  local function failing(meanwhile)
    with(git, {
      mv = function(_, new)
        if meanwhile then
          meanwhile(new)
        end
        return false, "index.lock exists"
      end,
    }, function()
      with(uv, {
        fs_fstat = function(fd)
          return rounded(real_fstat(fd))
        end,
        fs_lstat = function(path)
          local st, err, code = real_lstat(path)
          if path:match("b%.txt$") then
            st = rounded(st)
          end
          return st, err, code
        end,
      }, function()
        local done = file.rename("b.txt", { git_aware = true })
        eq(done, false, "git mv fails: reported")
      end)
    end)
  end
  local b = dir .. "b.txt"

  failing(function(new)
    fn.delete(new)
    H.write_file(new, "")
  end)
  ok(real_lstat(b), "git mv fails: the empty file of somebody else stays")
  fn.delete(b)

  local size
  failing(function(new)
    size = real_lstat(new).size
    H.write_file(new, ("x"):rep(size))
  end)
  eq(real_lstat(b) and real_lstat(b).size, size, "git mv fails: a file of the same size stays")
  fn.delete(b)

  failing()
  eq(real_lstat(b), nil, "git mv fails: the own placeholder is removed")

  -- the mark cannot be written: no placeholder stays and git is not started
  local started = false
  with(git, {
    mv = function()
      started = true
      return false, "not reached"
    end,
  }, function()
    with(uv, {
      fs_write = function()
        return nil, "ENOSPC: no space left on device"
      end,
    }, function()
      eq((file.rename("b.txt", { git_aware = true })), false, "no mark: reported")
    end)
  end)
  eq(started, false, "no mark: git is not started")
  eq(real_lstat(b), nil, "no mark: no placeholder stays")

  -- an asset that was offered for deletion, and another file moved to its path
  -- while the question was open: all but the change time agree
  local asset = dir .. "shot.png"
  H.write_file(asset, "x")
  local changed = { sec = 1, nsec = 0 }
  local offered
  with(package.loaded, {
    ["filetree.refs"] = {
      outgoing_assets_mode = function()
        return "auto"
      end,
      outgoing_assets = function(_, _, cb)
        cb({ { resolved = asset, is_asset = true, still_referenced = false } })
      end,
    },
  }, function()
    with(uv, {
      fs_lstat = function(path)
        local st, err, code = real_lstat(path)
        if st then
          st = rounded(st)
          st.ctime = changed
        end
        return st, err, code
      end,
    }, function()
      require("fileops.integrations.filetree_assets").confirm(dir .. "note.md", function(approved)
        offered = approved and approved[1]
      end)
      ok(offered, "asset: offered")
      eq((offered.fileops_unchanged()), true, "asset: still the one that was offered")
      changed = { sec = 3, nsec = 0 }
      eq((offered.fileops_unchanged()), false, "asset: another file at the path")
    end)
  end)
end

return function(H)
  H.run_preserved(spec)
end
