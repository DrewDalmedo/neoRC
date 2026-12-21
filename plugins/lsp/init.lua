-- lua/neo/plugins/lsp/init.lua
-- Language servers for Python and C, through Neovim's own vim.lsp and no
-- third-party plugins. It works on Neovim 0.10 and later.
--
-- When a buffer of a server's filetype opens, setup()'s FileType autocmd
-- finds the project root (the nearest directory holding one of the
-- server's root_markers, else the file's own directory) and calls
-- vim.lsp.start, which reuses the server already running for that root.
-- The command is the first of the server's cmds whose program is
-- executable, so Python takes basedpyright, pyright, pylsp, then
-- jedi-language-server, whichever is installed; C, C++ and Objective-C
-- take clangd. Without one, a note says what to install, once a session.
-- Each Python server is pointed at $VIRTUAL_ENV, or a .venv or venv at
-- the root, so what is installed there resolves.
-- A command that exits before its server starts (a missing Python module,
-- say) is reported with the command to run to see why, and the next of
-- the server's cmds is tried. :Lsp start or restart tries it again.
-- Only buffers of real files start a server: not scratch or plugin views.
--
-- When a server attaches, these buffer-local keys appear (the same as
-- Neovim 0.11's defaults, so they work alike on 0.10):
--   gd definition        gD declaration      K hover
--   grr references       gri implementation  grt type definition
--   grn rename           gra code action     grf format the buffer
--   gO document symbols  <C-s> signature help (Insert mode)
-- Neovim's own [d ]d (previous, next diagnostic) and <C-w>d (show the
-- diagnostic under the cursor) work everywhere. Completion: on 0.11 and
-- later it pops up as you type trigger characters (. -> ::); on 0.10,
-- <C-x><C-o> asks the server. gq formats a range through the server.
--
-- :Lsp {command} (<Tab> completes; :Lsp alone is :Lsp info)
--   info      the servers, which command each found, and what's running
--   start     start the current buffer's servers
--   stop      stop them
--   restart   stop and start them again
--   format    format the buffer
--   log       open the LSP log
--
-- Options, each layer over the one before: the defaults below, the lsp
-- section of overrides.lua, then setup(opts):
--   return { lsp = {
--       format_on_save = true,
--       servers = {
--           python = { cmd = { "pylsp" } },   -- use exactly this command
--           c = false,                         -- no C server
--           rust = { filetypes = { "rust" }, cmd = { "rust-analyzer" },
--                    root_markers = { "Cargo.toml" } },
--       },
--       keys = { references = "gr", format = false },
--   } }
-- A server's lists (filetypes, cmds, cmd, root_markers) replace the
-- default's; its settings and init_options merge into them. See
-- servers.lua for the fields. enabled = false turns the plugin off.
--
-- :checkhealth neo.plugins.lsp shows what each server found. The tests:
-- nvim -l path/to/plugins/lsp/test.lua

local M = {}

local windows = vim.fn.has("win32") == 1
local has_011 = vim.fn.has("nvim-0.11") == 1

-- Client methods: plain functions on 0.10, methods from 0.11.
local function supports(c, method, buf)
    if has_011 then return c:supports_method(method, buf) end
    return c.supports_method(method, { bufnr = buf })
end
local function stop_client(c, force)
    if has_011 then return c:stop(force) end
    return c.stop(force)
end
local function is_stopped(c)
    if has_011 then return c:is_stopped() end
    return c.is_stopped()
end

M.defaults = {
    enabled = true,
    -- Passed to vim.diagnostic.config, or false to leave it alone.
    diagnostics = {
        virtual_text = { spacing = 2, source = "if_many" },
        severity_sort = true,
        float = { border = "rounded", source = true },
    },
    -- Completion as you type on Neovim 0.11+ (on 0.10, <C-x><C-o>).
    autocomplete = true,
    -- Show inlay hints (parameter names, inferred types) where supported.
    inlay_hints = false,
    -- Format a buffer through its server when it's written.
    format_on_save = false,
    -- Say once a session when a filetype's server isn't installed.
    notify_missing = true,
    -- Buffer-local keys; false disables one.
    keys = {
        definition = "gd",
        declaration = "gD",
        hover = "K",
        references = "grr",
        implementation = "gri",
        type_definition = "grt",
        rename = "grn",
        code_action = "gra",
        format = "grf",
        document_symbols = "gO",
        signature_help = "<C-s>",
    },
    servers = {},
}

M.options = nil

-- The lsp section of overrides.lua, or {}.
local function overrides()
    local ok, cfg = pcall(require, "neo.overrides")
    if not ok then
        if not tostring(cfg):find("not found", 1, true) then
            vim.notify("lsp: failed to load overrides.lua:\n" .. tostring(cfg), vim.log.levels.ERROR)
        end
        return {}
    end
    if type(cfg) ~= "table" or type(cfg.lsp) ~= "table" then
        return {}
    end
    return cfg.lsp
end

local LIST_FIELDS = { filetypes = true, cmds = true, cmd = true, root_markers = true }

-- A server's layer over the one before: lists and functions replace,
-- tables merge.
local function merge_server(base, over)
    if over == false then return false end
    if base == false or base == nil then base = {} end
    local out = vim.deepcopy(base)
    for k, v in pairs(over) do
        if type(v) == "table" and type(out[k]) == "table" and not LIST_FIELDS[k] then
            out[k] = vim.tbl_deep_extend("force", out[k], v)
        else
            out[k] = vim.deepcopy(v)
        end
    end
    -- A cmd of one's own replaces the list to choose from.
    if over.cmd ~= nil then out.cmds = nil end
    return out
end

local function check_server(name, s)
    local function bad(msg)
        error(("lsp: servers.%s: %s"):format(name, msg), 0)
    end
    if s == false then return end
    if type(s) ~= "table" then bad("a table, or false") end
    if type(s.filetypes) ~= "table" or #s.filetypes == 0 then bad("filetypes: a non-empty list") end
    local cmd_ok = type(s.cmd) == "function" or (type(s.cmd) == "table" and #s.cmd > 0)
    local cmds_ok = type(s.cmds) == "table" and #s.cmds > 0
    if not cmd_ok and not cmds_ok then bad("cmd: a command list (or cmds: a list of them)") end
    if s.root_markers ~= nil and type(s.root_markers) ~= "table" then bad("root_markers: a list") end
end

--- Sets the options: the defaults, overrides.lua, then opts.
function M.config(opts)
    local merged = vim.deepcopy(M.defaults)
    local servers = vim.deepcopy(require("neo.plugins.lsp.servers").defaults)
    for _, layer in ipairs({ overrides(), opts or {} }) do
        for k, v in pairs(layer) do
            if k == "servers" then
                assert(type(v) == "table", "lsp: servers: a table")
                for name, s in pairs(v) do
                    servers[name] = merge_server(servers[name], s)
                end
            elseif k == "diagnostics" and v == false then
                merged.diagnostics = false
            elseif type(v) == "table" and type(merged[k]) == "table" then
                merged[k] = vim.tbl_deep_extend("force", merged[k], v)
            else
                merged[k] = v
            end
        end
    end
    for name, s in pairs(servers) do check_server(name, s) end
    for name in pairs(merged.keys) do
        if M.defaults.keys[name] == nil then
            error(("lsp: keys.%s: no such key"):format(name), 0)
        end
    end
    merged.servers = servers
    M.options = merged
    return merged
end

function M.get()
    return M.options or M.config()
end

-- Commands that exited before their server started, this session:
-- failed[server name][the command, joined] = "exit 1". They're passed over, so the
-- next of the server's cmds gets its turn. :Lsp start or restart clears
-- the server's, to try again after a fix.
local failed = {}

--- The command a server would run: its cmd, or the first of its cmds whose
--- program is executable and, given the server's name, hasn't failed to
--- start this session. nil, and the programs tried, when none is.
function M.resolve_cmd(server, name)
    if type(server.cmd) == "function" then return server.cmd end
    local candidates = server.cmd and { server.cmd } or server.cmds or {}
    local tried = {}
    local bad = name and failed[name] or {}
    for _, cmd in ipairs(candidates) do
        local prog = vim.fn.expand(cmd[1])
        local why = bad[table.concat(cmd, " ")]
        tried[#tried + 1] = why and ("%s (%s)"):format(cmd[1], why) or cmd[1]
        if not why and vim.fn.executable(prog) == 1 then
            local out = vim.deepcopy(cmd)
            -- libuv on Windows won't find a .cmd shim (npm's pyright) by
            -- its bare name.
            out[1] = windows and vim.fn.exepath(prog) or prog
            -- The third value is the key a failure to start is noted under.
            return out, nil, table.concat(cmd, " ")
        end
    end
    return nil, tried
end

--- The servers for a filetype, as { name, spec } pairs in name order.
function M.servers_for(ft)
    local out = {}
    for name, s in pairs(M.get().servers) do
        if s and vim.tbl_contains(s.filetypes, ft) then
            out[#out + 1] = { name = name, spec = s }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

--- The project root for a file: the nearest directory with a marker, else
--- the file's directory.
function M.root_for(path, markers)
    local dir = vim.fs.dirname(vim.fs.normalize(path))
    if markers and #markers > 0 then
        local found = vim.fs.find(markers, { upward = true, path = dir, limit = 1 })[1]
        if found then return vim.fs.dirname(found) end
    end
    return dir
end

-- Whether a buffer is a real file a server should see.
local function is_file_buffer(buf)
    if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then return false end
    local name = vim.api.nvim_buf_get_name(buf)
    -- Unnamed, or a plugin's scheme://name
    return name ~= "" and not name:match("^%a[%w+.-]+://")
end

local missing_noted = {}
-- Clients that answered initialize, and ones stopped on purpose: neither
-- counts as a failure to start.
local started, stopping = {}, {}

-- Starts the server for every loaded file buffer of its filetypes that it
-- isn't serving yet.
local function attach_all(name, spec)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(b) and vim.tbl_contains(spec.filetypes, vim.bo[b].filetype) then
            local live = vim.tbl_filter(function(c) return not is_stopped(c) end,
                vim.lsp.get_clients({ bufnr = b, name = name }))
            if #live == 0 then M.attach(b) end
        end
    end
end

-- A server that exits before it answers initialize is broken where it's
-- installed (a missing module, a wrong interpreter). Say so, and fall
-- back to the next command.
local function on_exit_for(name, spec, cmd, key)
    return function(code, signal, id)
        if started[id] or stopping[id] or (code == 0 and (signal or 0) == 0) then return end
        local why = code ~= 0 and ("exit " .. code) or ("signal " .. signal)
        failed[name] = failed[name] or {}
        failed[name][key] = why
        vim.schedule(function()
            local next_cmd = M.resolve_cmd(spec, name)
            local prog = vim.fs.basename(cmd[1])
            vim.notify(("lsp: %s stopped (%s) before it started, so %s is off. Run `%s` in a shell to see why, or :Lsp log.%s"):format(
                prog, why, name, table.concat(cmd, " "),
                type(next_cmd) == "table" and (" Trying " .. vim.fs.basename(next_cmd[1]) .. ".") or ""),
                vim.log.levels.WARN)
            if next_cmd then attach_all(name, spec) end
        end)
    end
end

--- Starts (or reuses) each of the buffer's servers. Returns the client ids.
function M.attach(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local ids = {}
    if not is_file_buffer(buf) then return ids end
    local opts = M.get()
    for _, entry in ipairs(M.servers_for(vim.bo[buf].filetype)) do
        local s = entry.spec
        local cmd, tried, key = M.resolve_cmd(s, entry.name)
        if not cmd and failed[entry.name] then
            -- Already said, when the last one failed.
        elseif not cmd then
            if opts.notify_missing and not missing_noted[entry.name] then
                missing_noted[entry.name] = true
                vim.notify(("lsp: no %s language server found (tried %s)%s"):format(
                    entry.name, table.concat(tried, ", "),
                    s.install and ("; " .. s.install) or ""), vim.log.levels.INFO)
            end
        else
            local id = vim.lsp.start({
                name = entry.name,
                cmd = cmd,
                root_dir = M.root_for(vim.api.nvim_buf_get_name(buf), s.root_markers),
                settings = vim.deepcopy(s.settings),
                init_options = vim.deepcopy(s.init_options),
                before_init = s.before_init,
                capabilities = s.capabilities,
                on_attach = s.on_attach,
                on_init = function(client) started[client.id] = true end,
                on_exit = type(cmd) == "table" and on_exit_for(entry.name, s, cmd, key) or nil,
            }, {
                bufnr = buf,
                -- The server for this root, unless it's one that just
                -- exited (Neovim 0.10 still lists those for a moment).
                reuse_client = function(client, config)
                    return client.name == config.name and client.root_dir == config.root_dir
                        and not is_stopped(client)
                end,
            })
            if id then ids[#ids + 1] = id end
        end
    end
    return ids
end

-- Buffer-local keys and features for a client that attached.
local KEYS = {
    definition = { "n", function() vim.lsp.buf.definition() end, "Go to Definition" },
    declaration = { "n", function() vim.lsp.buf.declaration() end, "Go to Declaration" },
    hover = { "n", function() vim.lsp.buf.hover() end, "Hover" },
    references = { "n", function() vim.lsp.buf.references() end, "References" },
    implementation = { "n", function() vim.lsp.buf.implementation() end, "Implementation" },
    type_definition = { "n", function() vim.lsp.buf.type_definition() end, "Type Definition" },
    rename = { "n", function() vim.lsp.buf.rename() end, "Rename" },
    code_action = { { "n", "x" }, function() vim.lsp.buf.code_action() end, "Code Action" },
    format = { "n", function() M.format() end, "Format the Buffer" },
    document_symbols = { "n", function() vim.lsp.buf.document_symbol() end, "Document Symbols" },
    signature_help = { "i", function() vim.lsp.buf.signature_help() end, "Signature Help" },
}

local function on_attach(args)
    local buf = args.buf
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client then return end
    local opts = M.get()
    for name, key in pairs(opts.keys) do
        local k = KEYS[name]
        if key and k then
            vim.keymap.set(k[1], key, k[2], { buffer = buf, desc = "LSP: " .. k[3] })
        end
    end
    if has_011 and opts.autocomplete and supports(client, "textDocument/completion", buf) then
        vim.lsp.completion.enable(true, client.id, buf, { autotrigger = true })
    end
    if opts.inlay_hints and supports(client, "textDocument/inlayHint", buf) then
        vim.lsp.inlay_hint.enable(true, { bufnr = buf })
    end
    if opts.format_on_save and supports(client, "textDocument/formatting", buf) then
        local group = vim.api.nvim_create_augroup("neo.lsp.format." .. buf, { clear = true })
        vim.api.nvim_create_autocmd("BufWritePre", {
            group = group,
            buffer = buf,
            callback = function() M.format(buf) end,
        })
    end
end

--- Formats a buffer through its servers that can.
function M.format(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    for _, c in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
        if supports(c, "textDocument/formatting", buf) then
            vim.lsp.buf.format({ bufnr = buf, timeout_ms = 2000 })
            return true
        end
    end
    vim.notify("lsp: no server here formats", vim.log.levels.WARN)
    return false
end

--- Stops the buffer's servers. Returns the buffers they were serving.
function M.stop(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local served, clients = {}, vim.lsp.get_clients({ bufnr = buf })
    for _, c in ipairs(clients) do
        for b in pairs(c.attached_buffers or {}) do served[b] = true end
        stopping[c.id] = true
        stop_client(c)
    end
    vim.wait(3000, function()
        for _, c in ipairs(clients) do
            if not is_stopped(c) then return false end
        end
        return true
    end, 20)
    for _, c in ipairs(clients) do
        if not is_stopped(c) then stop_client(c, true) end
    end
    return vim.tbl_keys(served)
end

-- Forgets the failures of the buffer's servers, to try their commands again.
local function forget_failures(buf)
    for _, entry in ipairs(M.servers_for(vim.bo[buf].filetype)) do
        failed[entry.name] = nil
    end
end

function M.restart(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    forget_failures(buf)
    local served = M.stop(buf)
    if #served == 0 then served = { buf } end
    -- Let the exit be processed before a new client claims the root.
    vim.schedule(function()
        for _, b in ipairs(served) do M.attach(b) end
    end)
end

--- The lines :Lsp info shows.
function M.info_lines(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local lines = {}
    local names = vim.tbl_keys(M.get().servers)
    table.sort(names)
    for _, name in ipairs(names) do
        local s = M.get().servers[name]
        if s == false then
            lines[#lines + 1] = name .. ": off"
        else
            local cmd, tried = M.resolve_cmd(s, name)
            local what = type(cmd) == "table" and table.concat(cmd, " ")
                or cmd and "(a function)"
                or ((failed[name] and "none usable" or "not found") .. " (tried " .. table.concat(tried, ", ") .. ")")
            lines[#lines + 1] = ("%s [%s]: %s"):format(name, table.concat(s.filetypes, ", "), what)
            for prog, why in pairs(failed[name] or {}) do
                lines[#lines + 1] = ("  %s stopped (%s) before it started; :Lsp restart tries it again"):format(prog, why)
            end
        end
    end
    local clients = vim.lsp.get_clients()
    lines[#lines + 1] = ""
    if #clients == 0 then
        lines[#lines + 1] = "No servers running"
    end
    for _, c in ipairs(clients) do
        local here = c.attached_buffers and c.attached_buffers[buf] and ", this buffer" or ""
        lines[#lines + 1] = ("running: %s (id %d) at %s%s"):format(c.name, c.id, tostring(c.root_dir), here)
    end
    return lines
end

local COMMANDS = {
    info = function() vim.notify(table.concat(M.info_lines(), "\n"), vim.log.levels.INFO) end,
    start = function()
        forget_failures(vim.api.nvim_get_current_buf())
        if #M.attach() == 0 then vim.notify("lsp: no server for this buffer", vim.log.levels.WARN) end
    end,
    stop = function() M.stop() end,
    restart = function() M.restart() end,
    format = function() M.format() end,
    log = function() vim.cmd.tabnew(vim.fn.fnameescape(vim.lsp.log.get_filename())) end,
}

local group

function M.setup(opts)
    local options = M.config(opts)
    if not options.enabled then return end
    if options.diagnostics then vim.diagnostic.config(options.diagnostics) end

    group = vim.api.nvim_create_augroup("neo.lsp", { clear = true })
    local fts = {}
    for _, s in pairs(options.servers) do
        if s then
            for _, ft in ipairs(s.filetypes) do fts[ft] = true end
        end
    end
    if next(fts) then
        vim.api.nvim_create_autocmd("FileType", {
            group = group,
            pattern = vim.tbl_keys(fts),
            callback = function(args) M.attach(args.buf) end,
        })
    end
    vim.api.nvim_create_autocmd("LspAttach", { group = group, callback = on_attach })

    vim.api.nvim_create_user_command("Lsp", function(cmd)
        local name = cmd.fargs[1] or "info"
        local run = COMMANDS[name]
        if not run then
            vim.notify("lsp: no command " .. name, vim.log.levels.ERROR)
            return
        end
        run()
    end, {
        nargs = "?",
        desc = "Language servers",
        complete = function(lead)
            local names = vim.tbl_keys(COMMANDS)
            table.sort(names)
            return vim.tbl_filter(function(n) return n:find(lead, 1, true) == 1 end, names)
        end,
    })

    -- Buffers that already had their FileType before setup() ran.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and fts[vim.bo[buf].filetype] then M.attach(buf) end
    end
end

return M
