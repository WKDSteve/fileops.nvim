-- TESTS/respelling_spec.lua — ops/file.lua: `Foo.txt` to `foo.txt` without `!`.
--
-- A file system that ignores case is played by stand-ins for libuv (a name that is there is found in any case) and
-- by 'fileignorecase' for the buffer names. git runs in a repository of its own below the temp folder.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local fsops = require("lib.nvim.cross.fs.mutate")
  local uv = vim.uv or vim.loop
  local fn, api = vim.fn, vim.api

  if not fsops.is_respelling then
    print("skip  respelling_spec.lua: this lib.nvim has no `is_respelling`")
    return
  end

  local dir
  local function names()
    return table.concat(
      vim.tbl_filter(function(name)
        return name ~= ".git"
      end, fn.readdir(dir)),
      " "
    )
  end
  local function content(name)
    return table.concat(fn.readfile(dir .. name), "\n")
  end
  local function shown()
    return fn.fnamemodify(api.nvim_buf_get_name(0), ":t")
  end
  local function fresh()
    dir = H.tmpdir()
    H.write_file(dir .. "Foo.txt", "mine\n")
    H.edit(dir .. "Foo.txt")
  end

  ---The name as it stands in the folder.
  local function on_disk(path)
    local parent, name = tostring(path):match("^(.*)/([^/]+)$")
    if parent and fn.isdirectory(parent) == 1 then
      for entry in vim.fs.dir(parent) do
        if fn.tolower(entry) == fn.tolower(name) then
          return parent .. "/" .. entry
        end
      end
    end
    return path
  end

  local function case_blind(f)
    local real = {}
    for _, name in ipairs({ "fs_lstat", "fs_stat", "fs_open", "fs_unlink", "fs_link", "fs_rename" }) do
      real[name] = uv[name]
    end
    local ignored = vim.o.fileignorecase
    vim.o.fileignorecase = true
    for _, name in ipairs({ "fs_lstat", "fs_stat", "fs_open", "fs_unlink" }) do
      uv[name] = function(path, ...)
        return real[name](on_disk(path), ...)
      end
    end
    uv.fs_link = function(from, to)
      return real.fs_link(on_disk(from), on_disk(to))
    end
    uv.fs_rename = function(from, to)
      local old, there = on_disk(from), on_disk(to)
      return real.fs_rename(old, there == old and to or there)
    end
    local called, err = pcall(f)
    for name, value in pairs(real) do
      uv[name] = value
    end
    vim.o.fileignorecase = ignored
    if not called then
      error(err, 0)
    end
  end

  local function git(...)
    return vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
  end
  local function renamed(op, what, opts)
    case_blind(function()
      local done, msg = file[op]("foo.txt", opts)
      ok(done, what .. ": done: " .. tostring(msg))
    end)
    eq(names(), "foo.txt", what .. ": the new name, and only that")
    eq(content("foo.txt"), "mine", what .. ": the content")
    eq(shown(), "foo.txt", what .. ": the buffer has the new name")
    ok(pcall(vim.cmd, "silent write"), what .. ": and can be written")
    eq(names(), "foo.txt", what .. ": under that name")
  end

  for _, op in ipairs({ "rename", "move" }) do
    fresh()
    renamed(op, op, {})
  end

  -- everything else that is there still needs the `!`
  fresh()
  H.write_file(dir .. "Bar.txt", "somebody's\n")
  case_blind(function()
    local done, msg = file.rename("bar.txt", {})
    eq(done, false, "another file in other case: refused")
    ok(
      msg:find("already exists (use ! to overwrite)", 1, true),
      "another file in other case: " .. msg
    )
    eq((file.copy("foo.txt", {})), false, "a copy onto itself: refused")
    eq((file.copy("foo.txt", { bang = true })), false, "a copy! onto itself: refused")
  end)
  eq(names(), "Bar.txt Foo.txt", "refused: nothing changes")
  eq(content("Foo.txt") .. content("Bar.txt"), "minesomebody's", "refused: nor in the files")

  -- with a lib.nvim that cannot tell as before
  fresh()
  local real = fsops.is_respelling
  fsops.is_respelling = nil
  local called, err = pcall(case_blind, function()
    eq((file.rename("foo.txt", {})), false, "older lib.nvim: refused")
  end)
  fsops.is_respelling = real
  ok(called, "older lib.nvim: " .. tostring(err))
  eq(names(), "Foo.txt", "older lib.nvim: nothing changes")

  -- a file system that knows the case: `foo.txt` is another entry, be it the same file
  fresh()
  if not uv.fs_lstat(dir .. "foo.txt") then
    H.write_file(dir .. "foo.txt", "somebody's\n")
    eq((file.rename("foo.txt", {})), false, "two files: refused")
    eq(content("Foo.txt") .. content("foo.txt"), "minesomebody's", "two files: both stay")
    os.remove(dir .. "foo.txt")
    if uv.fs_link(dir .. "Foo.txt", dir .. "foo.txt") then
      eq((file.rename("foo.txt", {})), false, "two hard links: refused")
      eq(names(), "Foo.txt foo.txt", "two hard links: both stay")
      eq(shown(), "Foo.txt", "two hard links: the buffer keeps its name")
    end
  end

  -- tracked by git
  for _, op in ipairs({ "rename", "move" }) do
    fresh()
    if fn.executable("git") ~= 1 or git("init", "-q").code ~= 0 then
      print("skip  respelling_spec.lua: git not usable")
      return
    end
    git("add", "Foo.txt")
    renamed(op, "git mv, " .. op, { git_aware = true })
    eq(vim.trim(git("ls-files").stdout), "foo.txt", "git mv, " .. op .. ": the index follows")

    fresh()
    git("init", "-q")
    git("add", "Foo.txt")
    if not uv.fs_lstat(dir .. "foo.txt") then
      H.write_file(dir .. "foo.txt", "somebody's\n")
      eq((file[op]("foo.txt", { git_aware = true })), false, "git mv, two files: refused")
      eq(content("foo.txt"), "somebody's", "git mv, two files: git does not replace it")
    end
  end
end

return function(H)
  H.run_preserved(spec)
end
