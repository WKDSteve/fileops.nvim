-- TESTS/moved_buffers_spec.lua — the other buffers of a renamed file, opened through a link to its folder.
--
-- Windows leaves the link in the name of a buffer. Elsewhere Neovim resolves it, unless the link was not there yet when
-- the buffer got its name: so the buffers are made first and the link afterwards, and no name is made up here.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local bulk = require("fileops.ops.bulk")
  local entry_key = require("lib.nvim.fs.entry_key")
  local api, uv = vim.api, vim.uv or vim.loop
  local root, link
  local home = api.nvim_get_current_buf()

  ---The buffers of a case; not all there are, the one the runner started with stays.
  local function wipe()
    api.nvim_set_current_buf(home)
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if buf ~= home then
        pcall(api.nvim_buf_delete, buf, { force = true })
      end
    end
  end

  local function entry(buf)
    return entry_key(api.nvim_buf_get_name(buf))
  end
  local function text(buf)
    return api.nvim_buf_get_lines(buf, 0, -1, false)[1]
  end

  ---`real/a.txt` and `real/b.txt`, and a loaded buffer for each path below the root.
  ---@return integer[]|nil  nil when that cannot be had here
  local function open(tails)
    root = H.tmpdir():gsub("\\", "/")
    link = root .. "link"
    H.write_file(root .. "real/a.txt", "disk\n")
    H.write_file(root .. "real/b.txt", "other\n")
    local bufs = {}
    for i, tail in ipairs(tails) do
      bufs[i] = vim.fn.bufadd(root .. tail)
      vim.bo[bufs[i]].buflisted = true
    end
    if not uv.fs_symlink(root .. "real", link, { dir = true, junction = true }) then
      print("n/a  this system lets the account make no link to a folder")
      return nil
    end
    for _, buf in ipairs(bufs) do
      local loaded, why = pcall(vim.fn.bufload, buf)
      if not loaded then
        -- Neovim 0.13 looks at the links again while it reads
        assert(tostring(why):find("E812", 1, true), why)
        print("n/a  this Neovim loads no buffer that has a link in its name")
        return nil
      end
    end
    if bufs[1] == bufs[2] then
      print("n/a  Neovim made one buffer of the two names")
      return nil
    end
    return bufs
  end
  local function close()
    wipe()
    if not uv.fs_unlink(link) then
      uv.fs_rmdir(link)
    end
  end

  for _, op in ipairs({ "move", "rename" }) do
    for _, dirty in ipairs({ false, true }) do
      local what = ("%s, the other one %s: "):format(op, dirty and "unsaved" or "saved")
      local bufs = open({ "real/a.txt", "link/a.txt" })
      if bufs then
        local new = root .. "real/c.txt"
        api.nvim_set_current_buf(bufs[1])
        if dirty then
          api.nvim_buf_set_lines(bufs[2], 0, -1, false, { "unsaved" })
        end
        local done, msg = file[op](new)
        ok(done, what .. tostring(msg))
        eq(entry(bufs[1]), new, what .. "the current buffer has the new name")
        eq(text(bufs[2]), dirty and "unsaved" or "disk", what .. "no text is lost")
        eq(vim.bo[bufs[2]].modified, dirty, what .. "nor is its state")
        ok(
          entry(bufs[2]) == new
            or msg:find(("buffer %d keeps the old name"):format(bufs[2]), 1, true),
          what .. "it has followed or is named: " .. msg
        )
      end
      close()
    end
  end

  -- in a batch the one with unsaved changes gets the name
  local bufs = open({ "real/a.txt", "link/a.txt" })
  if bufs then
    api.nvim_buf_set_lines(bufs[2], 0, -1, false, { "unsaved" })
    local n, err, notes = bulk.execute(bulk.plan(root .. "real", "^a", "c"), {})
    eq(n, 1, "bulk: " .. tostring(err))
    eq(entry(bufs[2]), root .. "real/c.txt", "bulk: the unsaved one has the new name")
    eq(text(bufs[2]), "unsaved", "bulk: and its text")
    ok(
      entry(bufs[1]) == root .. "real/c.txt"
        or table.concat(notes, "\n"):find(("buffer %d still shows"):format(bufs[1]), 1, true),
      "bulk: the other one has followed or is named"
    )
  end
  close()

  -- a lib.nvim without the module: said, and nothing is touched
  local name = "lib.nvim.fs.moved_buffers"
  local dir = H.tmpdir()
  H.write_file(dir .. "a.txt", "disk\n")
  H.edit(dir .. "a.txt")
  local plan = bulk.plan(dir, "^a", "c")
  local kept = package.loaded[name]
  package.loaded[name] = nil
  package.preload[name] = function()
    error(("module '%s' not found:\n\tno field"):format(name), 0)
  end
  local ran, err = pcall(function()
    for _, op in ipairs({ "move", "rename" }) do
      local done, msg = file[op]("c.txt")
      eq(done, false, op .. ", older lib.nvim: refused")
      ok(msg:find("needs " .. name, 1, true), op .. ", older lib.nvim: " .. msg)
      ok(msg:find("update lib.nvim", 1, true), op .. ", older lib.nvim: what to do: " .. msg)
    end
    local n, msg = bulk.execute(plan, {})
    eq(n, 0, "bulk, older lib.nvim: refused")
    ok(tostring(msg):find("update lib.nvim", 1, true), "bulk, older lib.nvim: " .. tostring(msg))
  end)
  package.preload[name], package.loaded[name] = nil, kept
  ok(ran, tostring(err))
  eq(vim.fn.filereadable(dir .. "a.txt"), 1, "older lib.nvim: the file stays")
  wipe()
end

return function(H)
  H.run_preserved(spec)
end
