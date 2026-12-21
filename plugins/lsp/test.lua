-- lua/neo/plugins/lsp/test.lua
-- Run from anywhere: nvim --headless --clean -l path/to/plugins/lsp/test.lua
-- Standalone: neo.* requires resolve relative to this file. Most checks use
-- an in-process fake server; real pyright and clangd are tried too, where
-- they're installed.
local here = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local root = here .. "/../.."

table.insert(package.loaders or package.searchers, 2, function(name)
    local rel = name:match("^neo%.(.+)$")
    if not rel then return end
    local base = root .. "/" .. rel:gsub("%.", "/")
    for _, cand in ipairs({ base .. ".lua", base .. "/init.lua" }) do
        local f = io.open(cand, "r")
        if f then
            f:close()
            return function() return dofile(cand) end
        end
    end
end)

-- No machine's overrides.lua.
package.loaded["neo.overrides"] = {}

local lsp = require("neo.plugins.lsp")

local failures = 0
local function check(desc, fn)
    local ok, err = pcall(fn)
    if ok then
        print("ok   " .. desc)
    else
        failures = failures + 1
        print(("FAIL %s: %s"):format(desc, tostring(err)))
    end
end
local function eq(got, want, what)
    if not vim.deep_equal(got, want) then
        error(("%sgot %s, want %s"):format(what and (what .. ": ") or "", vim.inspect(got), vim.inspect(want)), 2)
    end
end
local function wait(fn, what)
    if not vim.wait(10000, fn, 20) then error("timed out waiting for " .. what, 2) end
end

local function tmpdir()
    local d = vim.fs.normalize(vim.fn.resolve(vim.fn.tempname()))
    vim.fn.mkdir(d, "p")
    return d
end
local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local f = assert(io.open(path, "wb"))
    f:write(text or "")
    f:close()
end

-- A language server inside this Neovim. It records what it's sent.
local fake = { opened = {}, started = 0, settings = nil }
local function fake_server(dispatchers)
    fake.started = fake.started + 1
    local closing, next_id = false, 0
    local function reply(callback, result)
        vim.schedule(function() callback(nil, result) end)
    end
    return {
        request = function(method, params, callback)
            next_id = next_id + 1
            if method == "initialize" then
                fake.init_params = params
                reply(callback, { capabilities = {
                    textDocumentSync = 1,
                    definitionProvider = true,
                    documentFormattingProvider = true,
                    completionProvider = { triggerCharacters = { "." } },
                } })
            elseif method == "textDocument/formatting" then
                reply(callback, { {
                    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
                    newText = "# formatted\n",
                } })
            else
                reply(callback, vim.NIL)
            end
            return true, next_id
        end,
        notify = function(method, params)
            if method == "textDocument/didOpen" then
                fake.opened[#fake.opened + 1] = vim.uri_to_fname(params.textDocument.uri)
            elseif method == "workspace/didChangeConfiguration" then
                fake.settings = params.settings
            elseif method == "exit" then
                closing = true
                vim.schedule(function() dispatchers.on_exit(0, 0) end)
            end
            return true
        end,
        is_closing = function() return closing end,
        terminate = function()
            if not closing then
                closing = true
                vim.schedule(function() dispatchers.on_exit(0, 15) end)
            end
        end,
    }
end

local function stop_all()
    for _, force in ipairs({ false, true }) do
        for _, c in ipairs(vim.lsp.get_clients()) do
            if vim.fn.has("nvim-0.11") == 1 then c:stop(force) else c.stop(force) end
        end
        if vim.wait(3000, function() return #vim.lsp.get_clients() == 0 end, 20) then break end
    end
    vim.cmd("silent! %bwipeout!")
end

-- Options -------------------------------------------------------------------

check("the defaults have Python and C servers", function()
    local o = lsp.config()
    eq(o.servers.python.filetypes, { "python" })
    eq(vim.tbl_contains(o.servers.c.filetypes, "c"), true)
    eq(vim.tbl_contains(o.servers.c.filetypes, "cpp"), true)
    eq(o.servers.c.cmds[1][1], "clangd")
end)

check("a server's lists replace and its settings merge", function()
    local o = lsp.config({ servers = { python = {
        filetypes = { "python", "pyrex" },
        settings = { python = { analysis = { typeCheckingMode = "strict" } } },
    } } })
    eq(o.servers.python.filetypes, { "python", "pyrex" })
    eq(o.servers.python.settings.python.analysis.typeCheckingMode, "strict")
    eq(o.servers.python.settings.python.analysis.autoSearchPaths, true)
    eq(o.servers.python.cmds[1][1], "basedpyright-langserver")
end)

check("cmd replaces the list of commands", function()
    local o = lsp.config({ servers = { python = { cmd = { "pylsp", "-v" } } } })
    eq(o.servers.python.cmd, { "pylsp", "-v" })
    eq(o.servers.python.cmds, nil)
end)

check("false turns a server off, and new servers can be added", function()
    local o = lsp.config({ servers = {
        c = false,
        lua = { filetypes = { "lua" }, cmd = { "lua-language-server" } },
    } })
    eq(o.servers.c, false)
    eq(o.servers.lua.cmd, { "lua-language-server" })
    eq(#lsp.servers_for("c"), 0)
    eq(lsp.servers_for("lua")[1].name, "lua")
end)

check("overrides.lua's lsp section applies under setup()'s options", function()
    package.loaded["neo.overrides"] = { lsp = { format_on_save = true, keys = { hover = "gh" } } }
    local o = lsp.config({ keys = { rename = false } })
    package.loaded["neo.overrides"] = {}
    eq(o.format_on_save, true)
    eq(o.keys.hover, "gh")
    eq(o.keys.rename, false)
    eq(o.keys.definition, "gd")
end)

check("bad options are errors that name the option", function()
    local ok, err = pcall(lsp.config, { servers = { x = { filetypes = { "x" } } } })
    eq(ok, false)
    eq(tostring(err):find("servers.x", 1, true) ~= nil, true, tostring(err))
    ok, err = pcall(lsp.config, { keys = { nope = "x" } })
    eq(ok, false)
    eq(tostring(err):find("keys.nope", 1, true) ~= nil, true, tostring(err))
end)

-- Commands and roots --------------------------------------------------------

check("the first executable command wins", function()
    local cmd = lsp.resolve_cmd({ cmds = {
        { "neo-no-such-language-server" },
        { vim.v.progpath, "--headless" },
    } })
    eq(cmd ~= nil, true)
    eq(cmd[2], "--headless")
    local none, tried = lsp.resolve_cmd({ cmds = { { "neo-no-such-a" }, { "neo-no-such-b" } } })
    eq(none, nil)
    eq(tried, { "neo-no-such-a", "neo-no-such-b" })
end)

check("the root is the nearest marker's directory, else the file's", function()
    local d = tmpdir()
    write(d .. "/proj/pyproject.toml")
    write(d .. "/proj/pkg/mod.py")
    eq(lsp.root_for(d .. "/proj/pkg/mod.py", { "pyproject.toml", ".git" }), d .. "/proj")
    write(d .. "/loose/a.py")
    eq(lsp.root_for(d .. "/loose/a.py", { "neo-no-such-marker" }), d .. "/loose")
    vim.fn.delete(d, "rf")
end)

check("a project's .venv is its Python", function()
    local servers = require("neo.plugins.lsp.servers")
    local d = tmpdir()
    local saved = vim.env.VIRTUAL_ENV
    vim.env.VIRTUAL_ENV = nil
    local exe = vim.fn.has("win32") == 1 and d .. "/.venv/Scripts/python.exe" or d .. "/.venv/bin/python"
    eq(servers.python_for(d), nil)
    write(exe)
    eq(servers.python_for(d), vim.fs.joinpath(d, ".venv", vim.fn.has("win32") == 1 and "Scripts" or "bin",
        vim.fn.has("win32") == 1 and "python.exe" or "python"))
    vim.env.VIRTUAL_ENV = saved
    vim.fn.delete(d, "rf")
end)

check("every Python server is told about the project's .venv", function()
    local servers = require("neo.plugins.lsp.servers")
    local d = tmpdir()
    local saved = vim.env.VIRTUAL_ENV
    vim.env.VIRTUAL_ENV = nil
    local win = vim.fn.has("win32") == 1
    write(win and d .. "/.venv/Scripts/python.exe" or d .. "/.venv/bin/python")
    local python = servers.python_for(d)
    local config = { root_dir = d, settings = vim.deepcopy(servers.defaults.python.settings) }
    local params = {}
    servers.defaults.python.before_init(params, config)
    vim.env.VIRTUAL_ENV = saved
    eq(config.settings.python.pythonPath, python, "pyright")
    eq(config.settings.pylsp.plugins.jedi.environment, python, "pylsp")
    eq(params.initializationOptions.workspace.environmentPath, python, "jedi-language-server")
    eq(config.settings.python.analysis.autoSearchPaths, true, "the other settings stay")
    vim.fn.delete(d, "rf")
end)

-- With a server -------------------------------------------------------------

local proj = tmpdir()
write(proj .. "/pyproject.toml")
write(proj .. "/pkg/a.py", "x = 1\n")
write(proj .. "/pkg/b.py", "y = 2\n")

lsp.setup({
    diagnostics = false,
    servers = {
        python = { cmd = fake_server },
        c = false,
    },
})

check("opening a file starts its server at the project root", function()
    vim.cmd.edit(vim.fn.fnameescape(proj .. "/pkg/a.py"))
    local buf = vim.api.nvim_get_current_buf()
    wait(function() return #vim.lsp.get_clients({ bufnr = buf }) == 1 end, "the client")
    local c = vim.lsp.get_clients({ bufnr = buf })[1]
    eq(c.name, "python")
    eq(c.root_dir, proj)
    wait(function() return #fake.opened == 1 end, "didOpen")
    eq(fake.settings and fake.settings.python.analysis.autoSearchPaths, true, "settings sent")
end)

check("a second file in the project shares the server", function()
    vim.cmd.edit(vim.fn.fnameescape(proj .. "/pkg/b.py"))
    local buf = vim.api.nvim_get_current_buf()
    wait(function() return #vim.lsp.get_clients({ bufnr = buf }) == 1 end, "the client")
    eq(#vim.lsp.get_clients(), 1)
    eq(fake.started, 1)
end)

check("an attached buffer gets the keys", function()
    local buf = vim.api.nvim_get_current_buf()
    wait(function() return vim.fn.maparg("gd", "n", false, true).buffer == 1 end, "gd")
    for _, key in ipairs({ "K", "grr", "grn", "gri", "grf", "gO" }) do
        eq(vim.fn.maparg(key, "n", false, true).buffer, 1, key)
    end
    eq(vim.fn.maparg("gra", "x", false, true).buffer, 1, "gra in Visual")
    eq(vim.fn.maparg("<C-s>", "i", false, true).buffer, 1, "<C-s> in Insert")
    eq(vim.fn.maparg("gd", "n", false, true).desc, "LSP: Go to Definition")
    eq(vim.api.nvim_buf_get_name(buf):match("b%.py$") ~= nil, true)
end)

check(":Lsp format applies the server's edits", function()
    vim.cmd("Lsp format")
    eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "# formatted", "y = 2" })
end)

check(":Lsp info lists the servers and what's running", function()
    local text = table.concat(lsp.info_lines(), "\n")
    eq(text:find("python [python]", 1, true) ~= nil, true, text)
    eq(text:find("c: off", 1, true) ~= nil, true, text)
    eq(text:find("running: python", 1, true) ~= nil, true, text)
    eq(text:find("this buffer", 1, true) ~= nil, true, text)
end)

check(":Lsp restart starts a new server for every buffer it served", function()
    local before = vim.lsp.get_clients()[1].id
    vim.cmd("Lsp restart")
    wait(function()
        local cs = vim.lsp.get_clients()
        return #cs == 1 and cs[1].id ~= before
            and vim.tbl_count(cs[1].attached_buffers) == 2
    end, "the new client on both buffers")
    eq(fake.started, 2)
end)

check(":Lsp stop stops it", function()
    vim.cmd("Lsp stop")
    wait(function() return #vim.lsp.get_clients() == 0 end, "no clients")
end)

check("scratch and plugin buffers start nothing", function()
    vim.cmd("enew")
    vim.bo.buftype = "nofile"
    vim.bo.filetype = "python"
    local scheme = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(scheme, "neo-test://thing.py")
    vim.api.nvim_set_current_buf(scheme)
    vim.bo.filetype = "python"
    vim.wait(200)
    eq(#vim.lsp.get_clients(), 0)
end)

check("a missing server is noted once", function()
    stop_all()
    local notes = {}
    local saved = vim.notify
    vim.notify = function(msg) notes[#notes + 1] = msg end
    lsp.setup({ diagnostics = false, servers = { python = { cmd = { "neo-no-such-pyls" } } } })
    vim.cmd.edit(vim.fn.fnameescape(proj .. "/pkg/a.py"))
    vim.cmd.edit(vim.fn.fnameescape(proj .. "/pkg/b.py"))
    vim.notify = saved
    eq(#notes, 1, vim.inspect(notes))
    eq(notes[1]:find("neo-no-such-pyls", 1, true) ~= nil, true, notes[1])
    eq(#vim.lsp.get_clients(), 0)
end)

check("a server that dies on startup falls back to the next command", function()
    stop_all()
    -- A real stdio server: answers initialize and shutdown, exits on exit.
    local d = tmpdir()
    local script = d .. "/server.lua"
    write(script, [[
local function read()
    local len
    while true do
        local line = io.read("*l")
        if not line then os.exit(0) end
        line = line:gsub("\r$", "")
        if line == "" then break end
        len = tonumber(line:match("^Content%-Length: (%d+)")) or len
    end
    return vim.json.decode(io.read(len))
end
local function send(msg)
    local body = vim.json.encode(msg)
    io.write("Content-Length: " .. #body .. "\r\n\r\n" .. body)
    io.flush()
end
while true do
    local m = read()
    if m.method == "initialize" then
        send({ jsonrpc = "2.0", id = m.id, result = { capabilities = { textDocumentSync = 1 } } })
    elseif m.method == "shutdown" then
        send({ jsonrpc = "2.0", id = m.id, result = vim.NIL })
    elseif m.method == "exit" then
        os.exit(0)
    elseif m.id then
        send({ jsonrpc = "2.0", id = m.id, result = vim.NIL })
    end
end
]])
    local notes = {}
    local saved = vim.notify
    vim.notify = function(msg) notes[#notes + 1] = msg end
    lsp.setup({ diagnostics = false, servers = { python = { cmds = {
        { vim.v.progpath, "--clean", "--headless", "-c", "cquit 3" },
        { vim.v.progpath, "--clean", "--headless", "-l", script },
    } } } })
    vim.cmd.edit(vim.fn.fnameescape(proj .. "/pkg/a.py"))
    local buf = vim.api.nvim_get_current_buf()
    local ok = vim.wait(10000, function()
        local c = vim.lsp.get_clients({ bufnr = buf })[1]
        return c and c.initialized
    end, 20)
    vim.notify = saved
    local text = table.concat(notes, "\n")
    eq(ok, true, "the second command's server never started: " .. text)
    eq(vim.lsp.get_clients({ bufnr = buf })[1].config.cmd[5], script)
    eq(text:find("exit 3", 1, true) ~= nil, true, text)
    eq(text:find("Trying", 1, true) ~= nil, true, text)
    local info = table.concat(lsp.info_lines(), "\n")
    eq(info:find("stopped (exit 3)", 1, true) ~= nil, true, info)
    stop_all()
    vim.fn.delete(d, "rf")
end)

-- Help ------------------------------------------------------------------------

check("doc/tags is current with doc/neo-lsp.txt", function()
    local doc = root .. "/doc"
    local d = tmpdir()
    vim.fn.writefile(vim.fn.readfile(doc .. "/neo-lsp.txt", "b"), d .. "/neo-lsp.txt", "b")
    vim.cmd("helptags " .. vim.fn.fnameescape(d))
    eq(vim.fn.readfile(doc .. "/tags"), vim.fn.readfile(d .. "/tags"),
        "run :helptags doc and commit doc/tags")
    vim.fn.delete(d, "rf")
end)

-- Real servers, where installed ---------------------------------------------

local function real(name, ft_file, text)
    local spec = require("neo.plugins.lsp.servers").defaults[name]
    local cmd = lsp.resolve_cmd(spec)
    if not cmd then
        print(("-- %s: no server installed, so not tried"):format(name))
        return
    end
    check(("%s starts %s and it answers"):format(name, cmd[1]:match("[^/\\]+$")), function()
        stop_all()
        package.loaded["neo.plugins.lsp"] = nil
        lsp = require("neo.plugins.lsp")
        lsp.setup({ diagnostics = false })
        local d = tmpdir()
        write(d .. "/.git/HEAD", "ref: refs/heads/main\n")
        write(d .. "/" .. ft_file, text)
        vim.cmd.edit(vim.fn.fnameescape(d .. "/" .. ft_file))
        local buf = vim.api.nvim_get_current_buf()
        wait(function()
            local c = vim.lsp.get_clients({ bufnr = buf })[1]
            return c and c.initialized
        end, "the server to initialize")
        local c = vim.lsp.get_clients({ bufnr = buf })[1]
        eq(c.root_dir, d)
        -- Definition of the use on the last line is the first line.
        local params = vim.lsp.util.make_position_params(0, c.offset_encoding)
        params.position = { line = 1, character = text:match("\n(.-)$"):find("value") - 1 }
        local res
        wait(function()
            res = vim.lsp.buf_request_sync(buf, "textDocument/definition", params, 5000)
            local r = res and res[c.id] and res[c.id].result
            if r and r[1] == nil and r.range then r = { r } end
            return r and #r > 0 and (r[1].range or r[1].targetRange).start.line == 0
        end, "a definition on line 1")
        stop_all()
        vim.fn.delete(d, "rf")
    end)
end

real("python", "main.py", "value = 1\nprint(value)\n")
real("c", "main.c", "int value = 1;\nint main(void) { return value; }\n")

stop_all()
vim.fn.delete(proj, "rf")
print(failures == 0 and "all passed" or (failures .. " failed"))
vim.cmd("cquit " .. (failures == 0 and 0 or 1))
