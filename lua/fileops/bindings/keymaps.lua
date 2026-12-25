---@module 'fileops.bindings.keymaps'
---The keymap preset, declared as named actions.
---
---Declared through `lib.nvim.bindings.keymap`'s registry, and the config shape
---is preserved exactly: individual keys still live under `keymaps.lhs`, an
---entry set to `false` still drops just that mapping, and the `cycle` /
---`delete` master switches still gate their whole family.
---
---The family switches are applied by turning every key of a switched-off
---family into `false` before handing the table over, rather than by leaving
---those actions undeclared -- `:checkhealth` and generated docs ask what
---EXISTS, and "declared, currently switched off" is a different answer from
---"there is no such action".
---
---A wrong name is now reported instead of silently binding nothing, which for
---a table this size is the difference between a typo costing five seconds and
---costing an afternoon.

local file = require("fileops.ops.file")
local cycle = require("fileops.ops.cycle")
local notify = require("fileops.util.notify")
local config = require("fileops.config")
local origin = require("fileops.util.origin")
local keymap = require("lib.nvim.bindings.keymap")
-- Shared with `:File delete` (bindings/usrcmds.lua): the
-- confirm-on-unsaved-changes step, then delete + cascade-delete-assets
-- (filetree.nvim's refs engine, a no-op when that plugin isn't installed).
local delete_confirm = require("fileops.bindings.delete_confirm")
-- Shared with `:File bulk rename`: preview, dialog, rename.
local bulk_confirm = require("fileops.bindings.bulk_confirm")
-- Shared with `:File cd`: `cd.scope` and `cd.refresh_explorers`.
local cd_here = require("fileops.bindings.cd")

local M = {}

---Last glob used by the filtered cycle keys, so walking a `*.lua` set does
---not mean retyping the glob at every step. Session state, not persisted.
---@type string|nil
local last_pattern = nil

---@internal
---@param direction FileOps.Direction
---@param target FileOps.OpenTarget
---@return fun()
local function cycle_fn(direction, target)
  return function()
    local cfg = config.get()
    local copts =
      vim.tbl_deep_extend("force", vim.deepcopy(cfg.cycle or {}), { open_target = target })
    local dir, err = cycle.get_root_dir(copts)
    if not dir then
      notify.warn(err or "cannot determine root directory")
      return
    end
    notify.report(cycle.navigate(dir, direction, copts, vim.v.count1))
  end
end

---@internal
---The pattern-filtered cycle keys.
---
---`:File next *.lua` was command-only, so the keymaps could only ever walk
---every file. These prompt for the glob once and then navigate with it, which
---is the only shape a bare keypress can take.
---@param direction FileOps.Direction
---@return fun()
local function filtered_fn(direction)
  return function()
    local asked = origin.here()
    require("ui.kit").input({
      title = "cycle to files matching: ",
      default = last_pattern,
      on_submit = function(pattern)
        pattern = vim.trim(pattern or "")
        if pattern == "" then
          return
        end
        last_pattern = pattern
        local cfg = config.get()
        local copts = vim.tbl_deep_extend(
          "force",
          vim.deepcopy(cfg.cycle or {}),
          { open_target = "replace", pattern = pattern }
        )
        local count = vim.v.count1
        if copts.confirm_on_modified and origin.shown(asked) and vim.bo[asked.buf].modified then
          -- the dialog about its unsaved changes belongs to its window
          vim.api.nvim_set_current_win(asked.win)
        end
        notify.report(origin.call(asked, pattern, function(shown)
          if not shown then
            return false, "the window to open a file in no longer shows " .. asked.name
          end
          local dir, err = cycle.get_root_dir(copts)
          if not dir then
            return false, err or "cannot determine root directory"
          end
          return cycle.navigate(dir, direction, copts, count)
        end))
      end,
    })
  end
end

---@internal
---A bulk rename is prompted rather than fixed: it needs a pattern and a
---replacement, and a bare keypress has neither. From there on it is
---`:File bulk rename` without `!`: same preview, same dialog.
---@return nil
local function bulk_rename()
  local kit = require("ui.kit")
  -- the folder of the buffer the key was pressed in, not of the one that is
  -- current when both answers are in
  local dir, dir_err = cycle.get_root_dir({ root = "buffer_dir" })
  if not dir then
    notify.warn(dir_err or "cannot determine directory")
    return
  end
  kit.input({
    title = "bulk rename — pattern: ",
    on_submit = function(pattern)
      pattern = vim.trim(pattern or "")
      if pattern == "" then
        return
      end
      kit.input({
        title = ("bulk rename — replace %q with: "):format(pattern),
        on_submit = function(replacement)
          bulk_confirm.run(pattern, replacement, false, dir)
        end,
      })
    end,
  })
end

---@internal
---Delete the current buffer's file. Shared by the `delete`/`delete_force`
---keymaps via `fileops.bindings.delete_confirm`, the same module
---`:File delete` (bindings/usrcmds.lua) calls -- one place for the
---confirm-on-unsaved-changes step and the cascade-delete-assets sequence,
---instead of each binding surface carrying its own copy.
---
---`delete.mode`/`delete.on_before_delete` are read here, per invocation, the
---same way the other actions in this file read their config -- not captured at
---registration time, so a later `setup()` still applies.
---
---`git_aware`/`retry`/`refresh_explorers` are deliberately not pulled in: the
---keymaps never carried them, and adding them here is a separate decision from
---honouring the delete mode.
---@param opts { force?: boolean }
---@return fun()
local function delete_fn(opts)
  return function()
    local dcfg = config.get().delete or {}
    local dopts = vim.tbl_extend("force", {
      mode = dcfg.mode,
      on_before_delete = dcfg.on_before_delete,
    }, opts)
    delete_confirm.run(dopts)
  end
end

--- Which actions belong to which master switch.
---@type table<string, string[]>
local FAMILIES = {
  cycle = {
    "next_replace",
    "prev_replace",
    "next_current",
    "prev_current",
    "next_background",
    "prev_background",
    "next_vsplit",
    "prev_vsplit",
    "next_filtered",
    "prev_filtered",
  },
  delete = { "delete", "delete_force" },
}

---@internal
---The user's `keymaps.lhs` table with every key of a switched-off family
---forced to `false`.
---
---A copy: writing `false` into the live config would make the switch
---indistinguishable from a per-key opt-out on the next read.
---With `km.enable == false` (`keymaps = false`, REL-20) every action is
---forced to `false`: declared, bound to nothing. The registry's own
---`enable = false` is passed on as well, because that is what keeps it from
---handing the `<leader>n` / `<leader>p` group labels to which-key -- labels
---for keys this plugin no longer owns.
---@param km table
---@param declared string[] every declared action
---@return table
local function resolve_user(km, declared)
  local user = vim.deepcopy(km.lhs or {})
  if km.enable == false then
    for _, name in ipairs(declared) do
      user[name] = false
    end
    user.enable = false
    return user
  end
  for switch, names in pairs(FAMILIES) do
    if km[switch] == false then
      for _, name in ipairs(names) do
        user[name] = false
      end
    end
  end
  return user
end

--- Declare and bind the preset's actions.
---@param cfg FileOps.Config
---@return Lib.Keymap.Registered[]
function M.setup(cfg)
  local km = cfg.keymaps or {}

  ---@type Lib.Keymap.Spec
  local spec = {
    -- Two groups, not one: `<leader>n` and `<leader>p` are "next file" and
    -- "prev file", and labelling them together would say neither.
    which_key = {
      { prefix = "<leader>n", group = "fileops: next file" },
      { prefix = "<leader>p", group = "fileops: prev file" },
    },
    order = {
      "next_replace",
      "prev_replace",
      "next_current",
      "prev_current",
      "next_background",
      "prev_background",
      "next_vsplit",
      "prev_vsplit",
      "next_filtered",
      "prev_filtered",
      "delete",
      "delete_force",
      "path",
      "cd",
      "info",
      "lockinfo",
      "bulk_rename",
    },
    actions = {
      -- replace: navigate away from the current buffer
      next_replace = { rhs = cycle_fn("next", "replace"), desc = "Next file (replace)" },
      prev_replace = { rhs = cycle_fn("prev", "replace"), desc = "Previous file (replace)" },

      -- current: keep the current buffer listed, just edit in place
      next_current = { rhs = cycle_fn("next", "current"), desc = "Next file (stay listed)" },
      prev_current = {
        rhs = cycle_fn("prev", "current"),
        desc = "Previous file (stay listed)",
      },

      -- background: add to the buffer list, do not switch
      next_background = {
        rhs = cycle_fn("next", "background"),
        desc = "Next file (background)",
      },
      prev_background = {
        rhs = cycle_fn("prev", "background"),
        desc = "Previous file (background)",
      },

      next_vsplit = { rhs = cycle_fn("next", "vsplit"), desc = "Next file (vsplit)" },
      prev_vsplit = { rhs = cycle_fn("prev", "vsplit"), desc = "Previous file (vsplit)" },

      next_filtered = { rhs = filtered_fn("next"), desc = "Next file matching a glob" },
      prev_filtered = { rhs = filtered_fn("prev"), desc = "Previous file matching a glob" },

      delete = {
        rhs = delete_fn({}),
        desc = "Delete current file",
      },

      -- `delete` refuses on a modified buffer and points at `:File! delete`.
      -- That is right for the default key, but it left the forced form
      -- reachable only by retyping the command -- so this is the `!` as a key.
      delete_force = {
        rhs = delete_fn({ force = true }),
        desc = "Delete current file (force, discards unsaved changes)",
      },

      path = {
        rhs = function()
          notify.report(file.copy_path())
        end,
        desc = "Copy path to clipboard",
      },

      cd = {
        rhs = function()
          notify.report(cd_here.run())
        end,
        desc = "cd to the current file's directory",
      },

      info = {
        rhs = function()
          notify.report(file.info())
        end,
        desc = "Show file info",
      },

      lockinfo = {
        rhs = function()
          -- Through the public entry point, which supplies the notify-based
          -- callback. `ops.file.diagnose_lock` is asynchronous and takes the
          -- callback as a required first argument -- called bare, as it was
          -- here, it raised instead of reporting anything.
          require("fileops").diagnose_lock()
        end,
        desc = "Diagnose which process locks this file",
      },

      bulk_rename = { rhs = bulk_rename, desc = "Bulk rename in this directory" },
    },
  }

  return keymap.register("fileops", spec, resolve_user(km, spec.order))
end

return M
