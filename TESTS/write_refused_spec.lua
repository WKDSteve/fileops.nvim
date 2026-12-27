-- TESTS/write_refused_spec.lua — a `:File write` that cannot write leaves the buffer its name, also
-- for a read-only buffer and for a folder at the destination.

local function spec(H)
  local eq = H.eq
  local file = require("fileops.ops.file")
  local api, fn = vim.api, vim.fn

  local dir = H.tmpdir()
  H.write_file(dir .. "r.txt", "r\n")
  H.write_file(dir .. "folder/inside.txt", "x\n")
  local buf = H.edit(dir .. "r.txt")
  local name = api.nvim_buf_get_name(buf)

  vim.bo[buf].readonly = true
  local done, why = file.edit_new("new.txt", { write = true })
  eq(done, false, "a read-only buffer is not written")
  eq(tostring(why):find("readonly", 1, true) ~= nil, true, "... saying why: " .. tostring(why))
  eq(api.nvim_buf_get_name(buf), name, "... and keeps its name")

  done = file.edit_new(dir .. "new.txt", { write = true, bang = true })
  eq(done, true, "with ! it is written")
  eq(fn.filereadable(dir .. "new.txt"), 1, "... to the new file")

  local now = api.nvim_buf_get_name(buf)
  vim.bo[buf].readonly = false
  done, why = file.edit_new(dir .. "folder", { write = true, bang = true })
  eq(done, false, "a folder is not written over")
  eq(tostring(why):find("directory", 1, true) ~= nil, true, "... saying why: " .. tostring(why))
  eq(api.nvim_buf_get_name(buf), now, "... and the buffer keeps its name")
end

return function(H)
  H.run_preserved(spec)
end
