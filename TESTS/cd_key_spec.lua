-- TESTS/cd_key_spec.lua — the `cd` keymap behaves like `:File cd`: it honours
-- `cd.scope` and `cd.refresh_explorers`.

local function spec(H)
  local eq = H.eq
  local fn = vim.fn
  local keymaps = require("fileops.bindings.keymaps")
  local config = require("fileops.config")

  local roots = 0
  local restore_tree = H.stub("nvim-tree", {})
  local restore_api = H.stub("nvim-tree.api", {
    tree = {
      change_root = function()
        roots = roots + 1
      end,
      reload = function() end,
    },
  })

  local start = fn.getcwd()
  local dir = H.tmpdir()
  H.write_file(dir .. "a.lua", "-- a")

  ---@param opts table
  ---@return integer local_dir  `haslocaldir()` after the key: 1 = window, 2 = tab, 0 = global
  local function press(opts)
    vim.cmd("cd " .. fn.fnameescape(start))
    H.edit(dir .. "a.lua")
    local action
    for _, e in ipairs(keymaps.setup(config.setup(opts))) do
      if e.name == "cd" then
        action = e
      end
    end
    action.rhs()
    eq(
      vim.fs.normalize(fn.getcwd()),
      vim.fs.normalize(fn.fnamemodify(dir, ":p:h")),
      "the key changes to the file's directory"
    )
    local kind = fn.haslocaldir()
    if kind == 0 and fn.haslocaldir(-1, 0) == 1 then
      kind = 2
    end
    return kind
  end

  eq(press({}), 1, "default cd.scope is this window")
  eq(roots, 1, "…and open explorers follow by default")
  eq(press({ cd = { scope = "tab", refresh_explorers = false } }), 2, "cd.scope = tab")
  eq(roots, 1, "cd.refresh_explorers = false leaves the explorer alone")
  eq(press({ cd = { scope = "global" } }), 0, "cd.scope = global")
  eq(roots, 2, "refresh is back with the default")

  restore_api()
  restore_tree()
  vim.cmd("cd " .. fn.fnameescape(start))
  config.setup({})
end

return function(H)
  H.run_preserved(spec)
end
