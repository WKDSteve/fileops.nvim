-- TESTS/win_name_spec.lua — file names that mean another file on Windows: `a:b` (a stream of `a`), a dot or blank at
-- the end, the short name (8.3) of a long one.

local function spec(H)
  if not H.is_windows() then
    print("n/a  other systems take these names as they are")
    return
  end
  local eq, ok = H.eq, H.ok
  local file, bulk = require("fileops.ops.file"), require("fileops.ops.bulk")
  local rebuffer = require("fileops.util.rebuffer")
  local api, uv = vim.api, vim.uv

  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then
      return nil
    end
    local text = fd:read("*a")
    fd:close()
    return (text:gsub("\r", ""))
  end
  local function names(dir)
    local out = {}
    for name in vim.fs.dir(dir) do
      out[#out + 1] = name
    end
    table.sort(out)
    return table.concat(out, " ")
  end
  local function set(buf, text)
    api.nvim_buf_set_lines(buf, 0, -1, false, { text })
  end
  -- the temporary folder is in 'backupskip': without a backup Neovim writes there as nowhere else
  local hidden, backupskip = vim.o.hidden, vim.o.backupskip
  vim.o.hidden, vim.o.backupskip = true, ""

  local function body()
    -- names that are none: refused before anything is made, and the buffer keeps its name and its text
    local ops = {
      edit_new = { write = true, bang = true },
      save_as = { bang = true },
      write_to = { bang = true },
      touch = {},
      rename = { bang = true },
      copy = { bang = true },
    }
    for op, opts in pairs(ops) do
      for _, bad in ipairs({ "note:today.md", "what?.md", "NUL" }) do
        local dir = H.tmpdir()
        H.write_file(dir .. "a.txt", "A\n")
        local buf = H.edit(dir .. "a.txt")
        local name = api.nvim_buf_get_name(buf)
        set(buf, "typed")
        local what = op .. " " .. bad
        local done, why = file[op](dir .. bad, vim.deepcopy(opts))
        eq(done, false, what .. " is refused")
        ok(tostring(why):find("not a file name on Windows", 1, true), what .. ": " .. tostring(why))
        eq(names(dir), "a.txt", what .. " leaves nothing behind")
        eq(api.nvim_buf_get_name(buf), name, what .. ": the buffer keeps its name")
        eq(vim.bo[buf].modified, true, what .. ": the text counts as unsaved")
        vim.bo[buf].modified = false
      end
    end

    -- a dot or blank at the end: the file is made without it, and that is what is said and what the buffer is called
    for _, typed in ipairs({ "new.txt.", "new.txt ", "new.txt. ." }) do
      local dir = H.tmpdir()
      H.write_file(dir .. "a.txt", "A\n")
      local buf = H.edit(dir .. "a.txt")
      local done, msg = file.move(dir .. typed, { literal = true })
      eq(done, true, tostring(msg))
      ok(tostring(msg):find("→ new%.txt$"), "the message has the real name: " .. tostring(msg))
      eq(vim.fs.basename(api.nvim_buf_get_name(buf)), "new.txt", "so has the buffer")
      eq(names(dir), "new.txt", "and the folder")
    end

    -- another spelling of a file that is open with unsaved changes
    local dir = H.tmpdir()
    H.write_file(dir .. "LongFileName.txt", "old\n")
    H.write_file(dir .. "a.txt", "A\n")
    local short = uv.fs_stat(dir .. "LONGFI~1.TXT") ~= nil
    local spellings = { "LongFileName.txt.", "LongFileName.txt " }
    if short then
      spellings[3] = "LONGFI~1.TXT"
    end
    set(H.edit(dir .. "LongFileName.txt"), "typed")
    H.edit(dir .. "a.txt")
    for _, typed in ipairs(spellings) do
      for _, op in ipairs({ "rename", "move", "copy", "duplicate" }) do
        local done, why = file[op](dir .. typed, { literal = true, bang = true })
        eq(done, false, op .. "! onto " .. typed)
        ok(tostring(why):find("unsaved changes", 1, true), op .. ": " .. tostring(why))
        eq(read(dir .. "LongFileName.txt"), "old\n", op .. "! leaves the file")
        eq(read(dir .. "a.txt"), "A\n", op .. "! leaves its own")
      end
    end

    -- the bulk rename, too: seen before the dialog, and two spellings of one name are one destination
    dir = H.tmpdir()
    H.write_file(dir .. "a", "old\n")
    H.write_file(dir .. "a.txt", "A\n")
    set(H.edit(dir .. "a"), "typed")
    local plan = bulk.plan(dir, "txt$", "")
    eq(#plan, 1, "one file to rename")
    eq(vim.fs.basename(plan[1].new), "a", "the preview shows the real name")
    eq(bulk.analyze(plan).status[1], "modified", "it is open with unsaved changes")
    eq((bulk.execute(plan, { bang = true })), 0, "nothing is renamed")
    eq(read(dir .. "a"), "old\n", "the file stays")

    dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "A\n")
    H.write_file(dir .. "b.txt", "B\n")
    plan = bulk.plan(dir, "^(.)%.txt$", { a = "x", b = "x." })
    eq(#bulk.analyze(plan).duplicates, 1, "x and x. are one destination")
    eq((bulk.execute(plan, { bang = true })), 0, "nothing is renamed")
    eq(names(dir), "a.txt b.txt", "both files are there")

    -- a delete: a folder can list `a.` beside `a`, and Windows opens `a` for both
    local for_good = { mode = "permanent" }
    for _, name in ipairs({ "a.", "a ", "a. ." }) do
      dir = H.tmpdir()
      H.write_file(dir .. "a", "other\n")
      local exact = "\\\\?\\" .. vim.fs.normalize(dir .. name):gsub("/", "\\")
      local fd = assert(uv.fs_open(exact, "w", 420))
      uv.fs_write(fd, "own\n", 0)
      uv.fs_close(fd)
      local both = names(dir)
      ok(both ~= "a", "the folder lists both: " .. both)
      local said = {}
      said.path = { file.delete_path(dir .. name, for_good) }
      file.delete_path_async(dir .. name, for_good, function(...)
        said.async = { ... }
      end)
      file.delete_paths_async({ dir .. name }, for_good, function(results)
        said.several = { results[1].ok, results[1].msg }
      end)
      H.edit(dir .. name)
      said.current = { file.delete_current(for_good) }
      for how, answer in pairs(said) do
        local what = ("%s of %q"):format(how, name)
        eq(answer[1], false, what .. " is refused")
        ok(tostring(answer[2]):find("another file", 1, true), what .. ": " .. tostring(answer[2]))
      end
      eq(names(dir), both, "nothing is gone")
      eq(read(dir .. "a"), "other\n", "the other file is as it was")

      -- without a file of that very name the buffer can only mean `a`
      uv.fs_unlink(exact)
      eq(names(dir), "a", "only the other one is left")
      eq((file.delete_current(for_good)), true, "it is deleted")
      eq(names(dir), "", "... and gone")
    end
    dir = H.tmpdir()
    vim.fn.mkdir(dir .. "sub")
    ok(not file.delete_path(dir .. "sub./", {}), "a folder, too: nothing goes to the trash")
    ok(
      not file.delete_path(dir .. "sub/...", {}),
      "nor for a name of dots alone, which is the folder itself"
    )
    eq(names(dir), "sub", "it is there")

    if not short then
      print("n/a  this volume makes no short names (8.3)")
      return
    end
    -- moved onto a short name, the buffer gets the long one: under the short one Neovim's `:w` deletes the file
    dir = H.tmpdir()
    H.write_file(dir .. "LongFileName.txt", "old\n")
    H.write_file(dir .. "a.txt", "A\n")
    local buf = H.edit(dir .. "a.txt")
    eq(file.move(dir .. "LONGFI~1.TXT", { literal = true, bang = true }), true, "moved")
    eq(read(dir .. "LongFileName.txt"), "A\n", "the file is there")
    eq(names(dir), "LongFileName.txt", "... under its long name")
    eq(vim.fs.basename(api.nvim_buf_get_name(buf)), "LongFileName.txt", "the buffer has it too")
    set(buf, "more")
    vim.cmd("silent write")
    eq(read(dir .. "LongFileName.txt"), "more\n", "a `:w` keeps the file")

    -- the other way round: the buffer with the unsaved text was opened by the short name
    dir = H.tmpdir()
    H.write_file(dir .. "LongFileName.txt", "old\n")
    H.write_file(dir .. "a.txt", "A\n")
    set(H.edit(dir .. "LONGFI~1.TXT"), "typed")
    H.edit(dir .. "a.txt")
    local done, why = file.move(dir .. "LongFileName.txt", { literal = true, bang = true })
    eq(done, false, "its file is not replaced")
    ok(tostring(why):find("unsaved changes", 1, true), tostring(why))
    plan = bulk.plan(dir, "^a%.txt$", "LongFileName.txt")
    eq(bulk.analyze(plan).status[1], "modified", "the bulk rename sees it, too")

    -- the write that fileops makes itself after a rename, with a name that only looks like a short one
    dir = H.tmpdir()
    H.write_file(dir .. "a.txt", "A\n")
    buf = H.edit(dir .. "a.txt")
    eq(file.move(dir .. "foobar~1.txt", { literal = true, bang = true }), true, "moved")
    eq(read(dir .. "foobar~1.txt"), "A\n", "the file is still there")
    eq(rebuffer.settle(buf), true, "written once more")
    eq(read(dir .. "foobar~1.txt"), "A\n", "... and still there")
    local own = api.nvim_get_option_value("backupcopy", { scope = "local", buf = buf })
    eq(own, "", "the option is as before")
  end

  local passed, err = pcall(body)
  for _, b in ipairs(api.nvim_list_bufs()) do
    vim.bo[b].modified = false
  end
  vim.o.hidden, vim.o.backupskip = hidden, backupskip
  if not passed then
    error(err, 0)
  end
end

return function(H)
  H.run_preserved(spec)
end
