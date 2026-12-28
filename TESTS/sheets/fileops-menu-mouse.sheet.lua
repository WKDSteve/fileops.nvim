-- Live check: a REAL right click (`nvim_input_mouse`, through Neovim's input queue and ui.nvim's own `<RightMouse>`
-- binding) on a buffer with a file opens the menu at the pointer, and a left click on "File" opens fileops' fly-out
-- (section 11 of ALL/manual-test-checklists/fileops.md). `fileops-menu` checks the rows of the fly-out one by one.
return {
  id = "fileops.menu-mouse",
  feature = "fileops.menu",
  title = "fileops.nvim: a real right click opens the File fly-out at the pointer",
  task = "fileops.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 40, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      vim.o.mouse = "a"
      vim.o.laststatus = 0
      vim.o.ruler = false
      -- Neovim 0.13 draws border and title of a float over the background of the float, before it was the one of the
      -- editor. Here they say which one, so one snapshot holds for all versions.
      -- (The menu takes both from `Function`.)
      local frame = vim.api.nvim_get_hl(0, { name = "Function", link = false })
      frame.bg = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false }).bg
      vim.api.nvim_set_hl(0, "Function", frame)
      require("fileops").setup({})
      require("ui.menu").setup({})
      _G.sandbox()
      local lines = {}
      for i = 1, 20 do
        lines[#lines + 1] = ("line %d of a file"):format(i)
      end
      _G.put("d/a.txt", table.concat(lines, string.char(10)))
      _G.open("d/a.txt")
      -- The menu: the float that is not the editor window, its screen place and its lines.
      function _G.menu()
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(w).relative ~= "" then
            local pos = vim.api.nvim_win_get_position(w)
            return {
              win = w,
              row = pos[1],
              col = pos[2],
              lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false),
            }
          end
        end
      end
      function _G.menu_has(text)
        local m = _G.menu()
        return m ~= nil and table.concat(m.lines, string.char(10)):find(text, 1, true) ~= nil
      end
      -- Screen cell (0-based) of the first word `text` in the menu.
      function _G.menu_cell(text)
        local m = _G.menu()
        local border = vim.api.nvim_win_get_config(m.win).border and 1 or 0
        for i, line in ipairs(m.lines) do
          local at = line:find("%f[%w]" .. text .. "%f[^%w]")
          if at then
            return m.row + border + i - 1, m.col + border + vim.fn.strdisplaywidth(line:sub(1, at - 1))
          end
        end
      end]],
      note = "ui.nvim's menu bound to <RightMouse>, the mouse on, a file open",
    },
    {
      lua = [[vim.api.nvim_input_mouse("right", "press", "", 0, 8, 20)
      vim.api.nvim_input_mouse("right", "release", "", 0, 8, 20)]],
      note = "a right click on row 9, column 21 of the file",
    },
    { wait = [[_G.menu() ~= nil]], timeout = 5000, note = "a menu opens" },
    {
      expect = [[math.abs(_G.menu().row - 8) <= 2 and math.abs(_G.menu().col - 20) <= 2]],
      note = "at the pointer",
    },
    { expect = [[_G.menu_has("File")]], note = "with the File entry" },
    {
      lua = [[local r, c = _G.menu_cell("File")
      vim.api.nvim_input_mouse("left", "press", "", 0, r, c)
      vim.api.nvim_input_mouse("left", "release", "", 0, r, c)]],
      note = "a left click on File",
    },
    {
      wait = [[_G.menu_has("Rename file") and _G.menu_has("Next file in directory")]],
      timeout = 5000,
      note = "the fly-out of fileops",
    },
    { steady = 300 },
    { screen = "flyout" },
    { input = "<Esc>" },
  },
}
