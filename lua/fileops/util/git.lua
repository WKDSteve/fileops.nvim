---@module 'fileops.util.git'
---Minimal git helpers for the `git_aware` feature. Argv-only (no shell), and
---every call runs with `cwd` set to the target file's own directory so it
---works regardless of Neovim's global cwd.
---
---`is_tracked` (GS-14) delegates to `lib.nvim.git.is_tracked` -- same argv
---(`ls-files --error-unmatch -- <name>`), `-C <dir>` in place of `cwd = dir`.
---`mv`/`rm` stay local: lib.nvim.git has no `git mv`/`git rm` wrapper, and
---with a single consumer, adding one is not (yet) shared infrastructure
---(`TOOL-PLACEMENT.md` Fall 4).
---
---`is_tracked` has an `_async` twin with the same argv/cwd contract, built on
---`vim.system`'s callback form instead of `:wait()`, for callers that must not
---block the UI thread (`ops/file.lua` delete, `features/on_hold.lua`).
---`mv`/`rm` have no async twin: no caller needs one.
---`is_tracked_async` stays its own vim.system call rather than
---lib.nvim.git.is_tracked wrapped in vim.schedule() (which would not actually
---be async) -- lib.nvim.git has no async is_tracked to delegate to.
local M = {}

local fn = vim.fn
local lib_git = require("lib.nvim.git")

---Whether `path` is tracked by git. `false` on any error (not a repo, git
---missing, etc.) — callers should treat "unknown" the same as "not tracked".
---@param path string  Absolute path.
---@param git_cmd? string  Defaults to "git".
---@return boolean tracked
function M.is_tracked(path, git_cmd)
  local dir = fn.fnamemodify(path, ":p:h")
  local name = fn.fnamemodify(path, ":t")
  return lib_git.is_tracked(name, { dir = dir }, git_cmd or "git")
end

---Why a finished git did not do its job, nil when it did. A process a signal
---ended (the OOM killer) is `code = 0, signal = N`, whatever it got done: then
---the disk decides, because the caller goes on with the file that is there.
---@param res vim.SystemCompleted
---@param what string  the git command, for the message
---@param old string  the path that must be gone afterwards
---@param new? string  the path that must exist afterwards
---@return string|nil
local function failure(res, what, old, new)
  if (res.signal or 0) ~= 0 then
    if not vim.uv.fs_lstat(old) and (not new or vim.uv.fs_lstat(new)) then
      return nil
    end
    return ("%s was ended by signal %d"):format(what, res.signal)
  end
  if res.code ~= 0 then
    return res.stderr ~= "" and res.stderr or (what .. " failed")
  end
  return nil
end

---Rename/move a tracked file via `git mv -f`.
---@param old string  Absolute source path.
---@param new string  Absolute destination path.
---@param git_cmd? string
---@return boolean ok
---@return string|nil err
function M.mv(old, new, git_cmd)
  git_cmd = git_cmd or "git"
  local dir = fn.fnamemodify(old, ":p:h")
  local ok, res = pcall(function()
    return vim.system({ git_cmd, "mv", "-f", "--", old, new }, { text = true, cwd = dir }):wait()
  end)
  if not ok then
    return false, tostring(res)
  end
  local err = failure(res, "git mv", old, new)
  return err == nil, err
end

---Delete a tracked file via `git rm -f` (removes from the index and the
---working tree in one step). The path is a path and no pattern: without
---`--literal-pathspecs`, deleting `note[12].md` also deleted `note1.md`.
---@param path string  Absolute path.
---@param git_cmd? string
---@return boolean ok
---@return string|nil err
function M.rm(path, git_cmd)
  git_cmd = git_cmd or "git"
  local dir = fn.fnamemodify(path, ":p:h")
  local ok, res = pcall(function()
    return vim
      .system({ git_cmd, "--literal-pathspecs", "rm", "-f", "--", path }, { text = true, cwd = dir })
      :wait()
  end)
  if not ok then
    return false, tostring(res)
  end
  local err = failure(res, "git rm", path)
  return err == nil, err
end

-- ─── Async variants ─────────────────────────────────────────────────────────
-- Same argv/cwd contract as the blocking `is_tracked` above, but built on
-- `vim.system`'s callback form instead of `:wait()`, so the caller never
-- blocks the UI thread on a slow filesystem (network shares, WSL interop) or
-- a large repo. `vim.system`'s callback runs off the main loop, so every `cb`
-- here is invoked via `vim.schedule` — required before touching any
-- `vim.api`/`vim.fn` call, and the only safe way for a caller to do the same.

---Async form of `M.is_tracked`.
---@param path string  Absolute path.
---@param cb fun(tracked: boolean)
---@param git_cmd? string  Defaults to "git".
---@return nil
function M.is_tracked_async(path, cb, git_cmd)
  git_cmd = git_cmd or "git"
  local dir = fn.fnamemodify(path, ":p:h")
  local name = fn.fnamemodify(path, ":t")
  local ok = pcall(function()
    vim.system(
      { git_cmd, "--literal-pathspecs", "ls-files", "--error-unmatch", "--", name },
      { text = true, cwd = dir },
      function(res)
        vim.schedule(function()
          cb(res.code == 0)
        end)
      end
    )
  end)
  if not ok then
    vim.schedule(function()
      cb(false)
    end)
  end
end

return M
