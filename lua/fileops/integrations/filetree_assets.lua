---@module 'fileops.integrations.filetree_assets'
---@brief Cascade-delete-assets — soft integration with filetree.nvim's refs engine.
---@description
--- fileops.nvim has no reference-tracking of its own — that is filetree.nvim's
--- domain (`filetree.refs`, docs in that repo's
--- `docs/ROADMAP/IDEAS/Cascade_Delete_Assets.md`). This module is the seam
--- `:File delete` uses to ask, IF filetree.nvim happens to be installed and
--- its own `refs.outgoing_assets` feature is turned on, whether the file
--- about to be deleted links to now-orphaned assets (screenshots etc. under
--- a configured root) and offer to cascade-delete those too.
---
--- A no-op in every other case: filetree.nvim absent, or present but its
--- feature left at the upstream default (off). This module adds no config of
--- its own — filetree.nvim's own `refs.outgoing_assets.enabled`/`on_delete`
--- switch is the only thing that turns any of this on, exactly as it already
--- governs the same check from filetree's own `d`/trash keymap.
---
--- Which asset is safe to offer is the engine's call. This module adds one rule
--- of its own: what is no longer what was offered is left in place, because the
--- question can stay open for any length of time.

local notify = require("fileops.util.notify")

local M = {}

local uv = vim.uv or vim.loop

---How long the assets question takes no answer after it opens (ui.kit's `hotkey_grace_ms`: the letter
---and digit keys, with a current lib.nvim also <CR> and a click).
local HOTKEY_GRACE_MS = 500

---@internal
---filetree.nvim's refs engine, or nil when the plugin isn't installed, not
---yet loaded, or too old to have the `outgoing_assets` API this integration
---calls (checking `require` alone isn't enough: an older filetree.nvim
---resolves fine but has neither function, which would otherwise turn every
---`:File delete` into an uncaught error instead of the documented no-op).
---Deliberately checks only these two functions, not filetree.refs' full
---shape: this integration is a soft dependency on purpose (see the module
---header), and depending on any more of filetree.nvim's internals than the
---two entry points it actually calls would recreate the lockstep-versioning
---problem the presence check exists to avoid. What newer versions add under
---`refs.assets` (`report_kept`, `unchanged`) is used where it is, never required.
---Resolved at call time, not module load time, so this file never errors on
---a machine without filetree.nvim and always reflects whatever is currently
---on `package.loaded`.
---@return table|nil
local function refs()
  local ok, mod = pcall(require, "filetree.refs")
  if
    not ok
    or type(mod.outgoing_assets_mode) ~= "function"
    or type(mod.outgoing_assets) ~= "function"
  then
    return nil
  end
  return mod
end

---@internal
---Basenames of `assets`, for a notify line — full paths would be noise once
---there is more than one (same convention as filetree's own trash dialog).
---@param assets FiletreeAssetCandidate[]
---@return string[]
local function basenames(assets)
  local out = {}
  for _, c in ipairs(assets) do
    out[#out + 1] = vim.fn.fnamemodify(c.resolved, ":t")
  end
  return out
end

---@internal
---The engine's `refs.assets.<name>`, nil on a filetree.nvim without it.
---@param engine table
---@param name string
---@return function|nil
local function assets_api(engine, name)
  local fn = type(engine.assets) == "table" and engine.assets[name]
  return type(fn) == "function" and fn or nil
end

---@internal
---What lies at `path` and where it leads, nil when it cannot be looked at.
---`lstat`, so a symlink answers for itself; `realpath`, so that a folder on the
---way turned into a link shows too. With the change time: another file that was
---moved to the path can agree in everything else, as the file number is often
---rounded (Windows) and files made right after each other share their times.
---@param path string
---@return table|nil
local function identity(path)
  local stat = uv.fs_lstat(path)
  local real = stat and uv.fs_realpath(path)
  if not stat or not real then
    return nil
  end
  return {
    type = stat.type,
    dev = stat.dev,
    ino = stat.ino,
    size = stat.size,
    mtime = stat.mtime,
    ctime = stat.ctime,
    birthtime = stat.birthtime,
    real = real,
  }
end

---@internal
---The question "is this still the asset that was offered?", to be asked right
---before it is deleted. The engine's own `assets.unchanged` reaches back to
---before its reference search; a filetree.nvim without it gets the same
---comparison from the moment its candidates arrive, before anything is asked.
---@param engine table
---@param c FiletreeAssetCandidate
---@return fun(): boolean, string?
local function watch(engine, c)
  local unchanged = assets_api(engine, "unchanged")
  if unchanged then
    return function()
      return unchanged(c)
    end
  end
  local before = identity(c.resolved)
  return function()
    local now = identity(c.resolved)
    if not before or not now then
      return false, "it cannot be looked at"
    end
    if not vim.deep_equal(now, before) then
      return false, "it changed after it was checked"
    end
    return true
  end
end

---Ask (or not, per filetree's own config) whether to cascade-delete assets
---`path` links to. Must be called BEFORE `path` itself is deleted — the file
---has to still exist for the scan to read its links (same
---prefetch-before-mutation discipline filetree's own refs engine uses).
---
---`cb` receives the list of assets to actually delete afterward: nil when
---there is nothing to do (no path, no filetree.nvim, the feature is off,
---nothing qualified, or the user declined), never an empty non-nil table.
---@param path string|nil
---@param cb fun(approved: FiletreeAssetCandidate[]|nil)
function M.confirm(path, cb)
  local engine = refs()
  if not path or not engine or engine.outgoing_assets_mode() == "off" then
    return cb(nil)
  end

  engine.outgoing_assets(path, nil, function(candidates)
    local deletable, kept = {}, {}
    for _, c in ipairs(candidates) do
      if c.is_asset then
        if c.still_referenced or c.keep_reason then
          kept[#kept + 1] = c
        else
          c.fileops_unchanged = watch(engine, c)
          deletable[#deletable + 1] = c
        end
      end
    end

    -- An asset that qualifies but is still linked from some OTHER surviving
    -- file is never offered — but shown, not silently skipped. An engine with
    -- `report_kept` has said so by now, with the true reason (it also keeps
    -- what it merely cannot rule out); a second line here would repeat it, and
    -- wrongly. Without it, "still referenced" is all a kept asset can mean.
    if #kept > 0 and not assets_api(engine, "report_kept") then
      notify.info(
        string.format(
          "%d asset(s) still referenced elsewhere, left alone: %s",
          #kept,
          table.concat(basenames(kept), ", ")
        )
      )
    end

    if #deletable == 0 then
      return cb(nil)
    end

    if engine.outgoing_assets_mode() == "auto" then
      notify.info(
        string.format(
          "%d orphaned asset(s) will also be deleted: %s",
          #deletable,
          table.concat(basenames(deletable), ", ")
        )
      )
      return cb(deletable)
    end

    -- It opens when the reference search is done, under hands that may be typing
    -- for the editor: neither a <CR> nor a quickly typed `d` may delete anything.
    require("ui.kit").confirm({
      question = string.format(
        "[fileops] Also delete %d orphaned asset(s)? %s",
        #deletable,
        table.concat(basenames(deletable), ", ")
      ),
      choices = { "Delete assets", "Keep assets" },
      default = "Keep assets",
      hotkey_grace_ms = HOTKEY_GRACE_MS,
      on_answer = function(choice)
        cb(choice == "Delete assets" and deletable or nil)
      end,
    })
  end)
end

---@internal
---Whether `c` may still be deleted. Anything but a clear yes keeps it: an asset
---that `M.confirm` never looked at, and a check that itself fails.
---@param c FiletreeAssetCandidate
---@return boolean same, string why
local function still_same(c)
  if not c.fileops_unchanged then
    return false, "it was never looked at"
  end
  local called, same, why = pcall(c.fileops_unchanged)
  if not called then
    return false, "it could not be checked (" .. tostring(same) .. ")"
  end
  return same == true, why or "it could not be checked"
end

---Delete every approved asset from disk, via the same trash/permanent +
---git-awareness policy as the primary file (`fileops.ops.file.delete_paths_async`),
---reporting one summary line rather than one notify per file. What could not be
---deleted is named with its reason in one warning. Each asset is looked at again
---right before it goes: one that was rewritten, replaced or turned into a link
---since it was offered is left in place and named.
---@param assets FiletreeAssetCandidate[]  As `M.confirm` handed them out; any other is left in place.
---@param opts table  The same opts `:File delete` built for the primary file.
function M.delete(assets, opts)
  local file = require("fileops.ops.file")
  local paths, by_path = {}, {}
  for i, c in ipairs(assets) do
    paths[i], by_path[c.resolved] = c.resolved, c
  end
  local looked_at = vim.tbl_extend("force", opts or {}, {
    keep = function(path)
      local same, why = still_same(by_path[path])
      if not same then
        notify.warn(string.format("asset left in place, %s: %s", why, path))
      end
      return not same
    end,
  })
  local done = notify.when_slow(string.format("still deleting %d asset(s) …", #assets))
  -- in the background: the trash program of Windows takes half a second and more
  file.delete_paths_async(paths, looked_at, function(results)
    done()
    local ok_count, failed = 0, {}
    for i, result in ipairs(results) do
      if result.ok then
        ok_count = ok_count + 1
      elseif not result.kept then
        failed[#failed + 1] = basenames({ assets[i] })[1] .. ": " .. tostring(result.msg)
      end
    end
    notify.info(string.format("cascade-deleted %d/%d asset(s)", ok_count, #assets))
    if #failed > 0 then
      notify.warn("not deleted:\n" .. table.concat(failed, "\n"))
    end
  end)
end

return M
