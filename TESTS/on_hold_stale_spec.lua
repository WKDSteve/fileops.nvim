-- TESTS/on_hold_stale_spec.lua — features/on_hold.lua: no preview stays where the cursor is not.
-- The git calls are answered by hand, so nothing here depends on their speed.

local function spec(H)
  local eq = H.eq
  local api = vim.api
  local dir = H.tmpdir()
  local ns = api.nvim_create_namespace("fileops_on_hold_preview")
  local restores = {
    H.stub("gitsigns", {}),
    H.stub("gitsuite.features.blame", {
      for_location = function(_, _, _, cb)
        cb({ sha = "0123456789" })
      end,
    }),
  }
  local real_system = vim.system
  local waiting = {}
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, _, on_exit)
    waiting[#waiting + 1] = function()
      on_exit({
        code = 0,
        signal = 0,
        stdout = argv[2] == "show" and "one\ntwo\n" or "",
        stderr = "",
      })
    end
    return {}
  end
  local function answer_all()
    for _ = 1, 6 do
      local now = waiting
      waiting = {}
      for _, f in ipairs(now) do
        f()
      end
      vim.wait(10, function()
        return false
      end)
    end
  end
  local function marks(buf)
    return #api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
  end
  local function fire(event)
    api.nvim_exec_autocmds(event, { buffer = api.nvim_get_current_buf() })
  end

  local called, err = pcall(function()
    require("fileops.features.on_hold").setup({
      enable = true,
      modes = "n",
      delay = 0,
      throttle_ms = 0,
      only_tracked = false,
    })
    H.write_file(dir .. "a.txt", "one\ntwo\n")
    H.write_file(dir .. "b.txt", "one\ntwo\n")
    local a = H.edit(dir .. "a.txt")

    fire("CursorHold")
    answer_all()
    eq(marks(a), 1, "the cursor rests: a preview")
    fire("CursorMoved")
    eq(marks(a), 0, "... gone with the next move")

    api.nvim_win_set_cursor(0, { 1, 0 })
    fire("CursorHold")
    api.nvim_win_set_cursor(0, { 2, 0 })
    fire("CursorMoved")
    answer_all()
    eq(marks(a), 0, "an answer for a line that was left shows nothing")

    fire("CursorHold")
    answer_all()
    vim.cmd("split")
    local b = H.edit(dir .. "b.txt")
    fire("CursorHold")
    answer_all()
    eq(marks(b), 1, "a preview in the other window")
    eq(marks(a), 0, "... takes the one in the window that was left with it")
  end)
  vim.system = real_system
  for _, restore in ipairs(restores) do
    restore()
  end
  for _, group in ipairs({ "preview", "cleanup", "modeclear" }) do
    pcall(api.nvim_del_augroup_by_name, "fileops_on_hold_" .. group)
  end
  if not called then
    error(err, 0)
  end
end

return function(H)
  H.run_preserved(spec)
end
