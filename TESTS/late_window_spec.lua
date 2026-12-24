-- TESTS/late_window_spec.lua — a prompt stays open while another window is entered: its answer
-- is about the file it was asked for, and the focus stays where the user has gone to.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local api, fn = vim.api, vim.fn
  -- not `fileops.setup()`: that registers once per session, and earlier specs have called it
  local lhs = { next_filtered = "gz1", bulk_rename = "gz2" }
  require("fileops.bindings.keymaps").setup(
    require("fileops.config").setup({ keymaps = { lhs = lhs } })
  )
  require("fileops.bindings.usrcmds").register()

  -- `kit.input` as it is seen from here: the answer comes when `submit` is called
  local submit
  H.stub("ui.kit", {
    input = function(o)
      submit = o.on_submit
    end,
    confirm = function(o)
      o.on_answer(o.choices[1])
    end,
  })

  local function key(mapped)
    fn.maparg(mapped, "n", false, true).callback()
  end

  local function read(path)
    return fn.filereadable(path) == 1 and table.concat(fn.readfile(path), "\n") or nil
  end

  local home = api.nvim_get_current_win()
  local dir, a, b
  ---asked/a.txt in one window (current), other/b.txt in a second one.
  local function fresh()
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    dir = H.tmpdir()
    H.write_file(dir .. "asked/a.txt", "a\n")
    H.write_file(dir .. "asked/z.txt", "z\n")
    H.write_file(dir .. "other/b.txt", "b\n")
    H.write_file(dir .. "other/z.txt", "other z\n")
    a, b = {}, {}
    b.buf = H.edit(dir .. "other/b.txt")
    b.win = api.nvim_get_current_win()
    vim.cmd("split")
    a.buf = H.edit(dir .. "asked/a.txt")
    a.win = api.nvim_get_current_win()
  end

  ---@param ask string|fun()
  ---@param answers string[]
  ---@param before? fun()  What happens while the prompt is open.
  ---@return table notifications
  local function detour(ask, answers, before)
    return H.notifications(function()
      if type(ask) == "string" then
        vim.cmd(ask)
      else
        ask()
      end
      api.nvim_set_current_win(b.win)
      if before then
        before()
      end
      for _, answer in ipairs(answers) do
        submit(answer)
      end
    end)
  end

  local function untouched(what)
    eq(api.nvim_get_current_win(), b.win, what .. ": the focus stays")
    eq(api.nvim_win_get_buf(b.win), b.buf, what .. ": the other window shows its buffer")
    eq(
      api.nvim_buf_get_name(b.buf),
      fn.fnamemodify(dir .. "other/b.txt", ":p"),
      what .. ": its name"
    )
    eq(read(dir .. "other/b.txt"), "b", what .. ": the other file")
  end

  local function name(buf)
    return fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
  end

  -- what each subcommand makes of `new.txt`: name of the asked buffer, a.txt, new.txt
  local cases = {
    rename = { "new.txt", nil, "a" },
    move = { "new.txt", nil, "a" },
    copy = { "a.txt", "a", "a" },
    duplicate = { "a.txt", "a", "a", opens = true },
    new = { "new.txt", "a", nil },
    write = { "new.txt", "a", "a" },
    saveas = { "new.txt", "a", "a" },
    writeto = { "a.txt", "a", "a" },
  }
  for sub, want in pairs(cases) do
    for _, closed in ipairs({ false, true }) do
      local what = sub .. (closed and ", window closed" or "")
      fresh()
      detour("File " .. sub, { dir .. "asked/new.txt" }, closed and function()
        vim.bo[a.buf].bufhidden = "hide"
        api.nvim_win_close(a.win, true)
      end)
      untouched(what)
      eq(name(a.buf), want[1], what .. ": the asked buffer")
      eq(read(dir .. "asked/a.txt"), want[2], what .. ": a.txt")
      eq(read(dir .. "asked/new.txt"), want[3], what .. ": new.txt")
      if want.opens then
        local opened = fn.bufwinid(dir .. "asked/new.txt")
        eq(opened, closed and -1 or a.win, what .. ": opens in the window it was asked in")
      end
    end
  end

  -- overwriting after the question is still about the asked file
  fresh()
  detour("File rename", { "z.txt" })
  eq(read(dir .. "asked/z.txt"), "a", "overwrite: the asked file took the place")
  eq(read(dir .. "other/z.txt"), "other z", "overwrite: not the one beside the other file")
  untouched("overwrite")

  -- a relative name counts from the folder of the asked file
  fresh()
  detour("File rename", { "new.txt" })
  eq(read(dir .. "asked/new.txt"), "a", "relative name: beside the asked file")
  untouched("relative name")

  -- the buffer has another name by now, or is gone
  for what, before in pairs({
    renamed = function()
      api.nvim_buf_set_name(a.buf, dir .. "asked/renamed.txt")
    end,
    wiped = function()
      api.nvim_buf_delete(a.buf, { force = true })
    end,
  }) do
    for sub in pairs(cases) do
      fresh()
      local seen = detour("File " .. sub, { dir .. "asked/new.txt" }, before)
      untouched(sub .. ", " .. what)
      eq(read(dir .. "asked/a.txt"), "a", sub .. ", " .. what .. ": a.txt")
      eq(read(dir .. "asked/new.txt"), nil, sub .. ", " .. what .. ": nothing written")
      ok(
        H.notified(seen, "nothing done (" .. dir .. "asked/new.txt)"),
        sub .. ", " .. what .. ": said"
      )
    end
  end

  -- cycling: the next file opens in the asked window
  fresh()
  detour(function()
    key("gz1")
  end, { "*.txt" })
  untouched("cycle")
  eq(name(api.nvim_win_get_buf(a.win)), "z.txt", "cycle: the asked window")
  eq(
    api.nvim_buf_get_name(api.nvim_win_get_buf(a.win)):find("other", 1, true),
    nil,
    "cycle: folder"
  )

  -- unsaved changes: the dialog is about the asked buffer
  fresh()
  api.nvim_buf_set_lines(a.buf, 0, -1, false, { "typed" })
  detour(function()
    key("gz1")
  end, { "*.txt" })
  eq(read(dir .. "asked/a.txt"), "typed", "cycle, unsaved: the asked buffer was saved")
  eq(name(api.nvim_win_get_buf(a.win)), "z.txt", "cycle, unsaved: the asked window")
  eq(api.nvim_win_get_buf(b.win), b.buf, "cycle, unsaved: the other window")

  fresh()
  local seen = detour(function()
    key("gz1")
  end, { "*.txt" }, function()
    api.nvim_win_close(a.win, true)
  end)
  untouched("cycle, window closed")
  ok(H.notified(seen, "no longer shows"), "cycle, window closed: said")

  -- bulk rename: the folder of the buffer the key was pressed in
  fresh()
  local ran
  local bulk = require("fileops.ops.bulk")
  local plan = bulk.plan
  bulk.plan = function(folder)
    ran = folder
    return {}
  end
  detour(function()
    key("gz2")
  end, { "x", "y" })
  bulk.plan = plan
  ok(tostring(ran):find("asked", 1, true) ~= nil, "bulk rename: " .. tostring(ran))

  api.nvim_set_current_win(home)
  vim.cmd("silent! only!")
end

return function(H)
  H.run_preserved(spec)
end
