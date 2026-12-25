# Keymaps

How fileops.nvim's keymaps are enabled, disabled and remapped.

For the actual key list — every `lhs`, its config key, and what it does — see
the [bindings cheatsheet](BINDINGS.md#keymaps). That table is maintained in one
place so it cannot drift from this page.

Keymaps are registered only when `setup()` is called, and only for keys whose
`lhs` entry resolves to a string (see [Configuration](configuration.md)).

## Master switches

| Option | Default | Covers |
|---|---|---|
| `keymaps.cycle` | `true` | The eight `<leader>n…` / `<leader>p…` directory-cycling keys |
| `keymaps.enable` | `true` | Everything: `false` (or `keymaps = false`) binds no keymap at all |
| `keymaps.delete` | `true` | `<leader>fD` — delete current file and close its buffer |

All cycle keymaps respect `v:count1`, so `3<leader>nf` jumps three files
forward.

The delete keys use `delete.mode` and `delete.on_before_delete` only: unlike
`:File delete` they ignore `git_aware`, `retry` and `explorer.refresh_on_change`
(open explorers are always refreshed).

Eight further actions have an `lhs` slot but are **unset by default** —
`next_filtered`, `prev_filtered`, `delete_force`, `path`, `cd`, `info`,
`lockinfo`, `bulk_rename`. Making a keymap possible is a different thing from
claiming a key for it, so you have to name the key yourself. They are reachable
as `:File …` subcommands either way.

## Per-key override

`keymaps.lhs.*` overrides individual keys without touching the rest of the
family — `false` disables one, a string remaps it:

```lua
require("fileops").setup({
  keymaps = {
    lhs = {
      next_replace = false,        -- disable just <leader>nf
      delete       = "<leader>X",  -- remap delete to <leader>X
      info         = "<leader>fi", -- bind one of the unset actions
    },
  },
})
```

## Which-key

[which-key.nvim](https://github.com/folke/which-key.nvim) is an optional soft
dependency. When installed, the `<leader>n` and `<leader>p` prefixes get group
labels (see [BINDINGS.md](BINDINGS.md#which-key-groups)); every key also carries
its own `desc` either way. With `keymaps = false` (or `keymaps.enable = false`)
no labels are registered either, so those prefixes stay free for your own
mappings.
