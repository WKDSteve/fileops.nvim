-- Live check: `:File delete` with the default `delete.mode = "trash"` against the REAL Windows recycle bin (the hand
-- line of fileops.delete, "the file really lands in the OS trash"; task fileops.nvim/manual-checklist-run). A
-- throwaway file in the sheet's own temp folder goes through lib.nvim's trash (PowerShell and the .NET recycle call, no
-- stand-in); it is gone from the disk, and the bin holds it: lib.nvim's `restore_blocking` reads the bin through
-- Shell.Application (`NameSpace(10)`), finds the entry by its original folder and name, and moves it back, so the bin
-- is left as it was. The first PowerShell start is slow: the steps wait up to 30 s. Windows only (elsewhere a skip).
-- It uses the real recycle bin of whoever runs it, so it runs only when asked for: set `FILEOPS_REAL_TRASH=1`.
return {
  id = "fileops.trash-real",
  title = "fileops.nvim: :File delete puts the file into the real recycle bin, and it can be taken out again",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 24, cols = 80 } },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 1]],
      reason = "the real recycle bin is checked on Windows only",
    },
    {
      lua = [[vim.env.FILEOPS_REAL_TRASH == "1"]],
      reason = "uses the real recycle bin: set FILEOPS_REAL_TRASH=1 to run it",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      package.loaded["lib.nvim.fs.trash"] = nil
      require("fileops").setup({})
      _G.sandbox()
      _G.put("other.txt", "o")
      _G.put("gone.txt", "real trash")
      _G.gone_path = _G.root .. "/gone.txt"]],
      note = "the real lib.nvim trash; two files in a temp folder",
    },
    { keys = ":edit other.txt<CR>" },
    { keys = ":edit gone.txt<CR>" },
    { keys = ":File delete<CR>", note = "a clean buffer: no question" },
    {
      wait = [[_G.noted("trashed gone.txt")]],
      timeout = 30000,
      note = "the result message, once the real program is through",
    },
    { expect = [[vim.uv.fs_stat(_G.gone_path) == nil]], note = "the file is gone from its folder" },
    { expect = [[_G.here() == "other.txt"]], note = "the window went to the other file" },
    {
      lua = [[_G.restored, _G.restore_err = require("lib.nvim.fs.trash").restore_blocking(_G.gone_path)]],
      timeout = 30000,
      note = "taken out of the bin again (found there by folder and name): proof that it was in it",
    },
    { expect = [[_G.restored == true]], note = "the bin held it" },
    { expect = [[_G.get("gone.txt") == "real trash"]], note = "with its content" },
  },
}
