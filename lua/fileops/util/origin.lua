---@module 'fileops.util.origin'
---The file a prompt was opened for.
---
---A prompt stays open while another window is entered, and its answer then
---arrives with that other window current. Everything in `ops/` works on the
---current buffer, so the answer has to run where it was asked for. The focus
---stays where the user has gone to.

local api = vim.api

local M = {}

---@class FileOps.Origin
---@field win integer
---@field buf integer
---@field name string  Name of the buffer when the prompt was opened.

---@return FileOps.Origin
function M.here()
  local buf = api.nvim_get_current_buf()
  return { win = api.nvim_get_current_win(), buf = buf, name = api.nvim_buf_get_name(buf) }
end

---@internal
---Why `origin` is no longer what was asked about, nil when it still is.
---@param origin FileOps.Origin
---@return string|nil
local function changed(origin)
  if not api.nvim_buf_is_valid(origin.buf) or not api.nvim_buf_is_loaded(origin.buf) then
    return "the buffer this was asked for was closed"
  end
  if api.nvim_buf_get_name(origin.buf) ~= origin.name then
    return "the buffer this was asked for has another name now"
  end
  return nil
end

---Whether the window of `origin` is open and still shows its buffer.
---@param origin FileOps.Origin
---@return boolean
function M.shown(origin)
  return api.nvim_win_is_valid(origin.win) and api.nvim_win_get_buf(origin.win) == origin.buf
end

---Run `op` with the buffer of `origin` current: in its window, or without one
---when that was closed or shows something else (`op` is told by its argument).
---Nothing runs when the buffer is gone or has another name.
---@param origin FileOps.Origin
---@param answer string  What was typed, named in the message when nothing runs.
---@param op fun(shown: boolean): boolean, string|nil
---@return boolean ok
---@return string|nil msg
function M.call(origin, answer, op)
  local why_not = changed(origin)
  if why_not then
    return false, ("%s, nothing done (%s)"):format(why_not, answer)
  end
  local shown = M.shown(origin)
  if shown and api.nvim_get_current_win() == origin.win then
    return op(true)
  end
  local ok, msg
  local function run()
    ok, msg = op(shown)
  end
  if shown then
    api.nvim_win_call(origin.win, run)
  else
    api.nvim_buf_call(origin.buf, run)
  end
  return ok, msg
end

return M
