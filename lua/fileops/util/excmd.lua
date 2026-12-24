---@module 'fileops.util.excmd'
---Run a file-taking Ex command on the path it was handed, and no other.
---
---`vim.cmd("edit " .. fn.fnameescape(p))` does not do that. Neovim expands the
---argument of an Ex command marked `XFILE` a second time, as a wildcard, and
---`fnameescape` cannot prevent it:
---
---  * On Windows `[`, `{` and `!` are legal filename characters, so a backslash
---    in front of one would be part of the name rather than an escape.
---    `fnameescape` therefore leaves them unescaped on purpose, and
---    `:edit C:\dir\note[1].txt` opens `C:\dir\note1.txt` instead -- a
---    different file, silently, whenever that one happens to exist.
---  * `~` is never escaped on any platform, and Neovim treats a `~` *anywhere*
---    in the argument as a wildcard, not only a leading one. On Windows that is
---    the everyday case rather than an exotic one: a user name longer than
---    eight characters gets an 8.3 alias, so paths come back spelled
---    `C:\Users\RUNNER~1\...` and every one of them is re-globbed.
---
---`nvim_cmd` with `magic.file = false` skips that expansion entirely, which is
---the only spelling that is correct for every legal path. `magic.bar = false`
---goes with it: a `|` in a filename must not start a second command either.
---
---This is for paths the plugin has already resolved. Expanding what the *user*
---typed is `resolve_path`'s job in `ops/file.lua`, and it deliberately expands
---`~` and `$VAR` without globbing.
local M = {}

---Execute `{cmd} {path}`, using `path` verbatim.
---@param cmd string  Ex command name, e.g. "edit", "saveas".
---@param path string  Path argument, passed through unexpanded.
---@param opts? { bang?: boolean }
function M.with_path(cmd, path, opts)
  vim.cmd({
    cmd = cmd,
    args = { path },
    bang = (opts and opts.bang) or false,
    magic = { file = false, bar = false },
  })
end

---@type string  Carries a folder to `:cd`; only set while that runs.
local CD_VAR = "FILEOPS_NVIM_CD_DIR"

---@internal
---@param dir string
---@return string
local function real(dir)
  return (vim.uv or vim.loop).fs_realpath(dir) or dir
end

---Change into exactly `dir`: `cmd` is "cd", "tcd" or "lcd". Raises when that
---is not where it ended up.
---
---These commands expand `$NAME` themselves, whatever `magic.file` says and
---whatever the escaping: in a folder really called `$NAME` they went to the one
---the variable spells. They do it once, though, and leave the result alone. So
---such a folder is handed over as the value of a variable of our own, which
---exists for that one command. (`uv.chdir` and then `:lcd .` is no way out: the
---other windows would lose their directory.)
---@param cmd "cd"|"tcd"|"lcd"
---@param dir string  Absolute path of an existing folder.
function M.cd(cmd, dir)
  local literal = dir:find("$", 1, true) ~= nil
  if literal then
    vim.env[CD_VAR] = dir
  end
  local ok, err = pcall(M.with_path, cmd, literal and ("$" .. CD_VAR) or dir)
  if literal then
    vim.env[CD_VAR] = nil
  end
  if not ok then
    error(err, 0)
  end
  local now = vim.fn.getcwd()
  if real(now) ~= real(dir) then
    error(("the directory is now %s, not %s"):format(now, dir), 0)
  end
end

return M
