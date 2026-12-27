-- TESTS/first_word_spec.lua — `:File bulk rename` with a blank typed without a backslash.
--
-- `:File bulk rename my file neu` used to rename by the pattern "my" with the replacement
-- "file": three words for two arguments. The command has to be refused (or the pattern
-- "my file" has to arrive whole). The bulk flow and the rename itself are doubles: nothing
-- on disk is touched.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local config = require("fileops.config")
  local usrcmds = require("fileops.bindings.usrcmds")
  local bulk_confirm = require("fileops.bindings.bulk_confirm")
  local bulk = require("fileops.ops.bulk")

  local calls = {}
  local real_run, real_execute, real_notify = bulk_confirm.run, bulk.execute, vim.notify
  bulk_confirm.run = function(pattern, replacement)
    calls[#calls + 1] = { pattern = pattern, replacement = replacement }
  end
  bulk.execute = function()
    error("first_word_spec: nothing may be renamed")
  end
  vim.notify = function() end

  ---Run an Ex line and return what reached the bulk rename flow.
  ---A refusal may raise, so the line is run protected.
  ---@param line string
  ---@return { pattern: string, replacement: string|nil }[] received
  ---@return boolean ran
  local function run(line)
    calls = {}
    local ran = pcall(vim.cmd, line)
    return calls, ran
  end

  local passed, err = pcall(function()
    config.setup({})
    usrcmds.register()

    -- Controls: the command reaches the flow with the words as typed.
    local got, ran = run("File bulk rename my neu")
    ok(ran, "first word: a one-word pattern runs")
    eq(#got, 1, "first word: a one-word pattern starts one rename")
    eq(got[1].pattern, "my", "first word: a one-word pattern arrives")
    eq(got[1].replacement, "neu", "first word: its replacement arrives")

    got, ran = run([[File bulk rename my\ file neu]])
    ok(ran, "first word: an escaped blank runs")
    eq(#got, 1, "first word: an escaped blank starts one rename")
    eq(got[1].pattern, "my file", "first word: an escaped blank arrives as one pattern")
    eq(got[1].replacement, "neu", "first word: the replacement after it arrives")

    -- The case: no backslash. Refused, or the whole pattern.
    got = run("File bulk rename my file neu")
    if got[1] ~= nil then
      eq(#got, 1, "first word: at most one rename starts")
      eq(got[1].pattern, "my file", "first word: never renames by the first word alone")
      eq(got[1].replacement, "neu", "first word: never takes the second word as replacement")
    end
  end)

  bulk_confirm.run, bulk.execute, vim.notify = real_run, real_execute, real_notify
  config.setup({})
  if not passed then
    error(err, 0)
  end
end

return function(H)
  H.run_preserved(spec)
end
