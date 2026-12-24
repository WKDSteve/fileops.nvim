-- TESTS/overwrite_copy_spec.lua — ops/file.lua: a copy that fails leaves the file it was to replace.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local fsops = require("lib.nvim.cross.fs.mutate")
  local dir = H.tmpdir()
  local function content(name)
    return table.concat(vim.fn.readfile(dir .. name), "\n")
  end
  H.write_file(dir .. "a.txt", "new\n")
  H.write_file(dir .. "b.txt", "old\n")
  H.edit(dir .. "a.txt")

  -- What libuv does when the disk is full: the target is emptied, then removed.
  local real = fsops.copy_file
  ---@diagnostic disable-next-line: duplicate-set-field
  fsops.copy_file = function(_, dst)
    H.write_file(dst, "ne")
    vim.uv.fs_unlink(dst)
    return false, "ENOSPC: no space left on device"
  end
  local called, copied = pcall(file.copy, "b.txt", { bang = true })
  fsops.copy_file = real
  ok(called, "copy! does not raise")
  eq(copied, false, "a failed copy! says so")
  eq(vim.fn.filereadable(dir .. "b.txt"), 1, "the old file is still there")
  eq(content("b.txt"), "old", "... with its content")

  ok(file.copy("b.txt", { bang = true }), "copy! that works")
  eq(content("b.txt"), "new", "... replaces the file")
  eq(#vim.fn.readdir(dir), 2, "... and leaves nothing beside it")
end

return function(H)
  H.run_preserved(spec)
end
