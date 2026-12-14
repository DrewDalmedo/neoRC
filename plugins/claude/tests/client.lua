-- lua/neo/plugins/claude/tests/client.lua
-- Lines out of chunks, and the command line.
return function(t)
    local client = require("neo.plugins.claude.client")

    local lines = {}
    local feed = client.splitter(function(line) lines[#lines + 1] = line end)
    -- (a job's data: the first item continues the last chunk's last item)
    feed({ '{"a":', "" })
    t.eq("a line ending a chunk is whole", lines, { '{"a":' })
    lines = {}
    feed({ '{"type":"x', "" }) -- never happens mid-line, but "" ends a line
    lines = {}
    feed({ "one", "tw" })
    feed({ "o", "thr" })
    feed({ "ee\r", "", "" })
    feed({ "" })
    t.eq("lines are joined across chunks, without \\r or blanks", lines, { "one", "two", "three" })

    t.eq("a line decodes", client.decode('{"type":"result","x":null}'), { type = "result" })
    t.eq("a line that isn't JSON is nil", client.decode("Warning: something"), nil)
    t.eq("JSON that isn't an object is nil", client.decode("12"), nil)

    local function tail(argv, n)
        return vim.list_slice(argv, #argv - n + 1)
    end
    local options = { cmd = { "claude" }, args = {} }
    local argv = client.argv(options)
    if vim.fn.has("win32") ~= 1 then
        t.eq("the command comes first", argv[1], "claude")
    end
    t.ok("it runs headless, both ways", vim.tbl_contains(argv, "-p")
        and table.concat(argv, " "):find("--input-format stream-json --output-format stream-json", 1, true))
    t.ok("permission requests come to the client",
        table.concat(argv, " "):find("--permission-prompt-tool stdio", 1, true))
    t.eq("a session id resumes", tail(client.argv(options, { resume = "abc", continue = true }), 2),
        { "--resume", "abc" })
    t.eq("continue, without an id", tail(client.argv(options, { continue = true }), 1), { "--continue" })
    t.eq("model, mode, then your own arguments",
        tail(client.argv({ cmd = { "claude" }, model = "opus", permission_mode = "plan", args = { "--add-dir", "x" } }), 6),
        { "--model", "opus", "--permission-mode", "plan", "--add-dir", "x" })
    t.eq("the session's mode wins over the option's",
        tail(client.argv({ cmd = { "claude" }, permission_mode = "plan", args = {} }, { mode = "acceptEdits" }), 2),
        { "--permission-mode", "acceptEdits" })
    t.eq("cmd isn't changed by building argv", options.cmd, { "claude" })
end
