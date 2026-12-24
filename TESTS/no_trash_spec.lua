-- TESTS/no_trash_spec.lua — a file for which there is no trash (Windows deletes it for good then;
-- lib.nvim keeps it and says so): `:File delete` asks before it deletes for good, everything that
-- cannot ask fails with the reason. The trash and the dialog are stand-ins.

local function spec(H)
  local ok = H.ok
  local function eq(got, want, msg)
    H.eq(vim.inspect(got), vim.inspect(want), msg)
  end
  local dir = H.tmpdir()
  local delete_confirm = require("fileops.bindings.delete_confirm")
  local file = require("fileops.ops.file")
  local NO_TRASH = "the trash program would have deleted it for good"

  local uis = 1
  local real_list_uis = vim.api.nvim_list_uis
  vim.api.nvim_list_uis = function()
    return uis == 1 and { { chan = 1 } } or {}
  end

  local questions, answer = {}, nil
  local dialog = {
    typed = function(question, word, cb)
      questions[#questions + 1] = { question = question, word = word }
      answer = cb
    end,
  }
  local said ---@type table
  local gone_for_good, blocking_calls = {}, 0
  local trash = {
    trash = function(_, cb)
      cb(said.ok, said.err, said)
    end,
    trash_blocking = function()
      blocking_calls = blocking_calls + 1
      return said.ok, said.err, said
    end,
    identity = function(path)
      return "what lies at " .. vim.fs.basename(path)
    end,
    for_good = function(path, why, id, cb)
      gone_for_good[#gone_for_good + 1] = { why, id }
      vim.schedule(function()
        if said.changed then
          return cb({ ok = false, err = "it is not what the question was about any more" })
        end
        vim.fn.delete(path)
        cb({ ok = true })
      end)
    end,
  }
  H.stub("lib.nvim.fs.trash", trash)
  H.stub("lib.nvim.ui.dialog", dialog)
  H.stub("filetree.refs", nil)

  ---`:File delete` of a new file; `reply` is what the question is answered with, nil: not at all.
  local function delete(name, opts, reply, meanwhile)
    local path = dir .. name
    H.write_file(path, "x")
    H.edit(path)
    local buf = vim.api.nvim_get_current_buf()
    questions, answer, gone_for_good = {}, nil, {}
    local seen = H.notifications(function()
      delete_confirm.run(vim.tbl_extend("force", { mode = "trash" }, opts or {}))
      vim.wait(1000, function()
        return answer ~= nil or not file.is_deleting(path)
      end, 5)
      if meanwhile then
        meanwhile(buf)
      end
      if answer and reply ~= nil then
        answer(reply)
        vim.wait(1000, function()
          return not file.is_deleting(path)
        end, 5)
      end
    end)
    return seen, path, buf
  end
  local function there(path)
    return vim.fn.filereadable(path) == 1
  end

  -- ── it asks ──────────────────────────────────────────────────────────────
  said = { ok = false, err = NO_TRASH, no_trash = "put back" }
  local seen, path, buf = delete("yes.txt", nil, true)
  eq(#questions, 1, "one question")
  eq(questions[1].word, "delete", "the word has to be typed")
  ok(questions[1].question:find("no trash for yes.txt", 1, true), "it names the file")
  eq(gone_for_good[1], { "put back", "what lies at yes.txt" }, "only what the question was about")
  ok(not there(path), "yes: the file is gone")
  ok(not vim.api.nvim_buf_is_valid(buf), "yes: its buffer is closed")
  ok(H.notified(seen, "deleted yes.txt"), "yes: 'deleted', not 'trashed': " .. vim.inspect(seen))

  seen, path, buf = delete("no.txt", nil, false)
  ok(there(path) and vim.api.nvim_buf_is_valid(buf), "no: file and buffer stay")
  eq({ #gone_for_good, #seen }, { 0, 0 }, "no: nothing is deleted, nothing to report")
  ok(not file.is_deleting(path), "no: it can be deleted again")

  said.no_trash = "unsure"
  delete("unsure.txt", nil, false)
  ok(questions[1].question:find("not certain", 1, true), "it does not claim what nobody knows")

  said.changed = true
  seen, path = delete("changed.txt", nil, true)
  ok(there(path), "something else lies there by now: it stays")
  ok(
    H.notified(seen, "delete failed: it is not what the question was about"),
    "... with the reason"
  )
  said.changed = nil

  path, buf = select(
    2,
    delete("edited.txt", nil, true, function(b)
      vim.api.nvim_buf_set_lines(b, 0, -1, false, { "typed while the question was open" })
    end)
  )
  ok(not there(path), "edited meanwhile: the file is deleted")
  ok(vim.api.nvim_buf_is_valid(buf), "... but not what was typed")
  vim.api.nvim_buf_delete(buf, { force = true })

  dialog.typed = function()
    error("no dialog")
  end
  seen, path = delete("raises.txt")
  ok(there(path) and not file.is_deleting(path), "a dialog that fails: it stays, and is not locked")
  ok(H.notified(seen, "no dialog"), "... with the reason")
  dialog.typed = function(question, word, cb)
    questions[#questions + 1] = { question = question, word = word }
    answer = cb
  end

  -- "Yes, delete" to the unsaved changes says nothing about the trash
  local restore_kit = H.stub("ui.kit", {
    confirm = function(o)
      o.on_answer("Yes, delete")
    end,
  })
  H.write_file(dir .. "unsaved.txt", "x")
  H.edit(dir .. "unsaved.txt")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
  questions, answer = {}, nil
  delete_confirm.run({ mode = "trash" })
  vim.wait(1000, function()
    return answer ~= nil
  end, 5)
  eq(#questions, 1, "unsaved changes: still asked about the trash")
  answer(false)
  vim.api.nvim_buf_delete(0, { force = true })
  restore_kit()

  -- ── it takes long ────────────────────────────────────────────────────────
  local notify = require("fileops.util.notify")
  local real_ms = notify.SLOW_MS
  notify.SLOW_MS = 20
  local real_trash = trash.trash
  trash.trash = function(_, cb)
    vim.defer_fn(function()
      cb(said.ok, said.err, said)
    end, 200)
  end
  seen = delete("slow.txt", nil, false, function()
    vim.wait(100) -- a question is open: nothing runs
  end)
  local still = vim.tbl_filter(function(n)
    return n.msg:find("still deleting slow.txt", 1, true) ~= nil
  end, seen)
  eq(#still, 1, "it says once that it still runs: " .. vim.inspect(seen))
  trash.trash = real_trash
  seen = delete("quick.txt", nil, false, function()
    vim.wait(100)
  end)
  eq(#seen, 0, "a quick one, the question is open for long: no message")
  notify.SLOW_MS = real_ms

  -- ── it does not ask, the reason is said ──────────────────────────────────
  local function refused(what, name, opts)
    local got, where = delete(name, opts)
    eq({ #questions, #gone_for_good }, { 0, 0 }, what .. ": no question, nothing deleted")
    ok(there(where), what .. ": the file stays")
    ok(H.notified(got, "trash failed: " .. said.err), what .. ": the reason: " .. vim.inspect(got))
  end
  refused("with !", "bang.txt", { force = true })
  uis = 0
  refused("no UI", "headless.txt")
  uis = 1
  local typed = dialog.typed
  dialog.typed = nil
  refused("a lib.nvim without the dialog", "old_dialog.txt")
  dialog.typed = typed
  local for_good = trash.for_good
  trash.for_good = nil
  refused("a lib.nvim that cannot go on", "old_trash.txt")
  trash.for_good = for_good
  said = { ok = false, err = "in use" }
  refused("another failure", "in_use.txt")

  said = { ok = false, err = NO_TRASH, no_trash = "put back" }
  H.write_file(dir .. "blocking.txt", "x")
  H.edit(dir .. "blocking.txt")
  questions = {}
  local d_ok, msg = file.delete_current({ mode = "trash" })
  eq({ d_ok, #questions, blocking_calls }, { false, 0, 1 }, "blocking: an error, no question")
  ok(msg:find(NO_TRASH, 1, true), "blocking: the reason: " .. msg)

  vim.api.nvim_list_uis = real_list_uis
end

return function(H)
  local real = vim.api.nvim_list_uis
  local ran, err = pcall(H.run_preserved, spec)
  vim.api.nvim_list_uis = real
  if not ran then
    error(err, 0)
  end
end
