-- Live check: a conflict from a REAL `git merge` in a throwaway repository, opened with the real gitsuite.nvim on
-- the runtimepath: gitsuite marks both sides, and a picture of the screen goes to the inbox for the one judgement a
-- sheet cannot make, whether the colours of the sides read well (section 10 of
-- ALL/manual-test-checklists/fileops.md). `fileops-gitsuite` checks the marks of a written conflict and the events.
-- No feature: the picture needs node and playwright-core, and the sheet is a skip where they are missing.
return {
  id = "fileops.conflict-merge",
  title = "fileops.nvim: a real merge conflict through gitsuite.nvim, for a look at the colours",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 16, cols = 70 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_deps.lua")("gitsuite.nvim") ~= nil]],
      reason = "gitsuite.nvim is neither in $GITSUITE_NVIM_DIR, .deps/ nor beside this repo",
    },
    { lua = [[vim.fn.executable("git") == 1]], reason = "git is not installed" },
  },
  judge = {
    "the two sides of the conflict (ours, theirs) and the markers are told apart at a glance and read well",
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      vim.opt.rtp:append(dofile(vim.fn.getcwd() .. "/TESTS/sheets/_deps.lua")("gitsuite.nvim"))
      require("fileops").setup({})
      _G.sandbox()
      local nl = string.char(10)
      _G.repo({ ["m.txt"] = table.concat({ "one", "two", "three", "" }, nl) })
      _G.git("checkout", "-q", "-b", "other")
      _G.put("m.txt", table.concat({ "one", "two from other", "three", "" }, nl))
      _G.git("commit", "-q", "-am", "other")
      _G.git("checkout", "-q", "-")
      _G.put("m.txt", table.concat({ "one", "two from main", "three", "" }, nl))
      _G.git("commit", "-q", "-am", "main")
      _G.merge = vim.system({ "git", "merge", "other" }, { cwd = _G.root, text = true }):wait()
      vim.o.laststatus = 0
      vim.o.ruler = false
      _G.conflict_ns = vim.api.nvim_create_namespace("gitsuite_conflict")]],
      note = "two branches change the same line; git merge stops with a conflict",
    },
    { expect = [[_G.merge.code ~= 0]], note = "the merge failed" },
    {
      expect = [[_G.get("m.txt"):find("<<<<<<<", 1, true) ~= nil]],
      note = "git wrote the markers",
    },

    { keys = ":edit m.txt<CR>" },
    {
      wait = [[#vim.api.nvim_buf_get_extmarks(0, _G.conflict_ns, 0, -1, {}) > 0]],
      timeout = 5000,
      note = "gitsuite marks the conflict",
    },
    { expect = [[#vim.fn.getmatches() == 0]], note = "not fileops' fallback" },
    { screen = "merge" },
    { shot = "merge" },
  },
}
