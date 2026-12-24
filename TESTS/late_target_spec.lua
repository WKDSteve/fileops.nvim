-- TESTS/late_target_spec.lua — ops/file.lua and ops/bulk.lua without `!`: a destination that turns up after it was
-- looked for is not replaced. git runs in a repository of its own below the temp folder.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local bulk = require("fileops.ops.bulk")
  local git = require("fileops.util.git")
  local fsops = require("lib.nvim.cross.fs.mutate")
  local uv = vim.uv or vim.loop
  local fn = vim.fn

  ---Run `f` with `tbl[key]` replaced.
  local function with(tbl, key, value, f)
    local real = tbl[key]
    tbl[key] = value
    local called, err = pcall(f, real)
    tbl[key] = real
    if not called then
      error(err, 0)
    end
  end

  local function content(path)
    return fn.filereadable(path) == 1 and table.concat(fn.readfile(path), "\n") or nil
  end

  local function names(dir)
    return table.concat(
      vim.tbl_filter(function(name)
        return name ~= ".git"
      end, fn.readdir(dir)),
      " "
    )
  end

  local dir
  local function fresh()
    dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "mine\n")
    H.edit(dir .. "a.txt")
  end

  ---The destination turns up after the look, before the first thing is written: `ensure_parent` runs in between.
  local function late(op, opts)
    local done, msg
    local real = file.ensure_parent
    with(file, "ensure_parent", function(path)
      H.write_file(dir .. "b.txt", "somebody's\n")
      return real(path)
    end, function()
      done, msg = file[op]("b.txt", opts)
    end)
    return done, msg
  end

  local function stays(op, what, opts)
    local done, msg = late(op, opts)
    eq(done, false, what .. ": refused")
    ok(
      tostring(msg):find("already exists (use ! to overwrite)", 1, true),
      what .. ": " .. tostring(msg)
    )
    eq(content(dir .. "b.txt"), "somebody's", what .. ": the file that turned up stays")
    eq(content(dir .. "a.txt"), "mine", what .. ": so does the source")
    eq(names(dir), "a.txt b.txt", what .. ": nothing else is left")
    eq(
      fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"),
      "a.txt",
      what .. ": the buffer keeps its name"
    )
  end

  if fsops.has_excl then
    for _, op in ipairs({ "rename", "move", "duplicate", "copy" }) do
      fresh()
      stays(op, op, {})
      fresh()
      ok((late(op, { bang = true })), op .. "!: done")
      eq(content(dir .. "b.txt"), "mine", op .. "!: replaces it")
      fresh()
      ok((file[op]("b.txt", {})), op .. ": a free name is taken")
      eq(content(dir .. "b.txt"), "mine", op .. ": with the content")
    end

    -- bulk rename: one of two destinations turns up
    fresh()
    H.write_file(dir .. "c.txt", "mine too\n")
    local plan = {
      { old = dir .. "a.txt", new = dir .. "b.txt" },
      { old = dir .. "c.txt", new = dir .. "d.txt" },
    }
    local renamed, err
    with(fsops, "rename_file", nil, function(real)
      fsops.rename_file = function(from, to, o)
        if to == plan[1].new then
          H.write_file(to, "somebody's\n")
        end
        return real(from, to, o)
      end
      renamed, err = bulk.execute(plan, {})
    end)
    eq(renamed, 1, "bulk: the other file is renamed")
    ok(
      tostring(err):find("already exists (use ! to overwrite)", 1, true),
      "bulk: " .. tostring(err)
    )
    eq(content(dir .. "b.txt"), "somebody's", "bulk: the file that turned up stays")
    eq(content(dir .. "a.txt"), "mine", "bulk: so does the source")
  else
    print("skip  late_target_spec.lua: this lib.nvim has no `excl`")
  end

  -- an older lib.nvim: works as before
  for _, op in ipairs({ "rename", "duplicate" }) do
    fresh()
    with(fsops, "has_excl", nil, function()
      ok((file[op]("b.txt", {})), op .. ", older lib.nvim: done")
      eq(content(dir .. "b.txt"), "mine", op .. ", older lib.nvim: the content")
    end)
  end

  -- tracked files
  local function run(...)
    return vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
  end
  local function repo()
    fresh()
    if fn.executable("git") ~= 1 or run("init", "-q").code ~= 0 then
      return false
    end
    run("add", "a.txt")
    return true
  end
  if not repo() then
    print("skip  late_target_spec.lua: git not usable")
    return
  end
  local aware = { git_aware = true }
  local function tracked()
    return vim.trim(run("ls-files").stdout):gsub("%s+", " ")
  end
  local function no_link()
    return nil, "EPERM: operation not permitted", "EPERM"
  end
  for _, how in ipairs({ "hard link", "no hard links" }) do
    with(uv, "fs_link", how == "hard link" and uv.fs_link or no_link, function()
      repo()
      stays("rename", "git mv, " .. how, aware)
      eq((tracked()), "a.txt", "git mv, " .. how .. ": the index stays")

      -- the name is taken before git starts, so nobody can make a file there
      repo()
      local second
      with(git, "mv", nil, function(real)
        git.mv = function(...)
          second = select(3, uv.fs_open(dir .. "b.txt", "wx", 420))
          return real(...)
        end
        local done, msg = file.rename("b.txt", aware)
        ok(done, "git mv, " .. how .. ": done: " .. tostring(msg))
      end)
      eq(second, "EEXIST", "git mv, " .. how .. ": the name is taken while git runs")
      eq(names(dir), "b.txt", "git mv, " .. how .. ": the old name is gone")
      eq(content(dir .. "b.txt"), "mine", "git mv, " .. how .. ": the content")
      eq((tracked()), "b.txt", "git mv, " .. how .. ": the index follows")

      repo()
      with(git, "mv", function()
        return false, "index.lock exists"
      end, function()
        local done, msg = file.rename("b.txt", aware)
        eq(done, false, "git mv fails, " .. how .. ": reported")
        ok(msg:find("index.lock exists", 1, true), "git mv fails, " .. how .. ": " .. msg)
      end)
      eq(names(dir), "a.txt", "git mv fails, " .. how .. ": the new name is free again")
      eq(content(dir .. "a.txt"), "mine", "git mv fails, " .. how .. ": the file stays")
    end)
  end
  repo()
  ok((late("rename", { git_aware = true, bang = true })), "git mv, with !: done")
  eq(content(dir .. "b.txt"), "mine", "git mv, with !: replaces it")
end

return function(H)
  H.run_preserved(spec)
end
