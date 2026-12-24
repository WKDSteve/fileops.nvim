-- TESTS/destination_buffer_spec.lua — move!/rename! onto a file that is open in a buffer.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local api = vim.api

  for _, op in ipairs({ "move", "rename" }) do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "new\n")
    H.write_file(dir .. "b.txt", "old\n")
    local target = H.edit(dir .. "b.txt")
    H.edit(dir .. "a.txt")
    ok(file[op]("b.txt", { bang = true }), op .. "! onto an open file")
    eq(vim.fn.expand("%:t"), "b.txt", op .. "!: the buffer has the new name")
    eq(api.nvim_buf_get_lines(0, 0, -1, false)[1], "new", op .. "!: and its text")
    eq(api.nvim_buf_is_valid(target), false, op .. "!: the replaced file's buffer is closed")

    H.write_file(dir .. "c.txt", "c\n")
    local other = H.edit(dir .. "c.txt")
    api.nvim_buf_set_lines(other, 0, -1, false, { "unsaved" })
    H.edit(dir .. "b.txt")
    local done, why = file[op]("c.txt", { bang = true })
    eq(done, false, op .. "! onto a file with unsaved changes is refused")
    ok(tostring(why):find("unsaved changes", 1, true), "... saying why: " .. tostring(why))
    eq(vim.fn.filereadable(dir .. "b.txt"), 1, "... nothing was moved")
    vim.bo[other].modified = false
  end
end

return function(H)
  H.run_preserved(spec)
end
