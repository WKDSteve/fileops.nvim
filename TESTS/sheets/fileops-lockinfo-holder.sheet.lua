-- Live check: the REAL holder lookup of `:File lockinfo` right after a rename failed on a held file: it names the
-- process (section 8 of ALL/manual-test-checklists/fileops.md, binding `:File lockinfo`). The lookup compiles a
-- shim in a cold PowerShell, so its wait is long; `fileops-lock-retry` covers the retry with a stand-in lookup.
-- Windows only and no feature: on the hosted CI it is a reported skip on Linux and macOS.
return {
  id = "fileops.lockinfo-holder",
  title = "fileops.nvim: :File lockinfo names the real holder of a locked file (Windows)",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 24, cols = 80 } },
  requires = {
    { lua = [[vim.fn.has("win32") == 1]], reason = "the holder lookup exists on Windows only" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      require("fileops").setup({ retry = { attempts = 2 } })
      _G.sandbox()
      _G.put("held.txt", "x")
      _G.open("held.txt")
      -- 120 s: the cold lookup below may take most of a minute under load.
      _G.hold("held.txt", 120)]],
      note = "a process holds the open file exclusively",
    },
    { wait = "_G.held", timeout = 15000, note = "the holder has the file" },

    { keys = ":File rename away.txt<CR>" },
    {
      wait = [[_G.noted("another process is holding the file open")]],
      timeout = 15000,
      note = "the rename fails",
    },
    { expect = [[_G.exists("held.txt") and not _G.exists("away.txt")]], note = "nothing moved" },

    { keys = ":File lockinfo<CR>" },
    -- The report is printed to :messages too; with a holder it is longer than the command line.
    { prompt = "hit-enter", timeout = 90000, note = "the probe and the real lookup are back" },
    { input = "<CR>" },
    { expect = [[_G.noted("NOT renameable")]], note = "the probe sees the lock" },
    {
      expect = [[_G.noted(("pid %d  powershell"):format(_G.holder.pid))]],
      note = "the report names the holding process by pid and name",
    },

    { lua = [[_G.holder:kill(9)]], note = "our own holder, by its handle" },
    { wait = "_G.holder:is_closing()", timeout = 5000 },
  },
}
