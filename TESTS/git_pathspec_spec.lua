-- TESTS/git_pathspec_spec.lua — util/git.lua: a file name is no pattern for git either.
-- Real git in a temp repository, as in git_spec.lua.

local function spec(H)
  local eq, ok = H.eq, H.ok
  if H.is_windows() then
    print("n/a   git_pathspec_spec.lua: checked where git gets the name as it is")
    return
  end
  local git = require("fileops.util.git")
  local dir = H.tmpdir()
  local function run(...)
    return vim.system({ ... }, { text = true, cwd = dir }):wait()
  end
  if run("git", "init", "-q").code ~= 0 then
    print("skip  git_pathspec_spec.lua: git not usable")
    return
  end
  for _, name in ipairs({ "note[12].md", "note1.md", "note2.md" }) do
    H.write_file(dir .. name, name)
  end
  run("git", "add", ".")

  local rm_ok, err = git.rm(dir .. "note[12].md")
  ok(rm_ok, "git rm of note[12].md: " .. tostring(err))
  eq(vim.fn.filereadable(dir .. "note[12].md"), 0, "note[12].md is deleted")
  eq(vim.fn.filereadable(dir .. "note1.md"), 1, "note1.md is not")
  eq(vim.fn.filereadable(dir .. "note2.md"), 1, "note2.md is not")

  H.write_file(dir .. "note[12].md", "new and never added")
  local tracked
  git.is_tracked_async(dir .. "note[12].md", function(t)
    tracked = t
  end)
  vim.wait(10000, function()
    return tracked ~= nil
  end, 10)
  eq(tracked, false, "an untracked note[12].md is not tracked because note1.md is")
end

return function(H)
  H.run_preserved(spec)
end
