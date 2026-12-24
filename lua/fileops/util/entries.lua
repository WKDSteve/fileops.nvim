---@module 'fileops.util.entries'
---The entries of a folder, read under exactly the name it was handed.
---
---`vim.fs.dir` runs its argument through `vim.fs.normalize`, which replaces
---`$NAME` by the environment variable: for a folder really called `$NAME` it
---lists another one, and the caller joins those names onto the first.

local uv = vim.uv or vim.loop

---Iterate the entries of `dir` (not recursive). A missing or unreadable
---folder yields nothing, as with `vim.fs.dir`.
---@param dir string
---@return fun(): string|nil, string|nil  Name and type ("file", "directory", "link", ...).
return function(dir)
  local fs = uv.fs_scandir(dir)
  return function()
    if fs then
      return uv.fs_scandir_next(fs)
    end
  end
end
