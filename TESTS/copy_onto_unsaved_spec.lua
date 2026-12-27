-- TESTS/copy_onto_unsaved_spec.lua — copy!/duplicate! onto a file open with unsaved changes is
-- refused, as move! and rename! are.

local function spec(H)
  local eq = H.eq
  local file = require("fileops.ops.file")
  local api, fn = vim.api, vim.fn

  local function read(path)
    return fn.filereadable(path) == 1 and table.concat(fn.readfile(path), "\n") or nil
  end

  for _, op in ipairs({ "copy", "duplicate" }) do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "a\n")
    H.write_file(dir .. "b.txt", "b\n")
    local other = H.edit(dir .. "b.txt")
    api.nvim_buf_set_lines(other, 0, -1, false, { "unsaved" })
    local mine = H.edit(dir .. "a.txt")

    local done, why = file[op]("b.txt", { bang = true })
    eq(done, false, op .. "! onto a file with unsaved changes is refused")
    eq(tostring(why):find("unsaved changes", 1, true) ~= nil, true, "... saying why: " .. why)
    eq(read(dir .. "b.txt"), "b", "... its file stays")
    eq(api.nvim_get_current_buf(), mine, "... and the buffer asked from stays current")

    -- also where the destination is only in the buffer so far
    local new = H.edit(dir .. "new.txt")
    api.nvim_buf_set_lines(new, 0, -1, false, { "typed, never written" })
    api.nvim_set_current_buf(mine)
    done = file[op]("new.txt")
    eq(done, false, op .. " onto a new file typed in a buffer is refused")
    eq(read(dir .. "new.txt"), nil, "... nothing was written")

    vim.bo[other].modified, vim.bo[new].modified = false, false
  end
end

return function(H)
  H.run_preserved(spec)
end
