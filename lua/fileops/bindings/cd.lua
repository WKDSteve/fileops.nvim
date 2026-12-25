---@module 'fileops.bindings.cd'
---`:File cd` and the `cd` keymap: one place that reads `cd.scope` and
---`cd.refresh_explorers`, so the key cannot drift from the command.

local file = require("fileops.ops.file")
local config = require("fileops.config")

local M = {}

---@type table<string, "lcd"|"tcd"|"cd">
local SCOPE_MAP = {
  ["window"] = "lcd",
  ["tab"] = "tcd",
  ["global"] = "cd",
}

---@param word? string  Scope word ("window"|"tab"|"global"); unknown or nil means `cd.scope`.
---@return boolean ok
---@return string|nil msg
function M.run(word)
  local cfg = config.get()
  local arg = word and SCOPE_MAP[word:lower()]
  local scope = arg or (cfg.cd and SCOPE_MAP[cfg.cd.scope]) or "lcd"
  local refresh = not (cfg.cd and cfg.cd.refresh_explorers == false)
  return file.cd_here({ scope = scope, refresh = refresh })
end

return M
