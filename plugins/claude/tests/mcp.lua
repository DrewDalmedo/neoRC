-- lua/neo/plugins/claude/tests/mcp.lua
-- The editor tools: as functions, then through the shim the way Claude
-- Code reaches them, with this test playing the MCP client.
return function(t)
    local here = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
    local shim = vim.fn.fnamemodify(here .. "/../mcp/shim.lua", ":p")

    t.child(function(c)
        local dir = t.dir()
        c.start(dir)
        c.lua([[
            local dir = ...
            _G.mcp = require("neo.plugins.claude.mcp")
            mcp.register("main", { root = dir })
            vim.fn.mkdir(dir .. "/src", "p")
            vim.fn.writefile({ "local function add(a, b)", "    return a + b", "end", "return add(1, 2)" }, dir .. "/src/a.lua")
            vim.fn.writefile({ "x" }, dir .. "/b.lua")
            vim.fn.writefile({ "never opened" }, dir .. "/c.lua")
            vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/b.lua"))
            vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/src/a.lua"))
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            _G.call = function(name, args) return { mcp.call(name, args or {}, "main") } end
        ]], dir)
        local function call(name, args)
            return c.lua("return call(...)", name, args or vim.empty_dict())
        end

        t.eq("buffers: where you are and what's open",
            call("buffers")[1], "Current file: src/a.lua, line 2\nOpen files:\nb.lua\nsrc/a.lua")
        c.keys("Goextra<Esc>")
        c.lua("vim.cmd('Claude open') vim.cmd('stopinsert')")
        t.eq("with unsaved changes marked, and the plugin's own buffers left out",
            call("buffers")[1], "Current file: src/a.lua, line 5\nOpen files:\nb.lua\nsrc/a.lua  (unsaved changes)")

        t.eq("buffer: the text as the buffer has it", call("buffer", { path = "src/a.lua", first = 4 })[1],
            "src/a.lua, lines 4-5 of 5, with unsaved changes\nreturn add(1, 2)\nextra")
        t.eq("by absolute path too", call("buffer", { path = dir .. "/b.lua" })[1], "b.lua, lines 1-1 of 1, same as on disk\nx")
        t.eq("a file that isn't open is left to Read",
            call("buffer", { path = "c.lua" }), { vim.NIL, "c.lua isn't open in Neovim. Read it from disk instead." })
        t.eq("a view isn't a file", call("buffer", { path = "claude://" .. dir })[1], vim.NIL)
        t.eq("lines past the end say so", call("buffer", { path = "b.lua", first = 5 })[2], "no such lines: the buffer has 1")
        t.eq("a missing argument says so", call("buffer")[2], "path is required")

        t.eq("diagnostics: none", call("diagnostics")[1], "No diagnostics in any open file.")
        c.lua([[
            local buf = vim.fn.bufnr(... .. "/src/a.lua")
            vim.diagnostic.set(vim.api.nvim_create_namespace("t"), buf, { { lnum = 1, col = 0, message = "wrong" } })
        ]], dir)
        t.eq("diagnostics: every open file's", call("diagnostics")[1], "src/a.lua:2: error: wrong")
        t.eq("or one file's", { call("diagnostics", { path = "src/a.lua" })[1], call("diagnostics", { path = "b.lua" })[1] },
            { "src/a.lua:2: error: wrong", "No diagnostics." })

        t.eq("quickfix: empty", call("quickfix")[1], "The quickfix list is empty.")
        c.lua("vim.fn.setqflist({}, ' ', { title = 'make', items = { { filename = ... .. '/b.lua', lnum = 1, text = 'oops' } } })", dir)
        t.eq("quickfix: the list", call("quickfix")[1], "The quickfix list (make):\nb.lua:1: oops")

        -- LSP, against a server made of a Lua table.
        t.eq("lsp: no server", call("lsp", { action = "hover", path = "src/a.lua", line = 1, column = 1 })[2],
            "no language server attached to src/a.lua can do hover")
        c.lua([[
            local dir = ...
            local uri = vim.uri_from_fname(dir .. "/src/a.lua")
            _G.seen = {}
            local function server(dispatchers)
                local closing = false
                return {
                    request = function(method, params, callback)
                        seen[#seen + 1] = { method, params.position }
                        local range = { start = { line = 0, character = 15 }, ["end"] = { line = 0, character = 18 } }
                        if method == "initialize" then
                            callback(nil, { capabilities = {
                                definitionProvider = true, referencesProvider = true,
                                hoverProvider = true, documentSymbolProvider = true,
                            } })
                        elseif method == "textDocument/definition" then
                            callback(nil, { uri = uri, range = range })
                        elseif method == "textDocument/references" then
                            callback(nil, {
                                { uri = uri, range = range },
                                { uri = vim.uri_from_fname(dir .. "/c.lua"), range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 1 } } },
                            })
                        elseif method == "textDocument/hover" then
                            callback(nil, { contents = { kind = "markdown", value = "function add(a, b)" } })
                        elseif method == "textDocument/documentSymbol" then
                            callback(nil, { { name = "add", kind = 12, range = range, selectionRange = range,
                                children = { { name = "a", kind = 13, range = range, selectionRange = range } } } })
                        elseif method == "shutdown" then
                            callback(nil, nil)
                        end
                        return true, #seen
                    end,
                    notify = function(method) if method == "exit" then closing = true end return true end,
                    is_closing = function() return closing end,
                    terminate = function() closing = true end,
                }
            end
            local buf = vim.fn.bufnr(dir .. "/src/a.lua")
            _G.client = vim.lsp.start({ name = "fake", cmd = server, root_dir = dir }, { bufnr = buf })
            vim.wait(2000, function()
                local c = vim.lsp.get_client_by_id(client)
                return c and c.initialized
            end, 10)
        ]], dir)
        t.eq("lsp: definition, as path:line: text", call("lsp", { action = "definition", path = "src/a.lua", line = 4, column = 8 })[1],
            "src/a.lua:1: local function add(a, b)")
        t.eq("the position is sent from zero", c.lua("return seen[#seen]"),
            { "textDocument/definition", { line = 3, character = 7 } })
        t.eq("lsp: references, from files that aren't open too", call("lsp", { action = "references", path = "src/a.lua", line = 1, column = 16 })[1],
            "src/a.lua:1: local function add(a, b)\nc.lua:1: never opened")
        t.eq("lsp: hover", call("lsp", { action = "hover", path = "src/a.lua", line = 1, column = 16 })[1], "function add(a, b)")
        t.eq("lsp: symbols, nested", call("lsp", { action = "symbols", path = "src/a.lua" })[1],
            "function add  src/a.lua:1\n  variable a  src/a.lua:1")
        t.eq("lsp: a bad action says which there are", call("lsp", { action = "rename", path = "src/a.lua" })[2],
            "action must be one of: definition, references, hover, symbols")
        t.eq("lsp: a file that isn't open", call("lsp", { action = "symbols", path = "c.lua" })[2],
            "c.lua isn't open in Neovim, so no language server has it.")
        t.eq("an unknown tool", call("nope")[2], "no such tool: nope")
        t.eq("all five may run without asking", c.lua("return mcp.allowed()"), {
            "mcp__neovim__buffers", "mcp__neovim__buffer", "mcp__neovim__diagnostics", "mcp__neovim__lsp", "mcp__neovim__quickfix",
        })

        -- The shim, as Claude Code runs it.
        c.lua([[
            local shim, progpath = ...
            _G.replies = {}
            _G.shim_job = vim.fn.jobstart({ progpath, "--headless", "--clean", "-l", shim }, {
                env = { NEO_CLAUDE_SERVER = vim.v.servername, NEO_CLAUDE_AGENT = "main" },
                on_stdout = function(_, data)
                    for _, line in ipairs(data) do
                        if line ~= "" then replies[#replies + 1] = vim.json.decode(line) end
                    end
                end,
            })
            _G.ask = function(msg)
                local n = #replies
                vim.fn.chansend(shim_job, vim.json.encode(msg) .. "\n")
                if msg.id == nil then return nil end
                vim.wait(5000, function() return #replies > n end, 10)
                return replies[#replies]
            end
        ]], shim, vim.v.progpath)
        local function ask(msg)
            msg.jsonrpc = "2.0"
            return c.lua("return ask(...)", msg)
        end
        local reply = ask({ id = 1, method = "initialize", params = { protocolVersion = "2025-06-18", capabilities = vim.empty_dict() } })
        t.eq("the shim answers initialize", { reply.id, reply.result.protocolVersion, reply.result.serverInfo.name },
            { 1, "2025-06-18", "neovim" })
        ask({ method = "notifications/initialized" })
        reply = ask({ id = 2, method = "tools/list" })
        t.eq("lists the tools, each with a schema",
            vim.tbl_map(function(tool) return tool.name .. ":" .. tool.inputSchema.type end, reply.result.tools),
            { "buffers:object", "buffer:object", "diagnostics:object", "lsp:object", "quickfix:object" })
        reply = ask({ id = "three", method = "tools/call", params = { name = "buffer", arguments = { path = "b.lua" } } })
        t.eq("runs a tool in the editor that started it", { reply.id, reply.result.content[1].text, reply.result.isError },
            { "three", "b.lua, lines 1-1 of 1, same as on disk\nx" })
        reply = ask({ id = 4, method = "tools/call", params = { name = "buffer", arguments = { path = "c.lua" } } })
        t.eq("a tool's failure is a result marked as an error",
            { reply.result.isError, reply.result.content[1].text }, { true, "c.lua isn't open in Neovim. Read it from disk instead." })
        reply = ask({ id = 5, method = "tools/call", params = { name = "buffers" } })
        t.ok("a call without arguments works", reply.result.content[1].text:find("Open files:", 1, true))
        t.eq("ping", ask({ id = 6, method = "ping" }).result, vim.empty_dict())
        t.eq("an unknown method is an error", ask({ id = 7, method = "resources/list" }).error.code, -32601)
        c.lua("vim.fn.chanclose(shim_job, 'stdin')")
        t.eq("the shim exits when its input closes", c.lua("return vim.fn.jobwait({ shim_job }, 5000)[1]"), 0)

        -- What Claude Code is started with.
        c.send("mcpfile please")
        c.idle()
        local text = table.concat(c.transcript(), "\n")
        t.ok("Claude is started with a config naming the shim",
            text:find('"neovim"', 1, true) and text:find("shim.lua", 1, true) and text:find("NEO_CLAUDE_SERVER", 1, true))
        c.send("argv please")
        c.idle()
        text = table.concat(c.transcript(), "\n")
        t.ok("and the reading tools allowed up front", text:find("--allowedTools mcp__neovim__buffers,mcp__neovim__buffer,", 1, true))
    end)

    t.child(function(c)
        c.start(t.dir(), { tools = false })
        c.send("argv please")
        c.idle()
        local text = table.concat(c.transcript(), "\n")
        t.ok("tools = false starts Claude without them", not text:find("mcp", 1, true))
    end)

    -- A shim whose editor is gone still answers.
    local out = {}
    local job = vim.fn.jobstart({ vim.v.progpath, "--headless", "--clean", "-l", shim }, {
        env = { NEO_CLAUDE_SERVER = vim.fn.tempname() .. "-gone", NEO_CLAUDE_AGENT = "x" },
        on_stdout = function(_, data)
            for _, line in ipairs(data) do
                if line ~= "" then out[#out + 1] = vim.json.decode(line) end
            end
        end,
    })
    vim.fn.chansend(job, vim.json.encode({ jsonrpc = "2.0", id = 1, method = "tools/call", params = { name = "buffers" } }) .. "\n")
    vim.wait(5000, function() return #out > 0 end, 10)
    vim.fn.chanclose(job, "stdin")
    vim.fn.jobwait({ job }, 3000)
    t.eq("without its editor, a call fails as a tool error",
        out[1] and { out[1].result.isError, out[1].result.content[1].text }, { true, "Neovim isn't reachable" })
end
