-- TESTS/start_argv_spec.lua — the git that fileops starts itself comes from `lib.nvim.cross.executable.argv`: it runs
-- in the folder of the file, and Windows would take a git.exe lying there before the installed one.

local function spec(H)
  local eq = H.eq
  local dir = H.tmpdir()
  local real, system, started = require("lib.nvim.cross.executable"), vim.system, {}
  local restores = {
    H.stub(
      "lib.nvim.cross.executable",
      setmetatable({
        argv = function(argv)
          local out = vim.list_extend({}, argv)
          out[1] = "resolved/" .. argv[1]
          return out
        end,
      }, { __index = real })
    ),
    H.stub("gitsigns", {}),
    H.stub("gitsuite.features.blame", nil),
  }
  package.preload["gitsuite.features.blame"] = function()
    error("not installed")
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, _, on_exit)
    local sub = argv[2] == "--literal-pathspecs" and argv[3] or argv[2]
    started[#started + 1] = argv[1] .. " " .. sub
    local res = {
      code = 0,
      signal = 0,
      stdout = sub == "show" and "one\ntwo\n"
        or sub == "blame" and ("a"):rep(40) .. " 2 2 1\n"
        or "true\n",
      stderr = "",
    }
    if on_exit then
      -- as from libuv: a fast context, where vim.fn is not to be had
      local timer = assert(vim.uv.new_timer())
      timer:start(0, 0, function()
        timer:close()
        on_exit(res)
      end)
    end
    return {
      wait = function()
        return res
      end,
    }
  end

  local called, err = pcall(function()
    local git = require("fileops.util.git")
    git.mv(dir .. "a.txt", dir .. "b.txt")
    git.rm(dir .. "a.txt")
    require("fileops.features.on_hold").setup({
      enable = true,
      modes = "n",
      delay = 0,
      throttle_ms = 0,
      only_tracked = false,
    })
    H.write_file(dir .. "c.txt", "one\ntwo\n")
    H.edit(dir .. "c.txt")
    vim.api.nvim_exec_autocmds("CursorHold", { buffer = vim.api.nvim_get_current_buf() })
    vim.wait(2000, function()
      return #started >= 5
    end, 5)
  end)
  vim.system = system
  package.preload["gitsuite.features.blame"] = nil
  for _, restore in ipairs(restores) do
    restore()
  end
  for _, group in ipairs({ "preview", "cleanup", "modeclear" }) do
    pcall(vim.api.nvim_del_augroup_by_name, "fileops_on_hold_" .. group)
  end
  if not called then
    error(err, 0)
  end
  eq(
    table.concat(started, ", "),
    "resolved/git mv, resolved/git rm, resolved/git rev-parse, resolved/git blame, resolved/git show",
    "every git of fileops is the resolved one"
  )
end

return function(H)
  H.run_preserved(spec)
end
