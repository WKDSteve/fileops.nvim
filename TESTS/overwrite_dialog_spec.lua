-- TESTS/overwrite_dialog_spec.lua — the "destination exists, overwrite?" question stays open while
-- another file is entered: the yes is about the file the command was typed for.

local function spec(H)
  local eq = H.eq
  local api, fn = vim.api, vim.fn
  require("fileops.config").setup({})
  require("fileops.bindings.usrcmds").register()

  local answer
  H.stub("ui.kit", {
    confirm = function(o)
      answer = o.on_answer
    end,
  })

  local function read(path)
    return fn.filereadable(path) == 1 and table.concat(fn.readfile(path), "\n") or nil
  end

  for _, sub in ipairs({ "rename", "move", "copy", "duplicate" }) do
    local one, two = H.tmpdir(), H.tmpdir()
    H.write_file(one .. "a.txt", "a of one\n")
    H.write_file(one .. "b.txt", "b of one\n")
    H.write_file(two .. "c.txt", "c of two\n")
    H.write_file(two .. "b.txt", "b of two\n")

    local asked = H.edit(one .. "a.txt")
    vim.cmd("File " .. sub .. " b.txt")
    local other = H.edit(two .. "c.txt")
    local seen = H.notifications(function()
      answer("Yes, overwrite")
    end)

    eq(read(one .. "b.txt"), "a of one", sub .. ": the file it was typed for took the place")
    eq(read(two .. "b.txt"), "b of two", sub .. ": the file beside the other one stays")
    eq(read(two .. "c.txt"), "c of two", sub .. ": the other file stays where it is")
    eq(api.nvim_get_current_buf(), other, sub .. ": the other buffer stays current")
    eq(#seen > 0, true, sub .. ": the result is said")
    vim.bo[asked].modified = false
  end

  -- the buffer is gone when the answer comes: nothing happens
  local dir = H.tmpdir()
  H.write_file(dir .. "a.txt", "a\n")
  H.write_file(dir .. "b.txt", "b\n")
  H.write_file(dir .. "c.txt", "c\n")
  local asked = H.edit(dir .. "a.txt")
  vim.cmd("File rename b.txt")
  H.edit(dir .. "c.txt")
  api.nvim_buf_delete(asked, { force = true })
  local seen = H.notifications(function()
    answer("Yes, overwrite")
  end)
  eq(read(dir .. "b.txt"), "b", "closed buffer: the destination stays")
  eq(read(dir .. "c.txt"), "c", "closed buffer: the current file stays")
  eq(H.notified(seen, "nothing done"), true, "closed buffer: said")
end

return function(H)
  H.run_preserved(spec)
end
