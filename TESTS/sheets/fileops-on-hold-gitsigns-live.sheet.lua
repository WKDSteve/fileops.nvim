-- Live check with the REAL gitsigns.nvim: `on_hold` (with `prefer_inline`, the default) rests on a changed line and
-- shows gitsigns' inline hunk preview instead of its own `previous: …` at the end of the line, and the view does not
-- jump. A throwaway git repository; git runs for real. gitsigns is no dependency of the suite: the sheet takes it
-- from $GITSIGNS_NVIM_DIR, .deps, a sibling or what lazy.nvim installed, and is a reported skip without it.
-- No feature: it runs only where gitsigns is installed.
local OWN =
  [[#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_create_namespace("fileops_on_hold_preview"), 0, -1, {})]]
local INLINE = [[(function()
  for name, ns in pairs(vim.api.nvim_get_namespaces()) do
    if name:find("gitsigns", 1, true) and name:find("inline", 1, true) then
      local list = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
      for _, m in ipairs(list) do
        if m[4].virt_lines then
          return m[4].virt_lines
        end
      end
    end
  end
  return nil
end)()]]
-- The committed text the preview shows, one entry per line. Where it stands depends on the gitsigns version: in the
-- virtual lines themselves (cut into chunks by the word diff), or in a float laid over them, the virtual lines then
-- holding only the line numbers. Of the float only the visible lines count: its buffer is the whole committed file.
local SHOWN = [[(function()
  local out = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local cfg = vim.api.nvim_win_get_config(win)
    if cfg.relative == "win" and cfg.win == vim.api.nvim_get_current_win() then
      local buf = vim.api.nvim_win_get_buf(win)
      local first = vim.fn.line("w0", win)
      vim.list_extend(out, vim.api.nvim_buf_get_lines(buf, first - 1, vim.fn.line("w$", win), false))
    end
  end
  if #out > 0 then
    return out
  end
  for _, chunks in ipairs(]] .. INLINE .. [[ or {}) do
    local text = ""
    for _, chunk in ipairs(chunks) do
      text = text .. chunk[1]
    end
    -- without the line number in front, where the version draws one
    out[#out + 1] = vim.trim((text:gsub("^%s*%d+%s+", "")))
  end
  return out
end)()]]

return {
  id = "fileops.on-hold-gitsigns-live",
  title = "fileops.nvim: on_hold shows gitsigns' inline hunk (real gitsigns)",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 24, cols = 80 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_deps.lua")("gitsigns.nvim", { lazy = true }) ~= nil]],
      reason = "gitsigns.nvim is not installed here",
    },
    { lua = [[vim.fn.executable("git") == 1]], reason = "git is not installed" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      vim.opt.rtp:append(dofile(vim.env.FILEOPS_ROOT .. "/TESTS/sheets/_deps.lua")("gitsigns.nvim", { lazy = true }))
      require("gitsigns").setup({ update_debounce = 50 })
      require("fileops").setup({ on_hold = { enable = true, delay = 0, throttle_ms = 0 } })
      _G.sandbox()
      local lines = {}
      for i = 1, 40 do
        lines[#lines + 1] = "line " .. i
      end
      _G.repo({ ["n.txt"] = table.concat(lines, string.char(10)) .. string.char(10) })]],
      note = "gitsigns and on_hold (prefer_inline by default); a committed file of 40 lines",
    },
    { keys = ":edit n.txt<CR>" },
    { wait = [[vim.b.gitsigns_status_dict ~= nil]], timeout = 10000, note = "gitsigns attached" },
    { keys = "20Gzt", note = "line 20 at the top of the window" },
    {
      lua = [[_G.top = vim.fn.winsaveview().topline]],
      note = "where the view stands",
    },
    { keys = "ccchanged twenty<Esc>", note = "change line 20, do not save" },
    {
      wait = [[#(require("gitsigns").get_hunks() or {}) == 1]],
      timeout = 10000,
      note = "gitsigns sees the hunk",
    },
    { keys = "jk", note = "move off and back: the cursor rests on the changed line" },
    {
      wait = INLINE .. " ~= nil",
      timeout = 10000,
      note = "gitsigns' inline preview appears",
    },
    {
      expect = "vim.deep_equal(" .. SHOWN .. [[, { "line 20" })]],
      note = "it shows the committed line, and only that one",
    },
    { expect = OWN .. " == 0", note = "no previous: … of fileops' own" },
    {
      expect = [[vim.fn.winsaveview().topline == _G.top]],
      note = "the view did not jump",
    },
    {
      expect = [[vim.api.nvim_get_current_line() == "changed twenty"]],
      note = "the buffer keeps its text",
    },
  },
}
