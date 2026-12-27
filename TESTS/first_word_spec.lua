-- TESTS/first_word_spec.lua — `:File bulk rename` with a blank typed without a backslash.
--
-- `:File bulk rename my file neu` used to rename by the pattern "my" with the replacement
-- "file": three words for two arguments. The command has to be refused (or the pattern
-- "my file" has to arrive whole). The bulk flow and the rename itself are doubles: nothing
-- on disk is touched.

---Surplus words are refused and nothing runs; a path with blanks arrives whole. Every
---file operation is a double.
---@param H table
---@param usrcmds_name string
local function surplus_and_paths(H, usrcmds_name)
  local eq = H.eq
  local calls = {}
  local function record(what)
    return function(first)
      calls[#calls + 1] = { what = what, first = type(first) == "string" and first or nil }
      return true
    end
  end

  local modules = {
    ["fileops.ops.file"] = { "rename", "move", "duplicate", "copy", "touch", "copy_path", "info" },
    ["fileops.ops.cycle"] = { "open_current", "open_next", "jump_edge" },
    ["fileops.bindings.delete_confirm"] = { "run" },
    ["fileops.features.save_prompt"] = { "save" },
  }
  local undo = {}
  for name, functions in pairs(modules) do
    local module = require(name)
    for _, fn in ipairs(functions) do
      local real = module[fn]
      module[fn] = record(fn)
      undo[#undo + 1] = function()
        module[fn] = real
      end
    end
  end
  -- A fresh registration, so the handlers bind to the doubles.
  local loaded_before = package.loaded[usrcmds_name]
  package.loaded[usrcmds_name] = nil

  local passed, err = pcall(function()
    require(usrcmds_name).register()

    local function run(line)
      calls = {}
      pcall(vim.cmd, line)
      return calls
    end

    eq(#run("File delete"), 1, "surplus: the control deletes once")
    for _, line in ipairs({
      "File delete other.txt",
      "File! delete other.txt",
      "File info other.txt",
      "File save as.txt",
      "File open split extra",
      "File path abs extra",
      "File next *.lua extra",
      "File prev stay *.lua extra",
    }) do
      eq(#run(line), 0, "surplus: nothing runs for " .. line)
    end

    for line, want in pairs({
      ["File rename my new.txt"] = { "rename", "my new.txt" },
      ["File move % my new.txt"] = { "move", "my new.txt" },
      ["File duplicate my\\ new.txt"] = { "duplicate", "my new.txt" },
      ["File copy % my new.txt"] = { "copy", "my new.txt" },
      ["File touch my new.txt"] = { "touch", "my new.txt" },
    }) do
      local got = run(line)
      eq(#got, 1, "path: runs once for " .. line)
      eq(got[1].what, want[1], "path: the operation for " .. line)
      eq(got[1].first, want[2], "path: the whole path for " .. line)
    end
  end)

  for _, restore in ipairs(undo) do
    restore()
  end
  package.loaded[usrcmds_name] = loaded_before
  if not passed then
    error(err, 0)
  end
end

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

    surplus_and_paths(H, "fileops.bindings.usrcmds")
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
