---@module 'fileops.integrations.menu'
---@brief Context-menu entries for nvzone/menu (soft, opt-in integration).
---@description
--- fileops.nvim does not depend on a menu plugin. It *provides* a list of
--- entries in the shape nvzone/menu expects, built with
--- `ui.contextmenu`'s helpers, and a host — typically the user's own
--- RightMouse dispatcher — composes them into its own menu, e.g.:
--- >
---   local items = require("fileops.integrations.menu").items()
---   -- prepend/append `items` to your own menu table, then menu.open(composed)
--- <
--- Every entry acts on "the current buffer's file" — the same target every
--- `:File <subcommand>` acts on — and each just runs `:File <subcommand>`
--- with no arguments rather than re-deriving the op's options (git-aware
--- flags, retry flags, refresh-explorers, delete confirmation mode, …):
--- the command's own handler (`fileops.bindings.usrcmds`) already builds
--- those correctly from config and prompts for any missing destination via
--- `ui.kit.input`, so re-running that path here keeps this module
--- from drifting out of sync with it. Entries needing a real file (rename,
--- duplicate, delete, copy path, info) are omitted on an unnamed buffer;
--- "Next/Previous file in directory" stay available everywhere `:File
--- next`/`:File prev` already work from.

local contextmenu = require("ui.contextmenu")
local nerd = require("lib.nvim.ui.nerd_font")

local M = {}

---@internal
--- One glyph per entry, drawn in the renderer's icon column (`opts.icon`), never in the
--- label: a label that starts with spaces or a glyph indents its row past every other one.
--- ASCII fallback without a declared Nerd Font.
---@type table<string, string>
local ICON = {
  rename = nerd.glyph("F03EB", "r"), -- pencil
  duplicate = nerd.glyph("F018F", "c"), -- content-copy
  delete = nerd.glyph("F01B4", "d"), -- trash-can
  path = nerd.glyph("F018F", "p"), -- content-copy
  info = nerd.glyph("F02FC", "i"), -- information-outline
  next = nerd.glyph("F0054", ">"), -- arrow-right
  prev = nerd.glyph("F004D", "<"), -- arrow-left
  file = nerd.glyph("F0214", "f"), -- file-outline
}

---@internal
---@param bufnr integer
---@return boolean
local function has_file(bufnr)
  return vim.api.nvim_buf_get_name(bufnr) ~= ""
end

---Whether a host that asks first (ui.nvim's `ui.menu`) may show this plugin's
---fly-out: `integrations.ui_menu` is not false. `items()`/`submenu()` are not
---affected, so other hosts keep working.
---@return boolean
function M.enabled()
  local cfg = require("fileops.config").get()
  return (cfg.integrations or {}).ui_menu ~= false
end

---Build the fileops.nvim menu entries for `bufnr`.
---@param bufnr? integer defaults to the current buffer
---@return Ui.ContextMenu.Item[]
function M.items(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local named = has_file(bufnr)

  local out = {}

  contextmenu.group(
    out,
    contextmenu.entry(named, "Rename file…", function()
      vim.cmd("File rename")
    end, nil, { icon = ICON.rename }),
    contextmenu.entry(named, "Duplicate file…", function()
      vim.cmd("File duplicate")
    end, nil, { icon = ICON.duplicate }),
    contextmenu.entry(named, "Delete file", function()
      vim.cmd("File delete")
    end, nil, { icon = ICON.delete })
  )

  contextmenu.group(
    out,
    contextmenu.entry(named, "Copy path", function()
      vim.cmd("File path")
    end, nil, { icon = ICON.path }),
    contextmenu.entry(named, "Show file info", function()
      vim.cmd("File info")
    end, nil, { icon = ICON.info })
  )

  contextmenu.group(
    out,
    contextmenu.entry(true, "Next file in directory", function()
      vim.cmd("File next")
    end, nil, { icon = ICON.next }),
    contextmenu.entry(true, "Previous file in directory", function()
      vim.cmd("File prev")
    end, nil, { icon = ICON.prev })
  )

  return out
end

--- Convenience: the fileops.nvim entries wrapped as a single nested submenu
--- entry, for hosts that prefer a "File ▸" fly-out instead of inline
--- entries. Returns nil when there is nothing to show.
---@param label? string submenu label (default "File")
---@param bufnr? integer
---@return Ui.ContextMenu.Item|nil
function M.submenu(label, bufnr)
  return contextmenu.submenu(label or "File", M.items(bufnr), { icon = ICON.file })
end

return M
