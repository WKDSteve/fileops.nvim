-- Live check with the REAL which-key.nvim: the popup on `<leader>` lists `n` and `p` as two separate groups,
-- "fileops: next file" and "fileops: prev file", not one merged group (section 5 of
-- ALL/manual-test-checklists/fileops.md). which-key is no dependency of the suite: the sheet takes it from
-- $WHICH_KEY_NVIM_DIR, .deps, a sibling or what lazy.nvim installed, and is a reported skip without it.
-- No feature: it runs only where which-key is installed.
return {
  id = "fileops.whichkey-live",
  title = "fileops.nvim: which-key shows the next/prev groups apart (real which-key)",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_deps.lua")("which-key.nvim", { lazy = true }) ~= nil]],
      reason = "which-key.nvim is not installed here",
    },
  },
  judge = {
    "the which-key popup shows n and p as two groups, 'fileops: next file' and 'fileops: prev file'",
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      vim.opt.rtp:append(dofile(vim.env.FILEOPS_ROOT .. "/TESTS/sheets/_deps.lua")("which-key.nvim", { lazy = true }))
      vim.g.mapleader = " "
      require("fileops").setup({})
      require("which-key").setup({ delay = 0, notify = false })
      -- What lazy.nvim announces once it loaded which-key; lib.nvim hands the queued group labels over then.
      vim.api.nvim_exec_autocmds("User", { pattern = "LazyLoad", data = "which-key.nvim" })
      _G.sandbox()
      _G.put("a.lua", "a")
      _G.open("a.lua")
      -- No path of the sandbox on the screen: no status line, no ruler.
      vim.o.laststatus = 0
      vim.o.ruler = false
      -- which-key draws two floats (the items and the footer): the text of both.
      function _G.wk_text()
        local out = {}
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.bo[buf].filetype == "wk" then
            vim.list_extend(out, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
          end
        end
        return table.concat(out, " | ")
      end]],
      note = "which-key after fileops, as a lazy config loads it",
    },
    -- A <Space> sent over RPC reaches which-key's trigger but opens no popup in the child; its own show() is the
    -- same view, built from the same group registrations.
    {
      lua = [[vim.schedule(function() require("which-key").show({ keys = "<leader>" }) end)]],
      note = "the popup for <leader>",
    },
    {
      wait = [[_G.wk_text():find("file", 1, true) ~= nil]],
      timeout = 8000,
      note = "the popup lists the groups",
    },
    {
      expect = [[_G.wk_text():find("n ➜ .-%+fileops: next file") ~= nil]],
      note = "n: its own group",
    },
    {
      expect = [[_G.wk_text():find("p ➜ .-%+fileops: prev file") ~= nil]],
      note = "p: its own group",
    },
    {
      expect = [[select(2, _G.wk_text():gsub("fileops: ", "")) == 2]],
      note = "two labels, not one holding both",
    },
    { screen = "leader" },
    { input = "<Esc>" },
  },
}
