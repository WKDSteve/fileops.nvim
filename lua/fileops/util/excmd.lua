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

---@internal
---@param dir string
---@return string
local function real(dir)
  return (vim.uv or vim.loop).fs_realpath(dir) or dir
end

---Change into exactly `dir`: `cmd` is "cd", "tcd" or "lcd". Raises when that
---is not where it ended up.
---
---These commands expand `$NAME` themselves, after `magic.file` and whatever the
---escaping (`\\$` is looked up with its backslash): in a folder really called
---`$NAME` they went to the one the variable spells. So while the command runs,
---each variable named in `dir` stands for its own name. `DirChanged` handlers
---see it that way, too: Neovim expands once more after `DirChangedPre`, so
---there is no earlier moment to put the value back. Going there with
---`uv.chdir` and then `:lcd .` is no way out either: the other windows would
---lose their directory.
---@param cmd "cd"|"tcd"|"lcd"
---@param dir string  Absolute path of an existing folder.
function M.cd(cmd, dir)
  local saved = {} ---@type table<string, { ref: string, value: string|nil }>
  for _, pattern in ipairs({ "(%$([%w_]+))", "(%${([%w_]+)})" }) do
    for ref, name in dir:gmatch(pattern) do
      if not saved[name] then
        saved[name] = { ref = ref, value = (vim.uv or vim.loop).os_getenv(name) }
        vim.env[name] = ref
      end
    end
  end
  local ok, err = pcall(M.with_path, cmd, dir)
  for name, was in pairs(saved) do
    -- unless a DirChanged handler (direnv and the like) gave it a new one
    if vim.env[name] == was.ref then
      vim.env[name] = was.value
    end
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
