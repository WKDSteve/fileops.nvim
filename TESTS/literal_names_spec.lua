-- TESTS/literal_names_spec.lua — a file or folder really called `$NAME`, while the environment has a
-- variable of that name: every operation acts on that file, never on the one the variable spells. What
-- the user types is expanded, exactly once.

local VAR = "FILEOPS_SPEC_LITERAL"
local VAR2 = "FILEOPS_SPEC_LITERAL2"

local function spec(H)
  local eq, ok = H.eq, H.ok
  local fn = vim.fn
  local lit = "$" .. VAR
  vim.env[VAR] = "val"

  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then
      return nil
    end
    local s = fd:read("*a")
    fd:close()
    -- Windows writes dos line ends
    return (s:gsub("\r\n", "\n"))
  end

  ---Open `path` as it is: `:edit` would expand it on Windows.
  local function open(path)
    local b = fn.bufadd(path)
    fn.bufload(b)
    vim.bo[b].buflisted = true
    vim.api.nvim_set_current_buf(b)
    return b
  end

  -- ── bulk rename ──────────────────────────────────────────────────────────
  do
    local bulk = require("fileops.ops.bulk")
    local dir = H.tmpdir()
    H.write_file(dir .. lit .. ".md", "literal")
    H.write_file(dir .. "val.md", "other")
    local plan = bulk.plan(dir, "^%$" .. VAR, "val")
    eq(#plan, 1, "bulk: the one file is planned")
    eq(
      bulk.analyze(plan).status[1],
      "exists",
      "bulk: the destination is another file, and is there"
    )
    local renamed, err = bulk.execute(plan, { refresh_explorers = false })
    eq(renamed, 0, "bulk: nothing is renamed onto it without !")
    ok(
      tostring(err):find("already exists", 1, true) ~= nil,
      "bulk: …and says why: " .. tostring(err)
    )
    eq(read(dir .. "val.md"), "other", "bulk: the other file keeps its content")
    eq(read(dir .. lit .. ".md"), "literal", "bulk: and the file its name")

    -- the folder itself carries the name
    H.write_file(dir .. lit .. "/a_1.txt", "literal")
    H.write_file(dir .. "val/a_1.txt", "other")
    H.write_file(dir .. "val/a_2.txt", "other")
    plan = bulk.plan(dir .. lit, "^a_", "b_")
    eq(#plan, 1, "bulk: the folder's own files are listed, not those of val/")
    -- an open buffer in each: only the one of the renamed file follows
    local theirs, mine = open(dir .. "val/a_1.txt"), open(dir .. lit .. "/a_1.txt")
    renamed = bulk.execute(plan, { refresh_explorers = false })
    eq(renamed, 1, "bulk: the file in the folder is renamed")
    eq(read(dir .. lit .. "/b_1.txt"), "literal", "bulk: …there")
    eq(read(dir .. "val/a_1.txt"), "other", "bulk: val/ is untouched")
    eq(fn.fnamemodify(vim.api.nvim_buf_get_name(mine), ":t"), "b_1.txt", "bulk: its buffer follows")
    eq(
      fn.fnamemodify(vim.api.nvim_buf_get_name(theirs), ":t"),
      "a_1.txt",
      "bulk: the buffer of val/ does not"
    )

    -- Whether the folder folds case is asked of the file itself: here `val.md` and `VAL.MD` are one
    -- file (a hard link) and `$NAME.md` is not. Not possible where the folder does fold case.
    if (vim.uv or vim.loop).fs_link(dir .. "val.md", dir .. "VAL.MD") then
      local asked = bulk.analyze({ { old = dir .. lit .. ".md", new = dir .. "x.md" } })
      eq(asked.case_insensitive, false, "bulk: case folding is probed on the renamed file")
    end
  end

  -- ── save under: the picked folder is a real one ──────────────────────────
  do
    local sp = require("fileops.features.save_prompt")
    local dir = H.tmpdir()
    for _, d in ipairs({ lit, "val", lit .. "/" .. lit, lit .. "/val" }) do
      fn.mkdir(dir .. d, "p")
    end
    vim.env[VAR2] = dir .. "val"
    -- not nvim_set_current_dir, which expands
    assert((vim.uv or vim.loop).chdir(dir .. lit))

    local inputs, pick, default
    sp._kit = {
      input = function(o)
        default = o.default
        local answer = table.remove(inputs, 1)
        o.on_submit(type(answer) == "function" and answer(o.default) or answer)
      end,
      select = function(o)
        for _, item in ipairs(o.items) do
          if o.format_item(item):find(pick, 1, true) == 1 then
            return o.on_select(item)
          end
        end
      end,
      confirm = function(o)
        o.on_answer("Cancel")
      end,
    }
    sp._list_dirs = function(root, cb)
      cb({ root .. "/" .. lit })
    end
    ---@param text string
    ---@param folder string  Start of the label to pick.
    ---@param ... string|function  The answers of the inputs.
    local function save(text, folder, ...)
      inputs, pick = { ... }, folder
      vim.cmd("enew")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
      local saved
      H.notifications(function()
        sp.run(0, function(s)
          saved = s
        end)
      end)
      vim.bo.modified = false
      return saved
    end

    eq(save("one", "./", "a.md"), true, "save: into the cwd")
    eq(read(dir .. lit .. "/a.md"), "one\n", "save: …the one that is called $NAME")
    eq(read(dir .. "val/a.md"), nil, "save: …and not the one the variable spells")

    eq(save("two", lit .. "/", "b.md"), true, "save: into a listed folder")
    eq(read(dir .. lit .. "/" .. lit .. "/b.md"), "two\n", "save: …called $NAME")
    eq(read(dir .. lit .. "/val/b.md"), nil, "save: …and not its namesake")

    local function accept(prefilled)
      return prefilled
    end
    eq(save("three", "Enter path", "c.md", accept), true, "save: the prefilled path as it stands")
    eq(
      read(dir .. lit .. "/c.md"),
      "three\n",
      "save: …is the folder it shows: " .. tostring(default)
    )
    eq(read(dir .. "val/c.md"), nil, "save: …only that")

    -- the same with a file open further up: the cwd is the deeper of the two known folders
    local ops = require("fileops.ops.file")
    H.write_file(dir .. "up.md", "up")
    open(dir .. "up.md")
    eq(
      vim.fs.normalize(ops.resolve(dir .. lit .. "/x.md"), { expand_env = false }),
      vim.fs.normalize(dir .. lit .. "/x.md", { expand_env = false }),
      "save: the cwd counts as well"
    )

    -- what is typed is expanded
    eq(save("four", "./", lit .. ".md"), true, "save: a typed $NAME as the file name")
    eq(read(dir .. lit .. "/val.md"), "four\n", "save: …is expanded, in the real folder")
    eq(save("five", "", "$" .. VAR2 .. "/d.md"), true, "save: a typed path starting with $NAME")
    eq(read(dir .. "val/d.md"), "five\n", "save: …is expanded")
    sp._kit, sp._list_dirs = nil, nil
  end

  -- ── typed paths are expanded, and exactly once ───────────────────────────
  do
    local dir = H.tmpdir()
    assert((vim.uv or vim.loop).chdir(dir))
    fn.mkdir(dir .. lit, "p")
    fn.mkdir(dir .. "val", "p")
    H.write_file(dir .. "src.txt", "src")
    require("fileops.bindings.usrcmds").register()
    -- the value holds a $NAME itself: once expanded it is a real folder's name
    vim.env[VAR2] = dir .. lit
    local typed = "$" .. VAR2 .. "/"
    ---@param cmd string
    ---@param into string
    ---@param msg string
    local function lands(cmd, into, msg)
      if vim.api.nvim_buf_get_name(0) ~= dir .. "src.txt" then
        open(dir .. "src.txt")
      end
      H.notifications(function()
        vim.cmd("File " .. cmd)
      end)
      ok(read(dir .. into) ~= nil, msg .. ": " .. cmd)
      vim.bo.modified = false
    end
    lands("touch " .. typed .. "t.txt", lit .. "/t.txt", "once")
    lands("writeto " .. typed .. "w.txt", lit .. "/w.txt", "once")
    lands("saveas " .. typed .. "s.txt", lit .. "/s.txt", "once")
    lands("write " .. typed .. "n.txt", lit .. "/n.txt", "once")
    H.write_file(dir .. "src.txt", "src")
    lands("copy " .. typed .. "c1.txt", lit .. "/c1.txt", "once")
    lands("copy % " .. typed .. "c2.txt", lit .. "/c2.txt", "once, after %")
    lands("duplicate % " .. typed .. "d.txt", lit .. "/d.txt", "once, after %")
    lands("move % " .. typed .. "m.txt", lit .. "/m.txt", "once, after %")
    H.write_file(dir .. "src.txt", "src")
    lands("rename % " .. typed .. "r.txt", lit .. "/r.txt", "once, after %")
    eq(#fn.readdir(dir .. "val"), 0, "nothing landed where a second expansion leads")

    H.write_file(dir .. "src.txt", "src")
    lands("copy $" .. VAR .. "/typed.txt", "val/typed.txt", "a typed $NAME is still expanded")
    lands("touch $" .. VAR .. "/typed2.txt", "val/typed2.txt", "a typed $NAME is still expanded")

    -- ~ in an argument that goes to no op of ops/file.lua
    local asked
    local restore = H.stub("lib.nvim.cross.fs.lock", {
      report = function(path)
        asked = path
      end,
    })
    vim.cmd("File lockinfo ~/x.txt")
    restore()
    ok(asked and asked:sub(1, 1) ~= "~", "lockinfo expands ~: " .. tostring(asked))

    -- completion spells out the current file's folder: that is a real one
    H.write_file(dir .. lit .. "/sibling.txt", "literal")
    H.write_file(dir .. "val/stranger.txt", "other")
    open(dir .. lit .. "/sibling.txt")
    local complete =
      require("lib.nvim.bindings.usercmd.composer.argtypes").get("FILEOPS_PATH").complete
    eq(#complete("strang"), 0, "completion lists the file's folder, not the one it spells")
    local offered = complete("sib")[1]
    ok(offered ~= nil, "…and what is in it")
    H.notifications(function()
      vim.cmd("File copy " .. (offered or "x") .. ".bak")
    end)
    eq(read(dir .. lit .. "/sibling.txt.bak"), "literal", "a completed path stays in that folder")
    eq(read(dir .. "val/sibling.txt.bak"), nil, "…and does not go to the other")

    -- the same further down, and for a path spelled from the root or from ~
    H.write_file(dir .. "sub/" .. lit .. "/deep.txt", "literal")
    H.write_file(dir .. "sub/val/deep.txt", "other")
    H.write_file(dir .. "far/" .. lit .. "/" .. lit .. ".txt", "literal")
    H.write_file(dir .. "far/val/val.txt", "other")
    H.write_file(dir .. "near/here.txt", "here")
    open(dir .. "src.txt")
    offered = complete("sub/" .. lit .. "/dee")[1]
    H.notifications(function()
      vim.cmd("File touch " .. (offered or "x") .. ".new")
    end)
    ok(read(dir .. "sub/" .. lit .. "/deep.txt.new"), "a completed subfolder is the real one")
    eq(read(dir .. "sub/val/deep.txt.new"), nil, "…and not the one it spells")

    local ops = require("fileops.ops.file")
    local function resolved(path)
      return vim.fs.normalize(ops.resolve(path) or "", { expand_env = false })
    end
    local at = vim.fs.normalize(dir, { expand_env = false })
    open(dir .. "near/here.txt")
    assert((vim.uv or vim.loop).chdir(dir .. "near"))
    local uv = vim.uv or vim.loop
    local homedir = uv.os_homedir
    uv.os_homedir = function()
      return at
    end
    local typed_home =
      { resolved("~/far/" .. lit .. "/n.txt"), resolved("~/new/" .. lit .. ".txt") }
    uv.os_homedir = homedir
    local far = at .. "/far/" .. lit
    eq(resolved(far .. "/n.txt"), far .. "/n.txt", "absolute: an existing $NAME folder")
    eq(resolved(far .. "/" .. lit .. ".txt"), far .. "/" .. lit .. ".txt", "absolute: …and file")
    eq(typed_home[1], far .. "/n.txt", "from ~: an existing $NAME folder")
    eq(typed_home[2], at .. "/new/val.txt", "from ~: what does not exist is expanded")
    eq(
      resolved(far .. "/new/" .. lit .. ".txt"),
      far .. "/new/val.txt",
      "absolute: what does not exist is expanded behind it"
    )

    restore = H.stub("lib.nvim.cross.fs.lock", {
      report = function(path)
        asked = path
      end,
    })
    vim.cmd("File lockinfo " .. far .. "/" .. lit .. ".txt")
    restore()
    eq(
      vim.fs.normalize(asked, { expand_env = false }),
      far .. "/" .. lit .. ".txt",
      "lockinfo: asks about that very file"
    )
    assert(uv.chdir(dir))

    -- the rename prompt is filled with the file's name: sent back as it is, it is that name
    H.write_file(dir .. lit .. ".md", "literal")
    open(dir .. lit .. ".md")
    restore = H.stub("ui.kit", {
      input = function(o)
        o.on_submit(o.default)
      end,
      confirm = function() end,
    })
    H.notifications(function()
      vim.cmd("File rename")
    end)
    restore()
    eq(read(dir .. lit .. ".md"), "literal", "an unchanged rename prompt renames nothing")
    eq(read(dir .. "val.md"), nil, "…and makes no val.md")
  end

  -- ── a buffer in the way of a move is one of that very file ───────────────
  do
    local ops = require("fileops.ops.file")
    local dir = H.tmpdir()
    for _, at in ipairs({ { lit .. ".md", "val.md" }, { lit .. "/x.md", "val/x.md" } }) do
      H.write_file(dir .. at[1], "literal")
      H.write_file(dir .. "src.md", "src")
      local other = open(dir .. at[1])
      open(dir .. "src.md")
      local moved, msg = ops.move(dir .. at[2], { refresh_explorers = false })
      ok(moved, "move: onto a free name: " .. tostring(msg))
      ok(
        vim.api.nvim_buf_is_loaded(other),
        "move: the buffer of another file stays open: " .. at[1]
      )
      eq(read(dir .. at[1]), "literal", "move: …and its file untouched")
    end
  end

  -- ── next / prev ──────────────────────────────────────────────────────────
  do
    local cycle = require("fileops.ops.cycle")
    local dir = H.tmpdir()
    H.write_file(dir .. lit .. "/1.md", "literal")
    H.write_file(dir .. lit .. "/3.md", "literal")
    H.write_file(dir .. "val/2.md", "other")
    for _, root in ipairs({ "buffer_dir", "buffer_dir_recursive" }) do
      open(dir .. lit .. "/1.md")
      cycle.navigate(dir .. lit, "next", { root = root, open_target = "current" })
      eq(fn.expand("%:t"), "3.md", "next: the files of the folder itself, " .. root)
    end

    H.write_file(dir .. lit .. ".md", "literal")
    H.write_file(dir .. "val.md", "other")
    H.write_file(dir .. "zzz.md", "last")
    open(dir .. "val.md")
    cycle.navigate(dir, "next", { root = "buffer_dir", open_target = "current" })
    eq(fn.expand("%:t"), "zzz.md", "next: goes on from the current file, not from its namesake")
  end

  -- ── :File cd ─────────────────────────────────────────────────────────────
  do
    local ops = require("fileops.ops.file")
    local dir = H.tmpdir():gsub("[/\\]$", "")
    H.write_file(dir .. "/" .. lit .. "/f.md", "literal")
    H.write_file(dir .. "/val/f.md", "other")
    H.write_file(dir .. "/home/f.md", "elsewhere")
    local function cwd(...)
      return vim.fs.normalize(fn.getcwd(...), { expand_env = false })
    end
    local base = vim.fs.normalize(dir, { expand_env = false })
    local target = base .. "/" .. lit

    local events, seen = {}, nil
    vim.api.nvim_create_autocmd("DirChanged", {
      callback = function()
        events[#events + 1] = vim.v.event.scope .. " " .. vim.v.event.cwd
        seen = vim.env[VAR]
      end,
    })
    local scope_of = { cd = "global", tcd = "tabpage", lcd = "window" }
    for _, cmd in ipairs({ "cd", "tcd", "lcd" }) do
      assert((vim.uv or vim.loop).chdir(dir .. "/home"))
      vim.cmd("cd .")
      vim.cmd(cmd == "tcd" and "tabnew" or "new")
      open(dir .. "/" .. lit .. "/f.md")
      events = {}
      local done, msg = ops.cd_here({ scope = cmd, refresh = false })
      ok(done, cmd .. ": " .. tostring(msg))
      eq(cwd(), target, cmd .. ": into the folder itself, not the one the variable spells")
      eq(#events, 1, cmd .. ": DirChanged fires once")
      eq(
        vim.fs.normalize(events[1] or "", { expand_env = false }),
        scope_of[cmd] .. " " .. target,
        cmd .. ": …with the scope and the folder"
      )
      eq(seen, "val", cmd .. ": …and the handler sees the variable as it is")
      if cmd ~= "cd" then
        vim.cmd(cmd == "tcd" and "tabprevious" or "wincmd p")
        eq(cwd(), base .. "/home", cmd .. ": the others keep their directory")
        vim.cmd(cmd == "tcd" and "tabnext" or "wincmd p")
        eq(cwd(), target, cmd .. ": and it is still there on the way back")
      end
      vim.cmd(cmd == "tcd" and "tabclose" or "close")
    end

    -- blanks and several variables on the way; a DirChanged handler that throws
    vim.env[VAR2] = "val2"
    local deep = ("%s/a b $%s/$%s %% $%s"):format(dir, VAR, VAR2, VAR)
    H.write_file(deep .. "/f.md", "literal")
    for _, cmd in ipairs({ "cd", "tcd", "lcd" }) do
      for _, throws in ipairs({ false, true }) do
        vim.cmd("cd " .. fn.fnameescape(dir .. "/home"))
        vim.cmd(cmd == "tcd" and "tabnew" or "new")
        open(deep .. "/f.md")
        local handler = throws
          and vim.api.nvim_create_autocmd("DirChanged", {
            callback = function()
              error("handler failed")
            end,
          })
        local label = cmd .. (throws and ", a handler throws" or ", blanks and two variables")
        local done, msg = ops.cd_here({ scope = cmd, refresh = false })
        if handler then
          vim.api.nvim_del_autocmd(handler)
          ok(done or tostring(msg):find("handler failed", 1, true), label .. ": " .. tostring(msg))
        else
          ok(done, label .. ": " .. tostring(msg))
        end
        eq(cwd(), vim.fs.normalize(deep, { expand_env = false }), label .. ": that folder")
        eq(vim.env.FILEOPS_NVIM_CD_DIR, nil, label .. ": the helper variable is gone")
        eq(vim.env[VAR] .. vim.env[VAR2], "valval2", label .. ": the others are untouched")
        vim.cmd(cmd == "tcd" and "tabclose" or "close")
      end
    end

    -- the other spelling
    H.write_file(dir .. "/${" .. VAR .. "}/f.md", "literal")
    open(dir .. "/${" .. VAR .. "}/f.md")
    ok((ops.cd_here({ refresh = false })), "cd: into a folder called ${NAME}")
    eq(cwd(), base .. "/${" .. VAR .. "}", "cd: …that one")

    -- the ways in: the command and the key
    require("fileops.config").setup({})
    for _, way in ipairs({ "command", "key" }) do
      vim.cmd("cd " .. fn.fnameescape(dir .. "/home"))
      open(dir .. "/" .. lit .. "/f.md")
      H.notifications(function()
        if way == "command" then
          return vim.cmd("File cd global")
        end
        for _, action in ipairs(require("fileops.bindings.keymaps").setup({ keymaps = {} })) do
          if action.name == "cd" then
            action.rhs()
          end
        end
      end)
      eq(cwd(), target, "cd: by " .. way)
    end

    -- ended up somewhere else: said so, not reported as done
    vim.cmd("cd " .. fn.fnameescape(dir .. "/home"))
    local detour = vim.api.nvim_create_autocmd("DirChanged", {
      once = true,
      callback = function()
        vim.cmd("noautocmd lcd " .. fn.fnameescape(dir .. "/home"))
      end,
    })
    local done, msg = ops.cd_here({ refresh = false })
    pcall(vim.api.nvim_del_autocmd, detour)
    eq(done, false, "cd: another directory in the end is a failure")
    ok(tostring(msg):find("the directory is now", 1, true) ~= nil, "cd: …that names it")
  end
end

return function(H)
  local cwd = (vim.uv or vim.loop).cwd()
  local done, err = pcall(H.run_preserved, spec);
  (vim.uv or vim.loop).chdir(cwd)
  vim.env[VAR] = nil
  vim.env[VAR2] = nil
  if not done then
    error(err, 0)
  end
end
