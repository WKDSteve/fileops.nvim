-- TESTS/write_after_move_spec.lua — a plain `:w` works after a move and a bulk rename (no E13), and
-- making it work changes no byte of the file.

local function spec(H)
  local eq, ok = H.eq, H.ok
  local file = require("fileops.ops.file")
  local bulk = require("fileops.ops.bulk")
  local api = vim.api
  local dir = H.tmpdir()
  local function bytes(name)
    local fd = assert(io.open(dir .. name, "rb"))
    local s = fd:read("*a")
    fd:close()
    return s
  end
  -- the bytes as given: `H.write_file` ends its lines with CRLF on Windows
  local function put(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  local function write()
    return pcall(function()
      vim.cmd("silent write")
    end)
  end

  put(dir .. "a.txt", "one\n")
  H.edit(dir .. "a.txt")
  ok(file.move("b.txt"), "move")
  api.nvim_buf_set_lines(0, 0, -1, false, { "two" })
  local wrote, err = write()
  ok(wrote, ":w after move: " .. tostring(err))
  eq(bytes("b.txt"), "two\n", "... writes the moved file")

  ok((bulk.execute((bulk.plan(dir, "^b", "c")), {})) == 1, "bulk rename")
  api.nvim_buf_set_lines(0, 0, -1, false, { "three" })
  wrote, err = write()
  ok(wrote, ":w after a bulk rename: " .. tostring(err))
  eq(bytes("c.txt"), "three\n", "... writes the renamed file")

  -- byte order mark, CRLF, a NUL byte, no line end at the end
  local odd = "\239\187\191one\r\nt\0wo\r\nend"
  local fd = assert(io.open(dir .. "odd.txt", "wb"))
  fd:write(odd)
  fd:close()
  H.edit(dir .. "odd.txt")
  ok(file.move("odd2.txt"), "move of a file with odd bytes")
  eq(bytes("odd2.txt"), odd, "... keeps every byte")
  api.nvim_buf_set_lines(0, 0, 1, false, { "ONE" })
  ok(write(), "... and :w works there")

  -- changed by someone else since it was read: their text stays, and E13 warns
  put(dir .. "x.txt", "mine\n")
  H.edit(dir .. "x.txt")
  put(dir .. "x.txt", "theirs\n")
  ok(file.move("y.txt"), "move of a file changed on disk")
  eq(bytes("y.txt"), "theirs\n", "... does not write over the change")
end

return function(H)
  H.run_preserved(spec)
end
