-- TESTS/write_existing_spec.lua — `:File write` onto an existing file without `!` changes nothing.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local dir = H.tmpdir()
  H.write_file(dir .. "a.txt", "a\n")
  H.write_file(dir .. "b.txt", "b\n")
  H.edit(dir .. "a.txt")

  local done, why = file.edit_new(dir .. "b.txt", { write = true })
  eq(done, false, "refused without !")
  ok(tostring(why):find("write failed", 1, true), "... saying so: " .. tostring(why))
  eq(vim.fn.expand("%:t"), "a.txt", "the buffer keeps its name")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
  vim.cmd("silent write")
  eq(vim.fn.readfile(dir .. "a.txt")[1], "changed", "... and :w its file")
  eq(vim.fn.readfile(dir .. "b.txt")[1], "b", "the other file is untouched")
end

return function(H)
  H.run_preserved(spec)
end
