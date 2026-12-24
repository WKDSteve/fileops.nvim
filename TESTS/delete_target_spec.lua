-- TESTS/delete_target_spec.lua — bindings/delete_confirm.lua: the file that is deleted is the
-- one the delete was asked for, whatever buffer is current when the answers are in.

local function spec(H)
  local eq = H.eq
  local dir = H.tmpdir()
  H.write_file(dir .. "a.md", "a")
  H.write_file(dir .. "b.md", "b")

  -- the scan for linked assets answers later, as filetree.nvim's does
  local answer
  local restore = H.stub("filetree.refs", {
    outgoing_assets_mode = function()
      return "auto"
    end,
    outgoing_assets = function(_, _, cb)
      answer = cb
    end,
  })
  H.edit(dir .. "a.md")
  H.notifications(function()
    require("fileops.bindings.delete_confirm").run({ mode = "permanent" })
    H.edit(dir .. "b.md")
    answer({})
  end)
  restore()
  eq(vim.fn.filereadable(dir .. "b.md"), 1, "the file switched to meanwhile is still there")
  eq(vim.fn.filereadable(dir .. "a.md"), 0, "the file asked for is gone")
end

return function(H)
  H.run_preserved(spec)
end
