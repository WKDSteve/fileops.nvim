---@module 'fileops.util.rebuffer'
---What an open buffer needs when the file below it moves to another path:
---no second buffer in the way of the new name, and a `:w` that works there.
local M = {}

local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop
local win_name = require("fileops.util.win_name")

---@internal
---One spelling per file name: separators unified, the folder resolved (the
---file itself need not exist, and a link is not the file it points to). A
---`$NAME` in it is part of the name: expanded, the buffer of another file would
---count as the one in the way, and be closed.
---@param path string
---@return string
local function key(path)
  local abs = vim.fs.normalize(win_name.entry(fn.fnamemodify(path, ":p")), { expand_env = false })
  local dir, tail = abs:match("^(.*)/([^/]*)$")
  local real = dir and dir ~= "" and uv.fs_realpath(dir)
  local out = real and (vim.fs.normalize(real, { expand_env = false }) .. "/" .. tail) or abs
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

---`lib.nvim.fs.moved_buffers`, or nil and why not: a plugin manager can update this plugin and leave lib.nvim behind.
---Without it nothing is renamed, because a buffer that is missed writes the old file again.
---@return table|nil moved_buffers
---@return string|nil reason
function M.moved_buffers()
  local found, mod = pcall(require, "lib.nvim.fs.moved_buffers")
  if found then
    return mod, nil
  end
  local missing = tostring(mod):match("module '(lib%.nvim[%w_.]*)'")
  if not missing then
    error(mod, 0)
  end
  return nil,
    ("needs %s, which the installed lib.nvim does not have: update lib.nvim"):format(missing)
end

---@internal
---The bytes a `:write` of `bufnr` would produce, nil when that cannot be told
---without writing (another encoding than UTF-8, old Mac line ends).
---@param bufnr integer
---@return string|nil
local function bytes_of(bufnr)
  local bo = vim.bo[bufnr]
  local enc = bo.fileencoding
  if (enc ~= "" and enc ~= "utf-8") or vim.o.encoding ~= "utf-8" or bo.fileformat == "mac" then
    return nil
  end
  local eol = (bo.fileformat == "dos" and not bo.binary) and "\r\n" or "\n"
  local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    lines[i] = line:gsub("\n", "\0") -- how a buffer line holds a NUL byte
  end
  return ((bo.bomb and not bo.binary) and "\239\187\191" or "")
    .. table.concat(lines, eol)
    .. (bo.endofline and eol or "")
end

---@internal
---@param path string
---@return string|nil
local function read(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local data = fd:read("*a")
  fd:close()
  return data
end

---Make a plain `:w` work in a buffer that was just renamed along with its file.
---
---Neovim marks a renamed buffer as one that never read its file, and refuses
---the next `:w` with E13 ("File exists, add ! to override"). Only writing the
---buffer lifts that. So the buffer is written once, without autocommands, and
---only when that changes no byte: it has no unsaved changes and the file holds
---exactly its text. In every other case (changed on disk by someone else, not
---writable) nothing is written, and E13 says what it is there to say.
---@param bufnr integer
---@return boolean done
function M.settle(bufnr)
  if not api.nvim_buf_is_loaded(bufnr) then
    return false
  end
  local bo = vim.bo[bufnr]
  local path = api.nvim_buf_get_name(bufnr)
  if bo.modified or bo.readonly or bo.buftype ~= "" or fn.filewritable(path) ~= 1 then
    return false
  end
  local text = bytes_of(bufnr)
  if not text or read(path) ~= text then
    return false
  end
  local fixeol, backup, patchmode = bo.fixendofline, vim.o.backup, vim.o.patchmode
  -- no line end added, no `file~` left beside it
  bo.fixendofline, vim.o.backup, vim.o.patchmode = false, false, ""
  -- With `name~1.txt` the write must not rename the file to the backup: it would be deleted with it (Windows, see
  -- `util/win_name.lua`). Copied to the backup, it stays where it is.
  local copy = fn.has("win32") == 1 and fn.fnamemodify(path, ":t"):find("~%d") ~= nil
  local backupcopy = bo.backupcopy
  if copy then
    bo.backupcopy = "yes"
  end
  local ok = pcall(api.nvim_buf_call, bufnr, function()
    vim.cmd("silent noautocmd keepalt lockmarks write!")
  end)
  bo.fixendofline, vim.o.backup, vim.o.patchmode = fixeol, backup, patchmode
  if copy then
    bo.backupcopy = backupcopy
  end
  return ok
end

return M
