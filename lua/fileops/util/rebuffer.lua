---@module 'fileops.util.rebuffer'
---What an open buffer needs when the file below it moves to another path:
---no second buffer in the way of the new name, and a `:w` that works there.
local M = {}

local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop

---@internal
---One spelling per file name: separators unified, the folder resolved (the
---file itself need not exist, and a link is not the file it points to).
---@param path string
---@return string
local function key(path)
  local abs = vim.fs.normalize(fn.fnamemodify(path, ":p"))
  local dir, tail = abs:match("^(.*)/([^/]*)$")
  local real = dir and dir ~= "" and uv.fs_realpath(dir)
  local out = real and (vim.fs.normalize(real) .. "/" .. tail) or abs
  return fn.has("win32") == 1 and fn.tolower(out) or out
end

---The loaded buffers named `path`, without `except`.
---@param path string
---@param except? integer
---@return integer[]
function M.loaded_at(path, except)
  local want, out = key(path), {}
  for _, b in ipairs(api.nvim_list_bufs()) do
    local name = api.nvim_buf_get_name(b)
    if b ~= except and name ~= "" and api.nvim_buf_is_loaded(b) and key(name) == want then
      out[#out + 1] = b
    end
  end
  return out
end

return M
