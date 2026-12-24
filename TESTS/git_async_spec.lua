-- TESTS/git_async_spec.lua — util/git.lua: is_tracked_async
-- against a real temp git repo. Mirrors git_spec.lua's blocking coverage; the
-- point here is only that the async twin agrees with it and never block the
-- caller past the callback (waited for via vim.wait, same as any other
-- vim.system callback consumer would).

local function spec(H)
  local eq, ok = H.eq, H.ok
  local git = require("fileops.util.git")

  local dir = H.tmpdir()

  local function run(...)
    return vim.system({ ... }, { text = true, cwd = dir }):wait()
  end

  local init_res = run("git", "init", "-q")
  if init_res.code ~= 0 then
    print("skip  git_async_spec.lua: git not usable (" .. tostring(init_res.stderr) .. ")")
    return
  end
  run("git", "config", "user.email", "test@example.com")
  run("git", "config", "user.name", "Test")

  local tracked_path = dir .. "tracked.txt"
  H.write_file(tracked_path, "hello")
  run("git", "add", "tracked.txt")
  run("git", "commit", "-q", "-m", "add tracked.txt")

  local untracked_path = dir .. "untracked.txt"
  H.write_file(untracked_path, "hello")

  ---@internal
  ---Drive an `_async` call to completion and return whatever it passed its
  ---callback, the same way `git_spec.lua` calls the blocking function directly.
  ---@param fn fun(cb: fun(...))
  ---@return any ...
  local function await(fn)
    local done, results = false, {}
    fn(function(...)
      done = true
      results = { ... }
    end)
    local ok_wait = vim.wait(2000, function()
      return done
    end, 10)
    ok(ok_wait, "async call completed within timeout")
    return results[1], results[2]
  end

  -- is_tracked_async
  ok(
    await(function(cb)
      git.is_tracked_async(tracked_path, cb)
    end),
    "is_tracked_async: true for a committed file"
  )
  ok(not await(function(cb)
    git.is_tracked_async(untracked_path, cb)
  end), "is_tracked_async: false for a never-added file")

  -- the repository names a program for its status questions; lib.nvim.git keeps it from running
  if H.is_windows() or not pcall(require, "lib.nvim.git.safe") then
    print("n/a   git_async_spec.lua: core.fsmonitor needs a shell and lib.nvim.git.safe")
    return
  end
  local marker = dir .. "ran"
  H.write_file(dir .. "monitor.sh", "#!/bin/sh\n: > '" .. marker .. "'\n")
  assert(vim.uv.fs_chmod(dir .. "monitor.sh", 448)) -- 0700
  run("git", "config", "core.fsmonitor", dir .. "monitor.sh")
  run("git", "ls-files", "--error-unmatch", "--", "tracked.txt")
  ok(vim.uv.fs_stat(marker) ~= nil, "a plain git runs it: the case tests what it says")
  vim.fn.delete(marker)
  ok(
    await(function(cb)
      git.is_tracked_async(tracked_path, cb)
    end),
    "is_tracked_async: true in a repository with core.fsmonitor"
  )
  eq(vim.uv.fs_stat(marker), nil, "is_tracked_async does not run the program of the repository")
end

return function(H)
  H.run_preserved(spec)
end
