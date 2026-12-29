-- TESTS/write_declined_spec.lua — rename, move, copy and duplicate save the buffer first. A `:write` that ends without
-- an error and without having written (the file changed on disk, "write to it (y/n)?" answered with n) stops them.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local api = vim.api

  local function read(path)
    local fd = assert(io.open(path, "rb"))
    local text = fd:read("*a")
    fd:close()
    return (text:gsub("\r", ""))
  end

  for _, op in ipairs({ "rename", "move", "copy", "duplicate" }) do
    local dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "theirs\n")
    H.write_file(dir .. "b.txt", "B\n")
    local buf = H.edit(dir .. "a.txt")
    api.nvim_buf_set_lines(buf, 0, -1, false, { "mine" })
    -- stands for the declined question: nothing is written, nothing is raised
    local id = api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = function() end })
    local done, why = file[op](dir .. "b.txt", { literal = true, bang = true })
    api.nvim_del_autocmd(id)
    eq(done, false, op .. " stops")
    ok(tostring(why):find("not written", 1, true), op .. " says why: " .. tostring(why))
    eq(read(dir .. "a.txt"), "theirs\n", op .. ": the file is where it was")
    eq(read(dir .. "b.txt"), "B\n", op .. ": the destination is not replaced")
    eq(api.nvim_buf_get_lines(buf, 0, -1, false)[1], "mine", op .. ": the text is still there")
    eq(vim.bo[buf].modified, true, op .. ": ... as unsaved")
    vim.bo[buf].modified = false
  end

  -- a buffer that an autocommand changes again after the write was written nevertheless
  local dir = H.tmpdir()
  H.write_file(dir .. "a.txt", "old\n")
  local buf = H.edit(dir .. "a.txt")
  api.nvim_buf_set_lines(buf, 0, -1, false, { "typed text" })
  api.nvim_create_autocmd("BufWritePost", {
    buffer = buf,
    once = true,
    callback = function()
      api.nvim_buf_set_lines(buf, -1, -1, false, { "added" })
    end,
  })
  local done, why = file.move(dir .. "b.txt", { literal = true })
  eq(done, true, tostring(why))
  eq(read(dir .. "b.txt"), "typed text\n", "moved with what was written")
  vim.bo[buf].modified = false
end

return function(H)
  H.run_preserved(spec)
end
