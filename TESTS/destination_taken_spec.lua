-- TESTS/destination_taken_spec.lua — a destination is taken by a dangling link and by a folder, too.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local bulk = require("fileops.ops.bulk")
  local dir = H.tmpdir()

  H.write_file(dir .. "a.txt", "a")
  vim.fn.mkdir(dir .. "sub")
  H.edit(dir .. "a.txt")
  local moved, why = file.move("sub", { bang = true })
  eq(moved, false, "move onto a folder is refused")
  ok(tostring(why):find("is a directory", 1, true), "... saying why: " .. tostring(why))

  if not vim.uv.fs_symlink("nowhere", dir .. "b.txt") then
    print("n/a   destination_taken_spec.lua: no symlinks here")
    return
  end
  local function link()
    return (vim.uv.fs_readlink(dir .. "b.txt"))
  end
  eq(file.move("b.txt"), false, "move onto a dangling link is refused without !")
  eq(link(), "nowhere", "... the link stays")
  eq(file.copy("b.txt"), false, "copy onto it is refused as well")
  eq(vim.fn.filereadable(dir .. "nowhere"), 0, "... and writes nothing through it")

  local plan = bulk.plan(dir, "^a%.txt$", "b.txt")
  eq(bulk.analyze(plan).status[1], "exists", "the bulk preview knows about the link")
  eq((bulk.execute(plan, {})), 0, "bulk rename onto it is refused without !")
  eq(link(), "nowhere", "... the link stays there, too")
end

return function(H)
  H.run_preserved(spec)
end
