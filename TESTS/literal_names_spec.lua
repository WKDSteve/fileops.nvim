-- TESTS/literal_names_spec.lua — a file or folder really called `$NAME`, while the environment has a
-- variable of that name: every operation acts on that file, never on the one the variable spells. What
-- the user types is expanded, exactly once.

local VAR = "FILEOPS_SPEC_LITERAL"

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
    return s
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
end

return function(H)
  local cwd = (vim.uv or vim.loop).cwd()
  local done, err = pcall(H.run_preserved, spec);
  (vim.uv or vim.loop).chdir(cwd)
  vim.env[VAR] = nil
  if not done then
    error(err, 0)
  end
end
