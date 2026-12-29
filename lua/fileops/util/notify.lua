---@module 'fileops.util.notify'
---The notifier of this plugin: lib.nvim's, with the prefix "[fileops] ", and what the bindings say with it.

---@class Fileops.Notify : Lib.Notify.Notifier
local M = require("lib.nvim.notify").create("[fileops]")

---How long something may run in the background before it is worth a message (ms).
M.SLOW_MS = 2000

---Say `msg` when something still runs after `SLOW_MS`.
---@param msg string
---@return fun() done  To be called once it does not run any more, or something else is shown.
function M.when_slow(msg)
  local timer = vim.defer_fn(function()
    M.info(msg)
  end, M.SLOW_MS)
  return function()
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    timer = nil
  end
end

---Relay a low-level op's `ok, msg` result. Low-level modules (ops.file,
---ops.cycle, …) never call notify themselves; they return `ok, msg` and
---leave the decision of whether/how to surface it to the caller. This is
---the one place that makes that decision, so it stays consistent across
---every binding (usercmds, keymaps, the public Lua API).
---@param ok boolean
---@param msg string|nil
---@return boolean ok  passthrough, so callers can chain
function M.report(ok, msg)
  if msg then
    if ok then
      M.info(msg)
    else
      M.error(msg)
    end
  end
  return ok
end

return M
