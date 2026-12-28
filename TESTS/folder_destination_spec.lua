-- TESTS/folder_destination_spec.lua — a destination that ends in "/" names a folder, not a file:
-- refused, and no folder is made on the way.

local function spec(H)
  local eq = H.eq
  local file = require("fileops.ops.file")
  local fn = vim.fn

  for _, op in ipairs({
    "touch",
    "move",
    "rename",
    "copy",
    "duplicate",
    "edit_new",
    "save_as",
    "write_to",
  }) do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "a\n")
    H.edit(dir .. "a.txt")
    -- some ops resolve against the current directory: that is the temporary one too
    fn.chdir(dir)

    local done, why = file[op]("new/")
    eq(done, false, op .. " new/ is refused")
    eq(
      tostring(why):find("names a folder", 1, true) ~= nil,
      true,
      "... saying why: " .. tostring(why)
    )
    eq(fn.isdirectory(dir .. "new"), 0, "... no folder is made")
    eq(fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"), "a.txt", "... the buffer keeps its name")
    eq(fn.filereadable(dir .. "a.txt"), 1, "... the file stays")
  end
end

return function(H)
  H.run_preserved(spec)
end
