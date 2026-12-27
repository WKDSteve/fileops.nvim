-- TESTS/cycle_split_spec.lua — next/prev in one window leaves the other windows of the file open.

local function spec(H)
  local eq = H.eq
  local cycle = require("fileops.ops.cycle")
  local api, fn = vim.api, vim.fn

  local home = api.nvim_get_current_win()
  vim.cmd("silent! only!")

  local dir = H.tmpdir()
  H.write_file(dir .. "1.txt", "1\n")
  H.write_file(dir .. "2.txt", "2\n")
  local one = H.edit(dir .. "1.txt")
  -- the window the runner gave is the one navigated in: the spec leaves it open
  vim.cmd("split")
  local first = api.nvim_get_current_win()
  api.nvim_set_current_win(home)
  local second = home

  local opts = { open_target = "replace", wrap = true }
  eq(cycle.navigate(dir, "next", opts, 1), true, "next")
  eq(api.nvim_win_is_valid(first), true, "the other window of the file stays open")
  eq(api.nvim_win_get_buf(first), one, "... and keeps showing it")
  eq(fn.fnamemodify(api.nvim_buf_get_name(0), ":t"), "2.txt", "this window shows the next file")
  eq(api.nvim_get_current_win(), second, "... and stays current")

  -- shown nowhere else: the old buffer is still removed
  api.nvim_win_close(first, true)
  local two = api.nvim_get_current_buf()
  eq(cycle.navigate(dir, "next", opts, 1), true, "next again")
  eq(api.nvim_buf_is_valid(two) and vim.bo[two].buflisted or false, false, "the old buffer is gone")

  vim.cmd("silent! only!")
end

return function(H)
  H.run_preserved(spec)
end
