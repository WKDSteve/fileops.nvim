---@module 'fileops.ops.file'
---File create / rename / duplicate / delete operations.
---All ops validate API handles and use libuv for I/O (no shell injection).
---
---Every public function returns `ok, msg`: `msg` is a human-readable string
---to relay regardless of outcome (success or failure), and the caller (the
---UI/binding layer) decides whether/how to notify it. This module never
---calls notify itself, so it can be reused from contexts that want silence
---or a different presentation.
local M = {}

local fsops = require("lib.nvim.cross.fs.mutate")
local expand_path = require("lib.nvim.cross.fs.expand_path")
local excmd = require("fileops.util.excmd")
local git = require("fileops.util.git")
local rebuffer = require("fileops.util.rebuffer")
local win_name = require("fileops.util.win_name")
local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop

-- ─── Internal helpers ─────────────────────────────────────────────────────────

---@internal
---Return current buffer number, validated.
---@return integer|nil
local function cur_buf()
  local b = api.nvim_get_current_buf()
  return (b and api.nvim_buf_is_valid(b)) and b or nil
end

---@internal
---Return the file path associated with `bufnr`, or nil.
---@param bufnr integer
---@return string|nil
local function buf_path(bufnr)
  if not api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local p = api.nvim_buf_get_name(bufnr)
  return (type(p) == "string" and p ~= "") and p or nil
end

---@internal
---Whether `p` already denotes an absolute location (POSIX root, Windows
---drive letter or UNC share). `~` is not checked here — `expand_path` has
---already turned it into an absolute path by the time this is called.
---@param p string
---@return boolean
local function is_absolute(p)
  return p:match("^/") ~= nil or p:match("^\\") ~= nil or p:match("^%a:[\\/]") ~= nil
end

---@internal
---Expand a typed name that goes into a folder already known: `$VAR` in it, but
---no leading `~` or `$ROOT`, which only mean something at the start of a path.
---@param name string
---@return string
local function expand_name(name)
  return (expand_path("./" .. name):sub(3))
end

---@internal
---Split `raw` when it starts, letter for letter, with the folder of the current
---file or the cwd. That is what completion offers and the "Save as (path)"
---prompt is filled with: the folder is a real one, and a `$NAME` in it is no
---variable. Only what follows it was typed. The deeper of two matches counts.
---@param raw string
---@return string|nil folder  With its trailing separator.
---@return string|nil rest
local function in_known_folder(raw)
  local file_dir = fn.fnamemodify(api.nvim_buf_get_name(0), ":p:h")
  local len = 0
  for _, dir in ipairs({ file_dir, uv.fs_realpath(file_dir) or file_dir, fn.getcwd() }) do
    if #dir > len and raw:sub(1, #dir) == dir and raw:sub(#dir + 1, #dir + 1):match("[/\\]") then
      len = #dir
    end
  end
  if len == 0 then
    return nil, nil
  end
  return raw:sub(1, len + 1), raw:sub(len + 2)
end

---@internal
---Split a `raw` that starts at a known folder, at the root of a file system or
---at `~` behind the last part of it that exists, letter for letter: that much is
---a real path (completion offers those), and a `$NAME` in it is part of a name.
---@param raw string
---@return string|nil real
---@return string|nil rest
local function split_existing(raw)
  local windows = fn.has("win32") == 1
  local seps = windows and "/\\" or "/"
  if raw:match("^~[" .. seps .. "]") then
    raw = expand_path("~") .. raw:sub(2)
  end
  local real, rest = in_known_folder(raw)
  if not real then
    real, rest = raw:match(windows and "^(%a:[/\\]+)(.*)$" or "^(/+)(.*)$")
  end
  while rest and rest ~= "" do
    local name, sep, tail = rest:match(("^([^%s]*)([%s]*)(.*)$"):format(seps, seps))
    if not uv.fs_lstat(real .. name) then
      break
    end
    real, rest = real .. name .. sep, tail
  end
  return real, rest
end

---@internal
---On Windows, the separator Neovim itself writes into a buffer name: `\`,
---unless 'shellslash' tells it otherwise.
---@param abs string
---@return string
local function unify(abs)
  if fn.has("win32") == 1 then
    return (abs:gsub("[\\/]", vim.o.shellslash and "/" or "\\"))
  end
  return abs
end

---@internal
---Expand and validate a user-supplied path.
---
---`base` anchors *relative* input. Ops that act on the current buffer's file
---pass that file's directory, so `:File rename NEW.md` means "same folder,
---new name" — which is both what the command reads like and what the
---bufdir-relative completion in `bindings.usrcmds` offers. Without a base,
---a relative path resolves against Neovim's cwd, which for a buffer opened
---from elsewhere in the tree silently lands the file in a different folder.
---
---The expansion is `lib.nvim.cross.fs.expand_path` — the same one the `path`
---argument type in `bindings.usrcmds` uses — and deliberately *not*
---`fn.expand`. This string is a destination the user typed: `~` and `$VAR`
---in it are references to expand, but `*`, `?`, `[` and `{` are characters in
---a file name. `fn.expand` globs them, so `:File rename note[1].md` resolved
---to whichever existing file the pattern `note[1].md` matched — `note1.md` —
---and renamed to that, or refused with "destination already exists" naming a
---path the user never typed. A glob is also the wrong tool by definition
---here: the destination of a rename does not exist yet, so there is nothing
---for it to match.
---
---Separators are unified afterwards, which `fn.expand` used to do as a side
---effect of globbing. That half of it is worth keeping and is the point of
---this function: the result is a buffer name, a notification, and the key the
---rest of the plugin compares paths on, and this is where the second spelling
---of one path was being minted. A relative destination is joined onto its base
---with `/`, so `:File rename NEW.md` on Windows produced
---`C:\dir\sub/NEW.md` — the same file as `C:\dir\sub\NEW.md` and unequal to it
---as a string. `ops/bulk.lua` and `ops/cycle.lua` both carry a normalizing
---`comparable` for exactly this; unifying at the source is what makes those
---belt-and-braces rather than load-bearing.
---
---Only on Windows: a backslash is an ordinary character in a POSIX file name,
---so rewriting one there would corrupt the path rather than respell it.
---
---Called exactly once per typed path: what comes out is a real path, and a
---`$NAME` left in it is part of a name. The callers that have to look at the
---result first (`features/save_prompt.lua`) call it themselves and hand the
---result on with `opts.literal`.
---@param raw string
---@param base? string  Directory to resolve relative input against.
---@return string|nil abs  Absolute path, or nil on error.
local function resolve_path(raw, base)
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  local real, rest = split_existing(raw)
  local exp = real and (real .. expand_name(rest)) or expand_path(raw)
  if type(exp) ~= "string" or exp == "" then
    return nil
  end
  if base and base ~= "" and not is_absolute(exp) then
    exp = base .. "/" .. exp
  end
  local abs = fn.fnamemodify(exp, ":p")
  if abs == "" then
    return nil
  end
  return unify(abs)
end

---The absolute path a typed one stands for (`~`, `$VAR`, relative to `base` or
---the cwd), or nil. Hand it to an op of this module with `literal = true`.
M.resolve = resolve_path

---The absolute path of the typed file name `name` in the existing folder `dir`:
---`$VAR` is expanded in the name, never in the folder.
---@param dir string
---@param name string
---@return string
function M.resolve_in(dir, name)
  return unify(fn.fnamemodify(dir .. "/" .. expand_name(name), ":p"))
end

---@internal
---The absolute destination of an op: `path` itself when the caller says it is
---resolved already, else what the user typed. On Windows under the name the
---folder lists it by (see `util/win_name.lua`).
---@param path string
---@param opts { literal?: boolean }
---@param base? string
---@return string|nil
local function destination(path, opts, base)
  if opts.literal and type(path) == "string" and path ~= "" then
    return win_name.entry(path)
  end
  local abs = resolve_path(path, base)
  return abs and win_name.entry(abs)
end

---@internal
---Build the `lib.nvim.cross.fs.mutate` retry options for a mutation on
---`path`. Beyond the attempt budget, the `on_retry` hook does the two things
---that make retrying worthwhile at all — waiting alone cannot outlast a
---handle held inside this very Neovim process:
---
---  1. Releases neo-tree's leaked `fs_event` handles on the path via
---     `lib.nvim.neotree.watch`. Neo-tree only ever `:stop()`s those, never
---     `:close()`s them, so on Windows the directory stays open at the OS
---     level until the GC runs. A no-op when that guard isn't installed.
---  2. Fires `User FileopsRetry`, so any other plugin can drop its own
---     handle. `lib.nvim` waits with `vim.wait`, which keeps the event loop
---     running — libuv closes handles on the next tick, so a handle released
---     here really is gone by the following attempt.
---@param path string  Path the mutation acts on.
---@param retry? FileOps.RetryConfig
---@return table
local function retry_opts(path, retry)
  retry = retry or {}
  return {
    attempts = retry.attempts,
    backoff_ms = retry.backoff_ms,
    on_retry = function(attempt, err)
      pcall(function()
        require("lib.nvim.neotree.watch").release(path)
      end)
      pcall(api.nvim_exec_autocmds, "User", {
        pattern = "FileopsRetry",
        data = { path = path, attempt = attempt, err = err },
      })
    end,
  }
end

---@internal
---libuv reports a Windows sharing violation as `EBUSY`/`EPERM`/`EACCES`.
---Once the retry budget is spent, the bare code is a dead end for the user,
---so name the actual situation: some *other* process holds the file open. An
---open Neovim buffer is never the cause — Neovim closes the file after
---reading it and only keeps its swap file open.
---@param err string|nil
---@return string
local function explain_fs_error(err)
  local msg = tostring(err)
  local code = msg:match("^(%u+):")
  if code == "EBUSY" or code == "EPERM" or code == "EACCES" then
    return msg
      .. " — another process is holding the file open"
      .. " (virus scanner, search indexer, OneDrive, a file watcher);"
      .. " the open buffer itself is not the cause"
  end
  return msg
end

-- ─── Explorer refresh / change events ──────────────────────────────────────────

---@class FileOps.ExplorerAdapter
---@field name string        Label for `M.explorers()`
---@field module string      `package.loaded` key; the adapter is skipped until that module is loaded
---@field reload fun()       Reload the explorer in place (no root change)

---Register a file-explorer adapter on `lib.nvim.explorer` (replaces one of the same `name`).
---Kept as the stable entry point; fileops adapters only need to reload, so a
---missing `filetypes`/`detect` is filled with a detector that never claims a buffer.
---@param adapter FileOps.ExplorerAdapter
function M.register_explorer(adapter)
  vim.validate("name", adapter.name, "string")
  vim.validate("module", adapter.module, "string")
  vim.validate("reload", adapter.reload, "function")
  local entry = vim.tbl_extend("keep", {}, adapter)
  if entry.filetypes == nil and entry.detect == nil then
    entry.detect = function()
      return false
    end
  end
  require("lib.nvim.explorer").register(entry)
end

---Names of the registered explorer adapters, in reload order.
---@return string[]
function M.explorers()
  local out = {}
  for i, a in ipairs(require("lib.nvim.explorer").adapters()) do
    out[i] = a.name
  end
  return out
end

---@internal
---Reload known file-explorer plugins in place (no root change) so they pick
---up a file that was just created/renamed/moved/copied/deleted elsewhere in
---the tree. `lib.nvim.explorer.reload_all` guards every call; plugins that
---are not loaded are silently skipped.
local function reload_explorers()
  require("lib.nvim.explorer").reload_all()
end

---Notify listeners that a file op changed the tree: always emits a
---`User FileopsChanged` autocmd (so any plugin/user config can react), and
---additionally reloads neo-tree/nvim-tree in place unless
---`opts.refresh_explorers == false`. Exported (not just local) so other ops
---modules (e.g. `ops.bulk`) can reuse it for the same behavior.
---@param action string  e.g. "touch", "rename", "move", "duplicate", "copy", "delete", "new", "mkdir".
---@param path string    Absolute path the op acted on (its resulting location for renames/moves).
---@param opts? { refresh_explorers?: boolean }
function M.notify_change(action, path, opts)
  opts = opts or {}
  pcall(api.nvim_exec_autocmds, "User", {
    pattern = "FileopsChanged",
    data = { action = action, path = path },
  })
  if opts.refresh_explorers ~= false then
    reload_explorers()
  end
end

-- ─── Create / open operations ─────────────────────────────────────────────────

---Ensure the parent directory of `path` exists (create recursively if needed).
---@param path string  Absolute path.
---@return boolean ok
---@return string|nil err
function M.ensure_parent(path)
  local dir = fn.fnamemodify(path, ":p:h")
  if dir == "" then
    return false, "cannot resolve parent directory"
  end
  if fn.isdirectory(dir) == 1 then
    return true, nil
  end
  if not fsops.mkdir_p(dir) then
    return false, "cannot create directory: " .. dir
  end
  return true, nil
end

---@internal
---Why `abs` is no name for a file, nil when it is one. `new/` names a folder:
---making the parents of it made that folder, and then nothing fit onto it.
---@param abs string
---@return string|nil
local function folder_name(abs)
  -- elsewhere than on Windows a backslash is part of a name
  if abs:match(fn.has("win32") == 1 and "[/\\]$" or "/$") then
    return "destination names a folder, not a file: " .. abs
  end
  return nil
end

---Set the current buffer's file name (creates parent dirs if needed).
---Does NOT write the buffer to disk.
---@param path string  Destination path (may be relative or use ~).
---@param opts? { literal?: boolean, write?: boolean, bang?: boolean, refresh_explorers?: boolean }
---@return boolean ok
---@return string|nil msg
function M.edit_new(path, opts)
  opts = opts or {}
  local abs = destination(path, opts)
  if not abs then
    return false, "invalid path: " .. tostring(path)
  end
  local no_name = win_name.refusal(abs)
  if no_name then
    return false, no_name
  end
  -- Refused before the buffer takes the name: afterwards it would stand there
  -- under the name of a file it has nothing to do with.
  if opts.write then
    if fn.isdirectory(abs) == 1 then
      return false, "write failed: destination is a directory: " .. abs
    end
    if not opts.bang and uv.fs_lstat(abs) then
      return false, "write failed: destination already exists (use ! to overwrite): " .. abs
    end
    if not opts.bang and vim.bo.readonly then
      return false, "write failed: 'readonly' option is set (use ! to override): " .. abs
    end
  end
  local folder = folder_name(abs)
  if folder then
    return false, folder
  end
  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  -- `nvim_buf_set_name` is `:file` without the command line: the name is used
  -- exactly as resolved, instead of being expanded a second time. See
  -- `util/excmd.lua` for why that second expansion is never wanted here.
  local ok, err = pcall(api.nvim_buf_set_name, 0, abs)
  if not ok then
    return false, "file command failed: " .. tostring(err)
  end

  if opts.write then
    local write_cmd = opts.bang and "write!" or "write"
    local wok, werr = pcall(function()
      vim.cmd(write_cmd)
    end)
    if not wok then
      return false, "write failed: " .. tostring(werr)
    end
  end

  M.notify_change("new", abs, opts)
  return true, "created " .. abs
end

---Save a copy of the current buffer under a new path (like `:saveas`).
---Creates parent directories automatically.
---@param path string
---@param opts? { literal?: boolean, bang?: boolean, refresh_explorers?: boolean }
---@return boolean ok
---@return string|nil msg
function M.save_as(path, opts)
  opts = opts or {}
  local abs = destination(path, opts)
  if not abs then
    return false, "invalid path: " .. tostring(path)
  end
  local no_name = win_name.refusal(abs)
  if no_name then
    return false, no_name
  end
  local folder = folder_name(abs)
  if folder then
    return false, folder
  end
  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  local ok, err = pcall(excmd.with_path, "saveas", abs, { bang = opts.bang })
  if not ok then
    return false, "saveas failed: " .. tostring(err)
  end

  M.notify_change("saveas", abs, opts)
  return true, "saved as " .. abs
end

---Write a copy of the current buffer to `path` without changing buffer name.
---Creates parent directories automatically.
---@param path string
---@param opts? { literal?: boolean, bang?: boolean, refresh_explorers?: boolean }
---@return boolean ok
---@return string|nil msg
function M.write_to(path, opts)
  opts = opts or {}
  local abs = destination(path, opts)
  if not abs then
    return false, "invalid path: " .. tostring(path)
  end
  local no_name = win_name.refusal(abs)
  if no_name then
    return false, no_name
  end
  local folder = folder_name(abs)
  if folder then
    return false, folder
  end
  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  local ok, err = pcall(excmd.with_path, "write", abs, { bang = opts.bang })
  if not ok then
    return false, "write to failed: " .. tostring(err)
  end

  M.notify_change("writeto", abs, opts)
  return true, "written to " .. abs
end

---Ensure the parent directory of the current buffer's file exists.
---@param opts? { refresh_explorers?: boolean }
---@return boolean ok
---@return string|nil msg
function M.mk_parent(opts)
  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end
  local p = buf_path(b)
  if not p then
    return false, "current buffer has no file name"
  end
  local ok, msg = M.ensure_parent(p)
  if ok then
    M.notify_change("mkdir", p, opts)
  end
  return ok, msg
end

-- ─── Touch ────────────────────────────────────────────────────────────────────

---Create an empty file at `path` if it doesn't already exist (creates parent
---directories). Real `touch` semantics: an existing file is left untouched,
---never truncated. Does not require or open a buffer.
---@param path string  Destination path (may be relative or use ~).
---@param opts? { literal?: boolean, refresh_explorers?: boolean }
---@return boolean ok
---@return string|nil msg
function M.touch(path, opts)
  opts = opts or {}
  local abs = destination(path, opts)
  if not abs then
    return false, "invalid path: " .. tostring(path)
  end
  local no_name = win_name.refusal(abs)
  if no_name then
    return false, no_name
  end
  local folder = folder_name(abs)
  if folder then
    return false, folder
  end

  if fn.filereadable(abs) == 1 then
    return true, "already exists: " .. abs
  end

  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  local fd, err = uv.fs_open(abs, "wx", 420) -- O_CREAT|O_EXCL, mode 0644
  if not fd then
    -- Lost a create race to something else between the filereadable check
    -- and here; the file existing is the outcome we wanted either way.
    if type(err) == "string" and err:match("^EEXIST") then
      return true, "already exists: " .. abs
    end
    return false, "touch failed: " .. tostring(err)
  end
  uv.fs_close(fd)

  M.notify_change("touch", abs, opts)
  return true, "touched " .. abs
end

-- ─── Rename / Move ────────────────────────────────────────────────────────────

---@internal
---@param abs string
---@return string
local function taken(abs)
  return "destination already exists (use ! to overwrite): " .. abs
end

---@internal
---Whether `abs` is the name `old` has already, in other upper and lower case, on
---a file system that ignores case: `Foo.txt` to `foo.txt` replaces nothing. A
---lib.nvim that is older cannot tell, then it counts as an existing file.
---@param old string
---@param abs string
---@return boolean
local function is_respelling(old, abs)
  return fsops.is_respelling ~= nil and fsops.is_respelling(old, abs)
end

---@internal
---Why nothing may be moved or copied to `abs`, nil when it may. Looked up
---without following a link: a dangling one is something that is there, too.
---@param abs string
---@param bang boolean|nil
---@param respelled boolean|nil  `abs` is there, but it is the file itself (see `is_respelling`).
---@return string|nil
local function refusal(abs, bang, respelled)
  local no_name = win_name.refusal(abs)
  if no_name then
    return no_name
  end
  if fn.isdirectory(abs) == 1 then
    return "destination is a directory: " .. abs
  end
  local folder = folder_name(abs)
  if folder then
    return folder
  end
  if uv.fs_lstat(abs) and not (bang or respelled) then
    return taken(abs)
  end
  return nil
end

---@internal
---The message for a rename or copy that failed. The destination can turn up
---after `refusal` has looked; lib.nvim reports that as `EEXIST` then.
---@param what string
---@param err string|nil
---@param abs string
---@return string
local function failed(what, err, abs)
  if tostring(err):match("^EEXIST") then
    return taken(abs)
  end
  return what .. " failed: " .. explain_fs_error(err)
end

---@internal
---Whether `path` still is the placeholder that holds a name, told by the text
---written into it. File numbers and times cannot tell: Windows' numbers are
---often rounded, files made right after each other agree in every time, and what
---is moved onto the name inherits its creation time (NTFS).
---@param path string
---@param mark string
---@return boolean
local function holds(path, mark)
  local st = uv.fs_lstat(path)
  if not st or st.type ~= "file" or st.size ~= #mark then
    return false
  end
  local fd = uv.fs_open(path, "r", 0)
  if not fd then
    return false
  end
  local text = uv.fs_read(fd, #mark, 0)
  uv.fs_close(fd)
  return text == mark
end

---@internal
---`git mv -f`, but only to a name that is free. git replaces what is there
---with `-f`, and what turned up since `refusal` looked would be gone. So a
---file made exclusively holds the name before git starts, and git replaces
---that one.
---@param old string
---@param abs string
---@param git_cmd string|nil
---@return boolean ok
---@return string|nil err  "EEXIST…" when the name is taken
local function git_mv_new(old, abs, git_cmd)
  local fd, err = uv.fs_open(abs, "wx", 384) -- 0600
  if not fd then
    return false, err
  end
  local mark = ("fileops placeholder %d %d\n"):format(uv.os_getpid(), uv.hrtime())
  local written, write_err = uv.fs_write(fd, mark, 0)
  uv.fs_close(fd)
  -- without its mark the placeholder could not be told apart and would stay behind
  if written ~= #mark then
    uv.fs_unlink(abs)
    return false, write_err or "the name could not be held: " .. abs
  end

  local ok, git_err = git.mv(old, abs, git_cmd)
  if ok then
    return true, nil
  end
  -- Free the name again, unless something else has it by now.
  if holds(abs, mark) then
    uv.fs_unlink(abs)
  end
  return false, git_err
end

---@internal
---Write the current buffer `b` before its file is moved or copied. `:write` can
---end without an error and without having written: the file was changed on disk
---meanwhile, Neovim asks whether to write over that, and the answer is no.
---@param b integer
---@return boolean ok
---@return string|nil err
local function save_first(b)
  local path = api.nvim_buf_get_name(b)
  local before = uv.fs_stat(path)
  local ok, err = pcall(function()
    vim.cmd("write")
  end)
  if not ok then
    return false, tostring(err)
  end
  -- Not `modified` alone: an autocommand may change the text again after the write. (`BufWritePost` comes in both
  -- cases.)
  local after = uv.fs_stat(path)
  local untouched = before
    and after
    and before.size == after.size
    and vim.deep_equal(before.mtime, after.mtime)
  if untouched and api.nvim_buf_is_valid(b) and vim.bo[b].modified then
    return false, "the buffer was not written"
  end
  return true, nil
end

---@internal
---Shared implementation for `M.rename` and `M.move`: rename the file of the
---current buffer on disk via `fsops.rename_file` (works across directories
---too, so this also covers "move") and re-point the buffer at the new path.
---The only behavioral difference between the two public entry points is
---whether the buffer is reloaded from disk afterwards (`opts.reload`):
---`rename` resets signs/diagnostics via a fresh `:edit`, `move` leaves the
---buffer's content/undo history untouched.
---@param new_path string  New path (may be relative or use ~).
---@param opts? { literal?: boolean, bang?: boolean, reload?: boolean, action?: string, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, session_compat?: boolean, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
local function move_or_rename(new_path, opts)
  opts = opts or {}
  local reload = opts.reload ~= false
  local action = opts.action or "rename"

  local moved_buffers, reason = rebuffer.moved_buffers()
  if not moved_buffers then
    return false, action .. " " .. reason
  end

  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end

  local old = buf_path(b)
  if not old then
    return false, "current buffer has no file name"
  end

  if fn.filereadable(old) ~= 1 then
    return false, "source file does not exist or is not readable: " .. old
  end

  local abs = destination(new_path, opts, fn.fnamemodify(old, ":p:h"))
  if not abs then
    return false, "invalid destination: " .. tostring(new_path)
  end

  local respelled = is_respelling(old, abs)
  local why_not = refusal(abs, opts.bang, respelled)
  if why_not then
    return false, why_not
  end
  -- A buffer open on the destination: its unsaved changes are nobody's to
  -- throw away, and while it is there this buffer cannot take the name.
  local in_the_way = rebuffer.loaded_at(abs, b)
  for _, other in ipairs(in_the_way) do
    if vim.bo[other].modified then
      return false, "the destination is open with unsaved changes: " .. abs
    end
  end

  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  -- Write unsaved changes before renaming so no data is lost
  if vim.bo[b].modified then
    local ok, err = save_first(b)
    if not ok then
      return false, "save failed before " .. action .. ": " .. tostring(err)
    end
  end

  -- Other buffers of the same file, opened through a link: Windows keeps the link
  -- in the name. Looked up before the rename, the old name leads nowhere after it.
  local others = vim.tbl_filter(function(item)
    return item.buf ~= b
  end, moved_buffers.plan(old, abs))

  local tracked = opts.git_aware and git.is_tracked(old, opts.git_cmd)
  local used_git = false

  if tracked and not opts.git_warn_only then
    -- no empty file can hold a name the file has itself
    local mv = (opts.bang or respelled) and git.mv or git_mv_new
    local gok, gerr = mv(old, abs, opts.git_cmd)
    if not gok then
      if tostring(gerr):match("^EEXIST") then
        return false, taken(abs)
      end
      return false, action .. " failed (git mv): " .. tostring(gerr)
    end
    used_git = true
  end

  if not used_git then
    local ropts = retry_opts(old, opts.retry)
    ropts.excl = not opts.bang -- a lib.nvim that is older ignores it
    local ok, err = fsops.rename_file(old, abs, ropts)
    if not ok then
      return false, failed(action, err, abs)
    end
  end

  for _, other in ipairs(in_the_way) do
    if api.nvim_buf_is_valid(other) then
      for _, win in ipairs(fn.win_findbuf(other)) do
        pcall(api.nvim_win_set_buf, win, b)
      end
      pcall(api.nvim_buf_delete, other, { force = true })
    end
  end

  -- Update buffer to point at new path. `nvim_buf_set_name` rather than
  -- `:file`, so the name is the one just resolved and not whatever a second
  -- round of wildcard expansion made of it (see `util/excmd.lua`).
  pcall(api.nvim_buf_set_name, b, abs)
  if reload then
    -- reload from disk so signs/diagnostics reset
    pcall(function()
      vim.cmd("edit")
    end)
  else
    rebuffer.settle(b)
  end
  -- after the current one: of two buffers of one file Neovim gives the name to the first
  local left = moved_buffers.follow(others, not reload and rebuffer.settle or nil)

  M.notify_change(action, abs, opts)

  -- Keep an active `:mksession` session pointed at the new path instead of a
  -- now-stale one. `v:this_session` is set by Vim/Neovim itself whenever a
  -- session was loaded or saved; resaving it is a no-op when none is active.
  -- The session file must be passed explicitly: bare `:mksession!` ignores
  -- `v:this_session` and writes `./Session.vim` in the cwd instead.
  -- Third-party session managers (possession.nvim, sessions.nvim, ...) can
  -- react to the `User FileopsChanged` autocmd fired just above instead.
  if opts.session_compat and vim.v.this_session ~= "" then
    pcall(excmd.with_path, "mksession", vim.v.this_session, { bang = true })
  end

  local suffix = tracked and (used_git and " (git mv)" or " (git-tracked)") or ""
  local msg = (action .. "d %s → %s%s"):format(
    fn.fnamemodify(old, ":t"),
    fn.fnamemodify(abs, ":t"),
    suffix
  )
  for _, item in ipairs(left) do
    msg = msg .. "; " .. item.text
  end
  return true, msg
end

---Rename the file of the current buffer on disk and update the buffer name.
---Reloads the buffer from disk afterwards (resets signs/diagnostics).
---@param new_path string  New path (may be relative or use ~).
---@param opts? { literal?: boolean, bang?: boolean, refresh_explorers?: boolean, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, session_compat?: boolean, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.rename(new_path, opts)
  opts = opts or {}
  return move_or_rename(new_path, {
    bang = opts.bang,
    reload = true,
    action = "rename",
    refresh_explorers = opts.refresh_explorers,
    git_aware = opts.git_aware,
    git_warn_only = opts.git_warn_only,
    git_cmd = opts.git_cmd,
    session_compat = opts.session_compat,
    retry = opts.retry,
    literal = opts.literal,
  })
end

---Move the file of the current buffer on disk to a (possibly different)
---directory and update the buffer name. Unlike `M.rename`, the buffer is
---NOT reloaded from disk afterwards — its content and undo history stay
---exactly as they were, only the on-disk location and buffer name change.
---@param new_path string  New path (may be relative or use ~).
---@param opts? { literal?: boolean, bang?: boolean, refresh_explorers?: boolean, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, session_compat?: boolean, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.move(new_path, opts)
  opts = opts or {}
  return move_or_rename(new_path, {
    bang = opts.bang,
    reload = false,
    action = "move",
    refresh_explorers = opts.refresh_explorers,
    git_aware = opts.git_aware,
    git_warn_only = opts.git_warn_only,
    git_cmd = opts.git_cmd,
    session_compat = opts.session_compat,
    retry = opts.retry,
    literal = opts.literal,
  })
end

-- ─── Duplicate ────────────────────────────────────────────────────────────────

---@internal
---Copy `src` to `dest`. An existing `dest` is replaced only once the copy is
---complete: copying straight into it empties it first, and libuv removes it
---when the copy fails half way (disk full, share gone) -- both files' worth of
---"overwrite" for nothing. With `ropts.excl` nothing is replaced, also not what
---turns up while the copy is made; a lib.nvim that is older ignores it.
---@param src string
---@param dest string
---@param ropts table
---@return boolean ok
---@return string|nil err
local function copy_over(src, dest, ropts)
  -- a link is written through, as before: what it points to is what is replaced
  local real = uv.fs_realpath(dest)
  if not real or real == uv.fs_realpath(src) then
    return fsops.copy_file(src, dest, ropts)
  end
  local tmp = ("%s.fileops-%d.tmp"):format(real, uv.os_getpid())
  local ok, err = fsops.copy_file(src, tmp, ropts)
  if ok then
    ok, err = fsops.rename_file(tmp, real, ropts)
  end
  if not ok then
    uv.fs_unlink(tmp)
  end
  return ok, err
end

---Copy the current buffer's file to `new_path` and open the duplicate. No
---git command is run for tracked sources (there's no `git`-native "copy" —
---the new file just isn't tracked yet); `opts.git_aware` only adds a note
---to the returned message so the caller can warn if it wants to.
---@param new_path string
---@param opts? { literal?: boolean, bang?: boolean, open?: boolean, verb?: string, refresh_explorers?: boolean, git_aware?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.duplicate(new_path, opts)
  opts = opts or {}
  local open = opts.open ~= false -- open by default
  local verb = opts.verb or "duplicated"

  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end

  local src = buf_path(b)
  if not src then
    return false, "current buffer has no file name"
  end

  if fn.filereadable(src) ~= 1 then
    return false, "source file does not exist: " .. src
  end

  local abs = destination(new_path, opts, fn.fnamemodify(src, ":p:h"))
  if not abs then
    return false, "invalid destination: " .. tostring(new_path)
  end

  local why_not = refusal(abs, opts.bang)
  if why_not then
    return false, why_not
  end
  -- As for a move: a buffer's unsaved changes are nobody's to write over, and
  -- the duplicate would be shown as that buffer, not as the copy.
  for _, other in ipairs(rebuffer.loaded_at(abs, b)) do
    if vim.bo[other].modified then
      return false, "the destination is open with unsaved changes: " .. abs
    end
  end

  local pok, perr = M.ensure_parent(abs)
  if not pok then
    return false, perr
  end

  -- Flush unsaved content first
  if vim.bo[b].modified then
    local ok, err = save_first(b)
    if not ok then
      return false, "save failed before duplicate: " .. tostring(err)
    end
  end

  local ropts = retry_opts(src, opts.retry)
  ropts.excl = not opts.bang
  local ok, err = copy_over(src, abs, ropts)
  if not ok then
    return false, failed("copy", err, abs)
  end

  if open then
    pcall(excmd.with_path, "edit", abs)
  end

  M.notify_change(verb == "copied" and "copy" or "duplicate", abs, opts)
  local tracked = opts.git_aware and git.is_tracked(src, opts.git_cmd)
  local suffix = tracked and " (source is git-tracked)" or ""
  return true,
    ("%s %s → %s%s"):format(verb, fn.fnamemodify(src, ":t"), fn.fnamemodify(abs, ":t"), suffix)
end

-- ─── Copy ─────────────────────────────────────────────────────────────────────

---Copy the current buffer's file to `new_path` without opening the copy.
---Silent counterpart to `M.duplicate` — same validation and libuv copy, just
---`opts.open` forced off.
---@param new_path string
---@param opts? { literal?: boolean, bang?: boolean, refresh_explorers?: boolean, git_aware?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.copy(new_path, opts)
  opts = opts or {}
  return M.duplicate(new_path, {
    bang = opts.bang,
    open = false,
    verb = "copied",
    refresh_explorers = opts.refresh_explorers,
    git_aware = opts.git_aware,
    git_cmd = opts.git_cmd,
    retry = opts.retry,
    literal = opts.literal,
  })
end

-- ─── Delete ───────────────────────────────────────────────────────────────────

---@internal
---Move every window currently displaying `bufnr` onto an alternate listed
---buffer, so that deleting `bufnr` does not spawn a throwaway empty buffer when
---other buffers still exist. Prefers the alternate file (`#`) for a natural
---"return to where I was" feel. Candidates must have a real file name, so
---Neovim's original empty no-name scratch buffer is never picked as the alt.
---@param bufnr integer
---@return boolean switched  True if an alternate was found and applied.
local function switch_windows_off(bufnr)
  local alt = nil

  local altfile = fn.bufnr("#")
  if
    altfile ~= -1
    and altfile ~= bufnr
    and api.nvim_buf_is_valid(altfile)
    and vim.bo[altfile].buflisted
    and buf_path(altfile)
  then
    alt = altfile
  end

  if not alt then
    for _, b in ipairs(api.nvim_list_bufs()) do
      if
        b ~= bufnr
        and api.nvim_buf_is_valid(b)
        and vim.bo[b].buflisted
        and vim.bo[b].buftype == ""
        and buf_path(b)
      then
        alt = b
        break
      end
    end
  end

  if not alt then
    return false
  end

  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == bufnr then
      pcall(api.nvim_win_set_buf, win, alt)
    end
  end
  return true
end

---@internal
---What is said of a delete.
---@param path string
---@param trash boolean
---@param ok boolean
---@param err any
---@param res table|nil  Of lib.nvim's trash.
---@param suffix string|nil
---@return boolean ok, string msg
local function disk_result(path, trash, ok, err, res, suffix)
  if ok then
    return true,
      (trash and "trashed " or "deleted ") .. fn.fnamemodify(path, ":t") .. (suffix or "")
  end
  local msg = (trash and "trash failed: " or "delete failed: ") .. explain_fs_error(err)
  -- On Windows the file can end up under another name (its old place was taken meanwhile):
  -- whoever looks for it needs that name.
  local at = res and res.path
  if at and vim.fs.normalize(at) ~= vim.fs.normalize(path) and not msg:find(at, 1, true) then
    msg = msg .. "; it is now " .. at
  end
  return false, msg
end

---@internal
---Actually remove `path` from disk per the trash/permanent + git-awareness
---policy — the part of a delete that is the same whether the path came from
---the current buffer (`delete_current`) or was resolved some other way
---(`delete_path`, e.g. an asset a linking file pointed at). `path` is
---assumed to already exist; callers check that first (their "does not
---exist" wording differs slightly, and `delete_current`'s check happens
---before the unsaved-changes/on_before_delete guards, which apply only
---there).
---@param path string
---
---With `cb`, a trash delete runs asynchronously and the result goes to `cb`
---on the main loop: the OS trash program (PowerShell plus `Add-Type` on
---Windows, half a second and more) no longer blocks the editor. Without
---`cb`, or for a permanent delete, it runs synchronously and returns the
---result (and also hands it to `cb`, when given).
---`opts.keep(path)` is asked right before the disk is touched, after git was asked: true leaves the path where it is
---(`ok` false, no `msg`).
---@param opts { mode?: "trash"|"permanent", git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig, keep?: fun(path: string): boolean }
---@param cb? fun(ok: boolean, msg: string|nil)
---@return boolean|nil ok, string|nil msg  nil when the result goes to `cb` later
local function delete_path_from_disk(path, opts, cb)
  -- Anything other than the literal "permanent" degrades to the documented
  -- default ("trash"): unset (a caller of the public Lua API that never
  -- merged in `config.get().delete`) and an invalid/mistyped value must both
  -- land on the safer behavior, not on permanent, unrecoverable deletion.
  local trash = opts.mode ~= "permanent"
  local tracked = false
  local used_git = false
  local ok, err

  local function result(d_ok, d_err, res)
    local suffix = tracked and (used_git and " (git rm)" or " (git-tracked)") or ""
    return disk_result(path, trash, d_ok, d_err, res, suffix)
  end

  if trash and cb then
    ---There is no trash for it, it is still in place: ask whether it may go for good.
    ---@param res table  Of lib.nvim's trash.
    ---@param id table|nil  What lies there now: only that is deleted after the yes.
    local function ask_for_good(res, id)
      local answered = false
      local asked, ask_err = pcall(opts.on_no_trash, path, res, function(yes)
        if answered then
          return
        end
        answered = true
        if not yes then
          return cb(false, nil)
        end
        require("lib.nvim.fs.trash").for_good(path, res.no_trash, id, function(gone)
          trash = false -- for the words of the message
          cb(result(gone.ok, gone.err, gone))
        end)
      end)
      if not asked and not answered then
        answered = true
        cb(false, "trash failed: " .. tostring(ask_err))
      end
    end
    local function start_trash()
      if opts.keep and opts.keep(path) then
        return cb(false, nil)
      end
      local lib_trash = require("lib.nvim.fs.trash")
      lib_trash.trash(path, function(t_ok, t_err, res)
        -- a lib.nvim that is older says neither why nor how to go on: then it is a plain failure
        local ask = not t_ok
          and opts.on_no_trash
          and type(res) == "table"
          and res.no_trash
          and lib_trash.for_good
          and lib_trash.identity
        local id = ask and lib_trash.identity(path)
        vim.schedule(function()
          if ask then
            return ask_for_good(res, id)
          end
          cb(result(t_ok, t_err, res))
        end)
      end)
    end
    if not opts.git_aware then
      start_trash()
      return nil, nil
    end
    -- The `git ls-files` only decides the " (git-tracked)" suffix of the message here; asking it
    -- synchronously cost a git start (80 ms and more on Windows) before the editor could go on.
    git.is_tracked_async(path, function(is_tracked)
      tracked = is_tracked
      local started, start_err = pcall(start_trash)
      if not started then
        cb(false, "trash failed: " .. tostring(start_err))
      end
    end, opts.git_cmd)
    return nil, nil
  end

  tracked = opts.git_aware and git.is_tracked(path, opts.git_cmd) or false
  local ropts = retry_opts(path, opts.retry)
  local res

  if opts.keep and opts.keep(path) then
    if cb then
      cb(false, nil)
    end
    return false, nil
  end

  if trash then
    ok, err, res = require("lib.nvim.fs.trash").trash_blocking(path)
  elseif tracked and not opts.git_warn_only then
    ok, err = git.rm(path, opts.git_cmd)
    used_git = ok
    if not ok then
      -- Fall back to a plain delete rather than leaving the file untouched.
      ok, err = fsops.delete_file(path, ropts)
    end
  else
    ok, err = fsops.delete_file(path, ropts)
  end
  local r_ok, r_msg = result(ok, err, res)
  if cb then
    cb(r_ok, r_msg)
  end
  return r_ok, r_msg
end

---Absolute path of the current buffer's file, or nil if it has none / the
---buffer is invalid. Exported for a caller that needs to know what
---`delete_current`/other buffer-bound ops would act on before calling them —
---e.g. a soft integration deciding whether to scan the file first.
---@return string|nil
function M.current_path()
  local b = cur_buf()
  return b and buf_path(b)
end

---Paths `delete_current_async` is deleting right now (path -> true).
---@type table<string, true>
local deleting = {}

---Whether `delete_current_async` is deleting `path` right now (the trash
---program still runs). Lets a caller skip its own prompts for a second press
---of the delete key instead of asking again only to be refused.
---@param path string|nil
---@return boolean
function M.is_deleting(path)
  return path ~= nil and deleting[path] == true
end

---@internal
---The checks `delete_current` runs before anything touches the disk.
---@param opts table
---@return integer|nil bufnr, string pathOrErr  nil bufnr: refused, the second value says why
local function delete_current_guard(opts)
  local b = opts.bufnr or cur_buf()
  if not b or not api.nvim_buf_is_valid(b) then
    return nil, "no valid buffer"
  end

  local path = buf_path(b)
  if not path then
    return nil, "current buffer has no file name"
  end

  if fn.filereadable(path) ~= 1 then
    return nil, "file does not exist or is not readable: " .. path
  end
  local other = win_name.undeletable(path, true)
  if other then
    return nil, other
  end

  -- Guard unsaved changes BEFORE touching the disk: abort unless forced, so a
  -- follow-up `:File! delete` still has a file to delete and can force-close.
  if vim.bo[b].modified and not opts.force then
    return nil, "buffer has unsaved changes — use :File! delete to delete and force-close"
  end

  -- Give the hook a chance to veto (e.g. warn on git-tracked files) before
  -- anything touches the disk.
  if opts.on_before_delete and opts.on_before_delete(path) == false then
    return nil, "deletion cancelled by on_before_delete hook: " .. path
  end
  return b, path
end

---@internal
---What `delete_current` does once the file is gone: close its buffer and
---tell the explorers.
---@param b integer
---@param path string
---@param opts table
---@param edited? boolean The buffer changed while the trash program ran (async only)
---@return string|nil kept  why the buffer is still open, nil when it was closed
local function delete_current_finish(b, path, opts, edited)
  local kept = nil
  if api.nvim_buf_is_valid(b) then
    if edited then
      -- Typed while the trash program ran: closing would throw those edits
      -- away (force) or fail (no force). Keep the buffer; a `:w` writes the
      -- file back, which is what someone who kept typing may well want.
      kept = "buffer kept open: it was edited during the delete"
    else
      -- Steer any window off this buffer first, so closing it reuses an existing
      -- buffer instead of spawning an empty one when other buffers exist.
      -- (force already implied by the guard above for modified ones)
      switch_windows_off(b)
      local closed, close_err = pcall(api.nvim_buf_delete, b, { force = opts.force or false })
      if not closed then
        kept = "buffer could not be closed: " .. tostring(close_err)
      end
    end
  end

  M.notify_change("delete", path, opts)
  return kept
end

---Delete the file of the current buffer from disk and close the buffer.
---Git-aware deletion (`opts.git_aware` + not `opts.git_warn_only`) only
---applies when `opts.mode` is `"permanent"` — an unset or unrecognized mode
---defaults to `"trash"` (see `delete_path_from_disk`), and trashing a file is
---a different operation than `git rm`, so trash mode always uses the trash
---path and just notes tracked-ness in the message. Synchronous: a trash
---delete waits for the OS trash program; `delete_current_async` does not.
---@param opts? { force?: boolean, mode?: "trash"|"permanent", on_before_delete?: (fun(path: string): boolean|nil), refresh_explorers?: boolean, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.delete_current(opts)
  opts = opts or {}
  local b, path = delete_current_guard(opts)
  if not b then
    return false, path
  end

  local ok, msg = delete_path_from_disk(path, opts)
  if not ok then
    return false, msg
  end

  delete_current_finish(b, path, opts)
  return true, msg
end

---`delete_current` with the result handed to `cb` instead of returned: a
---trash delete (the default mode) runs without blocking the editor, the
---buffer closes once the file is in the trash. The checks before the delete
---(no file, unsaved changes, `on_before_delete`) still answer at once,
---through `cb`. `:File delete` and the delete keymaps take this path.
---`opts.bufnr` names the buffer when a question was asked in between: the
---current one may be another by the time it is answered.
---`opts.on_no_trash(path, result, answer)` is called when there is no trash for the file (Windows:
---a network drive, a bin that is switched off or too small) and it is still in place;
---`answer(true)` deletes it for good, `answer(false)` leaves it, and `cb` gets no message then.
---Without it that is a failure like any other, with the reason.
---@param opts? { bufnr?: integer, force?: boolean, on_no_trash?: fun(path: string, result: table, answer: fun(yes: boolean)), mode?: "trash"|"permanent", on_before_delete?: (fun(path: string): boolean|nil), refresh_explorers?: boolean, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig }
---@param cb fun(ok: boolean, msg: string|nil, kept: string|nil)  kept: why the buffer is still open after a successful delete
function M.delete_current_async(opts, cb)
  opts = opts or {}
  -- A second delete of the same file while the trash program still runs (the key pressed twice)
  -- would hand the trash a file that is about to be gone and report its failure; refuse it
  -- before the checks, so `on_before_delete` is not asked twice either.
  local current = opts.bufnr and buf_path(opts.bufnr) or M.current_path()
  if current and deleting[current] then
    return cb(false, "already being deleted: " .. fn.fnamemodify(current, ":t"))
  end

  local b, path = delete_current_guard(opts)
  if not b then
    return cb(false, path)
  end

  deleting[path] = true
  -- The buffer stays editable while the trash program runs; an edit in that
  -- time must not be closed away, nor reported as if the buffer were gone.
  local tick = api.nvim_buf_get_changedtick(b)
  local settled = false
  local called, err = pcall(delete_path_from_disk, path, opts, function(ok, msg)
    settled = true
    deleting[path] = nil
    local kept = nil
    if ok then
      local edited = api.nvim_buf_is_valid(b) and api.nvim_buf_get_changedtick(b) ~= tick
      kept = delete_current_finish(b, path, opts, edited)
      if kept then
        msg = msg .. " (" .. kept .. ")"
      end
    end
    cb(ok, msg, kept)
  end)
  -- A start that throws (the trash program cannot be spawned) must not keep the path locked for
  -- the rest of the session; every later delete of it would answer "already being deleted".
  if not called and not settled then
    deleting[path] = nil
    cb(false, "trash failed: " .. tostring(err))
  end
end

---@internal
---Why `path` is not deleted at all, or nil.
---@param path string
---@param opts table
---@return string|nil
local function delete_path_refused(path, opts)
  local other = win_name.undeletable(path)
  if other then
    return other
  end
  if fn.filereadable(path) ~= 1 and fn.isdirectory(path) ~= 1 then
    return "path does not exist: " .. path
  end

  -- A directory passes the existence check above but the permanent path ends
  -- in `uv.fs_unlink`, which cannot remove one: libuv answers `EPERM` on
  -- Windows, the retry loop reads that as a transient sharing violation and
  -- spends its whole budget on it, and the message then blames a virus
  -- scanner. Say what is actually wrong instead. Trashing a directory is a
  -- different matter -- the OS trash backend handles it -- so only the
  -- permanent path is refused here.
  -- Kept in sync with `delete_path_from_disk`'s own trash/permanent decision:
  -- only an explicit "permanent" takes the fs_unlink path this guards against.
  if opts.mode == "permanent" and fn.isdirectory(path) == 1 then
    return "delete failed: " .. path .. " is a directory"
  end
  return nil
end

---Delete an arbitrary path from disk with the same trash/permanent + git-
---awareness policy `delete_current` applies to the current buffer's file —
---for a caller that resolved the path some other way and has no buffer of
---its own to close (e.g. an asset a just-deleted file linked to; see
---`fileops.integrations.filetree_assets`). Fires the same `User
---FileopsChanged` autocmd via `notify_change`, so an explorer refresh still
---happens. Does not run `on_before_delete` — the caller already decided to
---delete this specific path, there is nothing left to veto.
---@param path string
---@param opts? { mode?: "trash"|"permanent", git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig }
---@return boolean ok
---@return string|nil msg
function M.delete_path(path, opts)
  opts = opts or {}
  local refused = delete_path_refused(path, opts)
  if refused then
    return false, refused
  end

  local ok, msg = delete_path_from_disk(path, opts)
  if ok then
    M.notify_change("delete", path, opts)
  end
  return ok, msg
end

---`delete_path` with the result handed to `cb`: a trash delete runs without blocking the editor.
---For a folder on Windows that matters: with 50 000 files it takes about 20 s (measured 2026-12-24).
---A permanent delete answers before the call returns.
---@param path string
---@param opts? { mode?: "trash"|"permanent", git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: FileOps.RetryConfig, on_no_trash?: fun(path: string, result: table, answer: fun(yes: boolean)) }
---@param cb fun(ok: boolean, msg: string|nil)
function M.delete_path_async(path, opts, cb)
  opts = opts or {}
  local refused = delete_path_refused(path, opts)
  if refused then
    return cb(false, refused)
  end

  local settled = false
  local called, err = pcall(delete_path_from_disk, path, opts, function(ok, msg)
    settled = true
    if ok then
      M.notify_change("delete", path, opts)
    end
    cb(ok, msg)
  end)
  if not called then
    if settled then
      error(err, 0) -- not the delete's: `cb` raised
    end
    cb(false, "trash failed: " .. tostring(err))
  end
end

---`delete_path_async` for several, with one trash program for all of them where lib.nvim can do that
---(`trash_many`). Together, because Windows makes room in the Recycle Bin by throwing out what is
---oldest there: sent one by one, the last ones could push out the first.
---@param paths string[]
---@param opts? table  As for `delete_path_async`, and `keep?: fun(path: string): boolean`, asked right before a path
---goes: true leaves it where it is (its result has `kept`).
---@param cb fun(results: { ok: boolean, msg: string|nil, kept?: boolean }[])  One per path, same order.
function M.delete_paths_async(paths, opts, cb)
  opts = opts or {}
  local results, todo, index = {}, {}, {}
  for i, path in ipairs(paths) do
    local refused = delete_path_refused(path, opts)
    if refused then
      results[i] = { ok = false, msg = refused }
    else
      todo[#todo + 1], index[#index + 1] = path, i
    end
  end

  local function kept(path, i)
    if opts.keep and opts.keep(path) then
      results[i] = { ok = false, kept = true }
      return true
    end
    return false
  end

  local found, lib_trash = pcall(require, "lib.nvim.fs.trash")
  if #todo > 1 and opts.mode ~= "permanent" and found and lib_trash.trash_many then
    local going, at = {}, {}
    for n, path in ipairs(todo) do
      if not kept(path, index[n]) then
        going[#going + 1], at[#at + 1] = path, index[n]
      end
    end
    todo, index = going, at
    if #todo == 0 then
      return cb(results)
    end
    return lib_trash.trash_many(todo, function(said)
      vim.schedule(function()
        for n, i in ipairs(index) do
          local ok, msg = disk_result(todo[n], true, said[n].ok, said[n].err, said[n])
          results[i] = { ok = ok, msg = msg }
          if ok then
            M.notify_change("delete", todo[n], opts)
          end
        end
        cb(results)
      end)
    end)
  end

  local n = 0
  local function step()
    n = n + 1
    if not todo[n] then
      return cb(results)
    end
    -- not asked here: `git ls-files` runs before the delete, and the path can change while it does
    local was_kept = false
    local one = opts
    if opts.keep then
      one = vim.tbl_extend("force", opts, {
        keep = function(path)
          was_kept = opts.keep(path) == true
          return was_kept
        end,
      })
    end
    M.delete_path_async(todo[n], one, function(ok, msg)
      results[index[n]] = was_kept and { ok = false, kept = true } or { ok = ok, msg = msg }
      step()
    end)
  end
  step()
end

-- ─── Lock diagnosis ───────────────────────────────────────────────────────────

---Diagnose why a mutation on the current buffer's file fails with a sharing
---violation: is it locked *right now*, and which process holds it?
---
---Asynchronous, because the holder lookup spawns a helper process — hence a
---callback instead of this module's usual `(ok, msg)` return. The heavy
---lifting lives in `lib.nvim.cross.fs.lock`, so filetree.nvim and any other
---consumer report the same findings in the same words.
---@param cb fun(ok: boolean, msg: string)
---@param path? string  Defaults to the current buffer's file.
function M.diagnose_lock(cb, path)
  if not path or path == "" then
    local b = cur_buf()
    if not b then
      return cb(false, "no valid buffer")
    end
    path = buf_path(b)
    if not path then
      return cb(false, "current buffer has no file name")
    end
  end

  local ok_lock, lock = pcall(require, "lib.nvim.cross.fs.lock")
  if not ok_lock then
    return cb(false, "lib.nvim.cross.fs.lock unavailable — update lib.nvim")
  end

  lock.report(path, function(lines)
    -- lib.nvim names the holder; what a holder called `nvim` means is fileops's
    -- own knowledge (docs/WORKFLOW.md), so the hint is added here.
    for _, line in ipairs(lines) do
      if line:lower():match("^%s*pid%s+%d+%s+nvim%f[^%w_-]") then
        lines[#lines + 1] = ""
        lines[#lines + 1] =
          "holder nvim: not an open buffer (Neovim keeps only the swap file open)."
        lines[#lines + 1] = "It is a leaked watcher, such as neo-tree's: no retry outwaits it,"
        lines[#lines + 1] = "close the watcher or restart that Neovim."
        break
      end
    end
    cb(true, table.concat(lines, "\n"))
  end)
end

-- ─── Info ─────────────────────────────────────────────────────────────────────

---@internal
---Human-readable byte size (binary units, e.g. "12.3 KiB").
---@param bytes integer
---@return string
local function human_size(bytes)
  local units = { "B", "KiB", "MiB", "GiB", "TiB" }
  local size = bytes
  local i = 1
  while size >= 1024 and i < #units do
    size = size / 1024
    i = i + 1
  end
  if i == 1 then
    return ("%d %s"):format(size, units[i])
  end
  return ("%.1f %s"):format(size, units[i])
end

---Return file size/mtime/permissions for the current buffer's file, via
---libuv `fs_stat` (cross-platform: works on Windows too, though the
---permission bits there are libuv's synthesized approximation).
---@return boolean ok
---@return string|nil msg
function M.info()
  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end

  local p = buf_path(b)
  if not p then
    return false, "current buffer has no file name"
  end

  local st = uv.fs_stat(p)
  if not st then
    return false, "cannot stat file: " .. p
  end

  local mtime = st.mtime and st.mtime.sec
  local mtime_str = mtime and os.date("%Y-%m-%d %H:%M:%S", mtime) or "unknown"
  local perms = st.mode and ("%o"):format(st.mode % 512) or "unknown"

  local lines = {
    p,
    ("size: %s (%d bytes)"):format(human_size(st.size), st.size),
    ("modified: %s"):format(mtime_str),
    ("permissions: %s"):format(perms),
  }

  return true, table.concat(lines, "\n")
end

-- ─── Path ─────────────────────────────────────────────────────────────────────

---Copy the current buffer's file path to the unnamed + system clipboard
---registers, in the requested `mode`.
---@param mode "abs"|"rel"|"name"|"dir"|nil  Defaults to "abs".
---@return boolean ok
---@return string|nil msg
function M.copy_path(mode)
  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end

  local p = buf_path(b)
  if not p then
    return false, "current buffer has no file name"
  end

  local out
  if mode == "rel" then
    out = fn.fnamemodify(p, ":.")
  elseif mode == "name" then
    out = fn.fnamemodify(p, ":t")
  elseif mode == "dir" then
    out = fn.fnamemodify(p, ":p:h")
  elseif mode == nil or mode == "abs" then
    out = fn.fnamemodify(p, ":p")
  else
    return false, "unknown path mode: " .. tostring(mode)
  end

  fn.setreg('"', out)
  fn.setreg("+", out)

  return true, "copied path (" .. (mode or "abs") .. "): " .. out
end

-- ─── Change directory ──────────────────────────────────────────────────────────

---@internal
---Refresh known file-explorer plugins so they reflect `dir` as the new root.
---All calls are guarded; plugins that are not loaded are silently skipped.
---@param dir string  Absolute directory.
local function refresh_explorers(dir)
  -- nvim-tree: change root then reload to repaint.
  if package.loaded["nvim-tree"] then
    pcall(function()
      local nt = require("nvim-tree.api")
      nt.tree.change_root(dir)
      nt.tree.reload()
    end)
  end

  -- neo-tree: refresh the filesystem source (picks up the new cwd).
  if package.loaded["neo-tree"] then
    pcall(function()
      require("neo-tree.sources.manager").refresh("filesystem")
    end)
  end

  -- netrw: reload any visible netrw listing in place.
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_is_valid(win) then
      local buf = api.nvim_win_get_buf(win)
      if api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "netrw" then
        pcall(api.nvim_win_call, win, function()
          pcall(excmd.with_path, "edit", dir)
        end)
      end
    end
  end
end

---Change the working directory to the directory of the current buffer's file,
---then refresh any open file explorer so it tracks the new root.
---@param opts? { scope?: "lcd"|"cd"|"tcd", refresh?: boolean }
---@return boolean ok
---@return string|nil msg
function M.cd_here(opts)
  opts = opts or {}
  local b = cur_buf()
  if not b then
    return false, "no valid buffer"
  end

  local p = buf_path(b)
  if not p then
    return false, "current buffer has no file name"
  end

  local dir = fn.fnamemodify(p, ":p:h")
  if dir == "" or fn.isdirectory(dir) ~= 1 then
    return false, "cannot resolve buffer directory"
  end

  local scope = opts.scope
  local cmd = (scope == "cd" or scope == "tcd") and scope or "lcd"
  local ok, err = pcall(excmd.cd, cmd, dir)
  if not ok then
    return false, "cd failed: " .. tostring(err)
  end

  if opts.refresh ~= false then
    refresh_explorers(dir)
  end

  return true, "cwd → " .. dir
end

return M
