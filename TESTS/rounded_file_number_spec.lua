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
    for name, real in pairs(saved) do
      tbl[name] = real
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
  local early = { sec = 1, nsec = 0 }
  ---A git mv that fails, with the number of the placeholder rounded. After it `changed` of the file at the name is
  ---another time: "mtime" for somebody else's empty file with the same rounded number, "birthtime" for what a move
  ---does on NTFS.
  local function failing(changed)
    local after = false
    with(git, {
      mv = function()
        after = true
        return false, "index.lock exists"
      end,
    }, function()
      with(uv, {
        fs_fstat = function(fd)
          local st = real_fstat(fd)
          if st then
            st.ino = BIG
          end
          return st
        end,
        fs_lstat = function(path)
          local st, err, code = real_lstat(path)
          if st and path:match("b%.txt$") then
            st.ino = BIG
            if after then
              st[changed] = early
            end
          end
          return st, err, code
        end,
      }, function()
        local done = file.rename("b.txt", { git_aware = true })
        eq(done, false, "git mv fails: reported")
      end)
    end)
  end

  failing("mtime")
  ok(real_lstat(dir .. "b.txt"), "git mv fails: the empty file of somebody else stays")
  fn.delete(dir .. "b.txt")
  failing("birthtime")
  eq(real_lstat(dir .. "b.txt"), nil, "git mv fails: the own placeholder is removed")
end

return function(H)
  H.run_preserved(spec)
end
