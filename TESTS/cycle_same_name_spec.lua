-- TESTS/cycle_same_name_spec.lua — ops/cycle.lua: two names that differ only in case.

local function spec(H)
  local eq = H.eq
  local cycle = require("fileops.ops.cycle")
  local dir = H.tmpdir()
  H.write_file(dir .. "README", "1")
  if vim.uv.fs_stat(dir .. "readme") then
    print("n/a   cycle_same_name_spec.lua: this folder folds case")
    return
  end
  H.write_file(dir .. "readme", "2")
  H.write_file(dir .. "z.txt", "3")
  local opts = vim.tbl_extend(
    "force",
    vim.deepcopy(require("fileops.config.DEFAULTS").cycle),
    { open_target = "current" }
  )

  H.edit(dir .. "README")
  local seen = {}
  for _, way in ipairs({ "next", "next", "next", "prev", "prev", "prev" }) do
    cycle.navigate(dir, way, opts, 1)
    seen[#seen + 1] = vim.fn.expand("%:t")
  end
  eq(table.concat(seen, " "), "readme z.txt README z.txt readme README", "round and back")
end

return function(H)
  H.run_preserved(spec)
end
