-- TESTS/cycle_dialog_window_spec.lua — the unsaved-changes question of next/prev stays open while
-- another window is entered: its answer is about the buffer it was asked for.

local function spec(H)
  local eq = H.eq
  local cycle = require("fileops.ops.cycle")
  local api, fn = vim.api, vim.fn

  local answer
  H.stub("ui.kit", {
    confirm = function(o)
      answer = o.on_answer
    end,
  })

  local function read(path)
    return fn.filereadable(path) == 1 and table.concat(fn.readfile(path), "\n") or nil
  end

  local home = api.nvim_get_current_win()
  local dir, other_dir, asked, asked_win, other, other_win

  local function ask()
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    dir, other_dir = H.tmpdir(), H.tmpdir()
    H.write_file(dir .. "1.txt", "1\n")
    H.write_file(dir .. "2.txt", "2\n")
    H.write_file(other_dir .. "other.txt", "other\n")
    other = H.edit(other_dir .. "other.txt")
    other_win = api.nvim_get_current_win()
    vim.cmd("split")
    asked = H.edit(dir .. "1.txt")
    asked_win = api.nvim_get_current_win()
    api.nvim_buf_set_lines(asked, 0, -1, false, { "typed in 1" })
    cycle.navigate(
      dir,
      "next",
      { open_target = "replace", wrap = true, confirm_on_modified = true },
      1
    )
    api.nvim_set_current_win(other_win)
    api.nvim_buf_set_lines(other, 0, -1, false, { "not meant to be written" })
  end

  local function shown(win)
    return fn.fnamemodify(api.nvim_buf_get_name(api.nvim_win_get_buf(win)), ":t")
  end

  for _, choice in ipairs({ "Save and open", "Discard changes and open" }) do
    ask()
    H.notifications(function()
      answer(choice)
    end)
    eq(read(other_dir .. "other.txt"), "other", choice .. ": the other file is not written")
    eq(vim.bo[other].modified, true, choice .. ": the other buffer keeps its changes")
    eq(shown(other_win), "other.txt", choice .. ": the other window shows its file")
    eq(shown(asked_win), "2.txt", choice .. ": the next file opens where it was asked for")
    eq(api.nvim_get_current_win(), other_win, choice .. ": the focus stays")
    if choice == "Save and open" then
      eq(read(dir .. "1.txt"), "typed in 1", choice .. ": the asked buffer was saved")
    end
    vim.bo[asked].modified, vim.bo[other].modified = false, false
  end

  -- the asked window is gone when the answer comes: nothing happens
  ask()
  vim.o.hidden = true
  api.nvim_win_close(asked_win, true)
  local seen = H.notifications(function()
    answer("Save and open")
  end)
  eq(read(dir .. "1.txt"), "1", "window closed: nothing is written")
  eq(shown(other_win), "other.txt", "window closed: no file is opened elsewhere")
  eq(H.notified(seen, "no longer shows"), true, "window closed: said")
  vim.bo[asked].modified, vim.bo[other].modified = false, false

  api.nvim_set_current_win(home)
  vim.cmd("silent! only!")
end

return function(H)
  H.run_preserved(spec)
end
