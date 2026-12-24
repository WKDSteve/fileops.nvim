---@module 'fileops.bindings.delete_confirm'
---@brief Shared "unsaved changes -> confirm, then delete" flow.
---@description
--- `:File delete` (bindings/usrcmds.lua) and the `delete`/`delete_force`
--- keymaps (bindings/keymaps.lua) both delete the current buffer's file and
--- both cascade filetree.nvim's orphaned-assets prompt afterwards -- they
--- used to each carry their own copy of that sequence, which is how they
--- drifted: the keymaps' copy kept deleting permanently after the default
--- moved to "trash", and never called `on_before_delete`. One shared
--- `M.run()` instead, so there is exactly one place to fix or extend it.
---
--- The confirm-on-unsaved-changes step exists so a modified buffer without
--- `!` doesn't just refuse and leave the user to retype the command with a
--- flag: `ui.kit.confirm` offers to force-delete right there.

local file = require("fileops.ops.file")
local notify = require("fileops.util.notify")
-- Soft dependency on filetree.nvim's refs engine (cascade-delete-assets):
-- a no-op (immediate cb(nil)) when filetree.nvim isn't installed or the
-- feature is off -- handled inside this module itself, same as every other
-- caller of it.
local filetree_assets = require("fileops.integrations.filetree_assets")

local M = {}

---@internal
---The function that asks whether a file without a trash is to be deleted for good, or nil when nobody
---can be asked: no UI, or a lib.nvim without the dialog. The answer of the trash program comes at a
---moment nobody picked, so the word has to be typed (`dialog.typed`).
---@return (fun(path: string, result: table, answer: fun(yes: boolean)))|nil
local function no_trash_question()
  if #vim.api.nvim_list_uis() == 0 then
    return nil
  end
  local found, dialog = pcall(require, "lib.nvim.ui.dialog")
  if not found or type(dialog.typed) ~= "function" then
    return nil
  end
  return function(path, result, answer)
    local name = vim.fn.fnamemodify(path, ":t"):gsub("%c", "?")
    local why = result.no_trash == "put back" and "There is no trash for %s. It is still in place."
      or "It is not certain that there is a trash for %s. It is still in place."
    dialog.typed(why:format(name) .. "\nDelete it for good?", "delete", answer)
  end
end

---Delete the current buffer's file, via `file.delete_current(dopts)`.
---When the buffer has unsaved changes and `dopts.force` isn't already
---true, asks first instead of letting `delete_current` just refuse --
---confirming retries with `force = true`; declining/leaving it unanswered
---deletes nothing, same as before this existed.
---@param dopts { force?: boolean, mode?: "trash"|"permanent", on_before_delete?: (fun(path: string): boolean|nil), refresh_explorers?: boolean, git_aware?: boolean, git_warn_only?: boolean, git_cmd?: string, retry?: table }
function M.run(dopts)
  -- The buffer this was asked for. Between here and the delete lie a dialog and
  -- the scan for linked assets; deleting "the current buffer's file" at the end
  -- of them deleted whatever file had been switched to meanwhile.
  local buf = vim.api.nvim_get_current_buf()
  local current = file.current_path()
  -- `!` is the form without questions. Not `final_opts.force` below: that is also set by a yes to
  -- "unsaved changes", which says nothing about the trash.
  local on_no_trash = not dopts.force and no_trash_question() or nil
  ---@internal
  ---The delete + cascade-delete-assets sequence, given the final opts
  ---(force resolved, by `!`/`opts.force` or by the confirm below).
  ---@param final_opts table
  local function do_delete(final_opts)
    -- The cascade-delete-assets scan needs the file to still exist, so it
    -- runs BEFORE delete_current -- same prefetch-before-mutation ordering
    -- filetree.nvim's own refs engine uses.
    filetree_assets.confirm(current, function(approved_assets)
      -- Async: a trash delete (the default) waits for the OS trash program,
      -- PowerShell plus `Add-Type` on Windows, which used to freeze the
      -- editor for half a second and more on every delete.
      local function slow()
        return notify.when_slow(
          "still deleting " .. vim.fn.fnamemodify(current or "", ":t") .. " …"
        )
      end
      local done = slow()
      local async_opts = vim.tbl_extend("force", final_opts, {
        bufnr = buf,
        on_no_trash = on_no_trash and function(path, result, answer)
          done()
          on_no_trash(path, result, function(yes)
            done = yes and slow() or done
            answer(yes)
          end)
        end,
      })
      file.delete_current_async(async_opts, function(d_ok, msg, kept)
        done()
        local ok = notify.report(d_ok, msg)
        -- Only cascade once the primary file is actually gone: delete_current
        -- can legitimately fail (unsaved buffer without force, an
        -- on_before_delete veto, a filesystem error), and the assets were
        -- only ever "orphaned" on the assumption that deletion went through.
        -- A buffer kept open because it was edited during the delete can be
        -- written back with `:w`; its assets are not orphaned then.
        if ok and approved_assets and not kept then
          filetree_assets.delete(approved_assets, final_opts)
        end
      end)
    end)
  end

  -- The key pressed again while the first delete still waits for the trash:
  -- answer before any prompt (assets, unsaved changes), which would otherwise
  -- be asked a second time only for delete_current_async to refuse.
  if file.is_deleting(current) then
    notify.report(false, "already being deleted: " .. vim.fn.fnamemodify(current, ":t"))
    return
  end

  if not dopts.force and vim.bo[buf].modified then
    require("ui.kit").confirm({
      question = "Buffer has unsaved changes — delete anyway (force-close)?",
      choices = { "Yes, delete", "Cancel" },
      on_answer = function(choice)
        if choice == "Yes, delete" then
          do_delete(vim.tbl_extend("force", dopts, { force = true }))
        end
      end,
    })
  else
    do_delete(dopts)
  end
end

return M
