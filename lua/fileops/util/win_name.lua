---@module 'fileops.util.win_name'
---What Windows makes of a file name. Elsewhere every name is taken as it is.
---
---One entry of a folder answers to several names there: `notes.txt.` and `notes.txt ` are `notes.txt`, and
---`LONGFI~1.TXT` is the short name (8.3) of `LongFileName.txt`. Compared as text they are other files, so a buffer
---with unsaved changes was missed and its file replaced. And a buffer that has the short name loses the file at the
---next `:w`: Neovim renames the file to its backup first, the backup takes the short name over (NTFS), the text is
---written into it, and then the backup is deleted.
local M = {}

local fn = vim.fn
local uv = vim.uv or vim.loop

---`name` without the dots and blanks at its end, which Windows drops.
---@param name string  A bare name, no path.
---@return string
function M.trim(name)
  if fn.has("win32") ~= 1 then
    return name
  end
  local trimmed = name:gsub("[. ]+$", "")
  return trimmed ~= "" and trimmed or name
end

---The path under which the folder lists what `path` names: no dots or blanks at the end, the long name for a short
---one. The folder part and upper and lower case stay as they are.
---@param path string
---@return string
function M.entry(path)
  -- `\\?\` hands a name to the file system as it is
  if fn.has("win32") ~= 1 or path:find("^[\\/][\\/][?][\\/]") then
    return path
  end
  local dir, tail = path:match("^(.*[\\/])([^\\/]+)$")
  if not dir then
    return path
  end
  local name = M.trim(tail)
  if name:find("~%d") then
    local st = uv.fs_lstat(dir .. name)
    -- not for a link: what it leads to has another name
    local real = st and st.type == "file" and uv.fs_realpath(dir .. name)
    local long = real and real:match("[^\\/]+$")
    if long and fn.tolower(long) ~= fn.tolower(name) and uv.fs_lstat(dir .. long) then
      name = long
    end
  end
  return dir .. name
end

---Why `path` cannot name a file, nil when it can. NTFS reads `a:b` as a stream of the file `a`: a text saved there is
---in no file that a folder shows. `NUL` is a device.
---@param path string
---@return string|nil
function M.refusal(path)
  if fn.has("win32") ~= 1 then
    return nil
  end
  local tail = path:match("[^\\/]*$")
  local st = not tail:find('[%c<>:"|?*]') and uv.fs_stat(path)
  if st == false or (st and st.type == "char") then
    return "not a file name on Windows: " .. tail
  end
  return nil
end

return M
