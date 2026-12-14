-- lua/neo/plugins/claude/mcp.lua
-- The editor tools: what Claude can ask this Neovim, through the MCP
-- server in mcp/shim.lua. They run here, in your Neovim.
--
--   buffers      the open files, which are modified, and where you are
--   buffer       a file's text as the buffer has it, unsaved edits included
--   diagnostics  a file's or every open file's diagnostics
--   lsp          definition, references, hover, or symbols at a position
--   quickfix     the quickfix list
--
-- Those five only read, so Claude may call them without asking. Only
-- file buffers are ever reported: no transcripts, prompts, terminals, or
-- other views.
--
--   set_quickfix     a quickfix list of the agent's own
--   set_diagnostics  diagnostics in the agent's own namespace
--   open             a file at a line, in a file window, without taking
--                    the focus
--   ask              a question or a draft in a buffer you answer with :w
--
-- These four change what you see, so each asks first, like any tool that
-- needs permission.
--
-- Each tool's description is sent to Claude with every turn, so they are
-- few and short.
local context = require("neo.plugins.claude.context")

local M = {}

M.SERVER = "neovim"
M.PENDING = "\0pending"
M.MAX_LINES = 2000
M.LSP_TIMEOUT_MS = 3000

-- agent id -> { root }, registered when its process starts.
local agents = {}

function M.register(id, info)
    agents[id] = info
end

function M.forget(id)
    agents[id] = nil
end

local function root_of(agent)
    local info = agents[agent]
    return info and info.root or vim.fs.normalize(vim.fn.getcwd())
end

local function is_file(buf)
    return vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == ""
        and vim.api.nvim_buf_get_name(buf) ~= ""
end

local function absolute(root, path)
    path = vim.fs.normalize(path)
    if path:match("^/") or path:match("^%a:/") then return path end
    return vim.fs.joinpath(root, path)
end

-- The loaded buffer of path, or nil.
local function buffer_of(root, path)
    local buf = vim.fn.bufnr("^" .. vim.fn.fnameescape(absolute(root, path)) .. "$")
    if buf == -1 then
        for _, other in ipairs(vim.api.nvim_list_bufs()) do
            if is_file(other) and vim.fs.normalize(vim.api.nvim_buf_get_name(other)) == absolute(root, path) then
                buf = other
                break
            end
        end
    end
    if buf ~= -1 and is_file(buf) and vim.api.nvim_buf_is_loaded(buf) then return buf end
    return nil
end

-- The buffer to answer about path from, for diagnostics and the language
-- server. An agent in a worktree asks about its own copy of a file, which
-- Neovim hasn't opened: your working tree's copy stands in for it while
-- the two are the same, and not otherwise. Returns the buffer, or nil and
-- why not.
local function buffer_for(agent, root, path)
    local buf = buffer_of(root, path)
    if buf then return buf end
    local main = agents[agent] and agents[agent].main
    local full = absolute(root, path)
    if main and full:sub(1, #root + 1) == root .. "/" then
        local twin = buffer_of(main, vim.fs.joinpath(main, full:sub(#root + 2)))
        if twin then
            local ok, lines = pcall(vim.fn.readfile, full)
            if ok and vim.deep_equal(lines, vim.api.nvim_buf_get_lines(twin, 0, -1, false)) then
                return twin
            end
            return nil, path .. " differs between the user's working tree and your worktree, so Neovim's answers wouldn't fit your copy."
        end
    end
    return nil, path .. " isn't open in Neovim."
end

-- A path as the agent should see it: under its own root, or under the
-- repository its worktree is of.
local function shown(agent, root, path)
    local main = agents[agent] and agents[agent].main
    local rel = context.relative(root, path)
    if rel == vim.fs.normalize(path) and main then rel = context.relative(main, path) end
    return rel
end

-- The file window you are in, or were last in.
local function file_window()
    local wins = { vim.api.nvim_get_current_win(), vim.fn.win_getid(vim.fn.winnr("#")) }
    vim.list_extend(wins, vim.api.nvim_tabpage_list_wins(0))
    for _, win in ipairs(wins) do
        if win ~= 0 and vim.api.nvim_win_is_valid(win) and is_file(vim.api.nvim_win_get_buf(win)) then
            return win
        end
    end
    return nil
end

-- Tools ---------------------------------------------------------------------

local function buffers(_, root)
    local lines = {}
    local win = file_window()
    if win then
        local buf = vim.api.nvim_win_get_buf(win)
        lines[#lines + 1] = ("Current file: %s, line %d"):format(
            context.relative(root, vim.api.nvim_buf_get_name(buf)), vim.api.nvim_win_get_cursor(win)[1])
    else
        lines[#lines + 1] = "No file is in a window."
    end
    local names = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if is_file(buf) and vim.bo[buf].buflisted then
            names[#names + 1] = context.relative(root, vim.api.nvim_buf_get_name(buf))
                .. (vim.bo[buf].modified and "  (unsaved changes)" or "")
        end
    end
    table.sort(names)
    lines[#lines + 1] = #names > 0 and "Open files:" or "No files are open."
    vim.list_extend(lines, names)
    return table.concat(lines, "\n")
end

local function buffer(args, root)
    if type(args.path) ~= "string" then return nil, "path is required" end
    local buf = buffer_of(root, args.path)
    if not buf then
        return nil, args.path .. " isn't open in Neovim. Read it from disk instead."
    end
    local total = vim.api.nvim_buf_line_count(buf)
    local first = math.max(tonumber(args.first) or 1, 1)
    local last = math.min(tonumber(args.last) or total, total)
    if first > last then return nil, ("no such lines: the buffer has %d"):format(total) end
    local cut = last - first + 1 > M.MAX_LINES
    if cut then last = first + M.MAX_LINES - 1 end
    local lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, false)
    local head = ("%s, lines %d-%d of %d%s%s"):format(context.relative(root, vim.api.nvim_buf_get_name(buf)),
        first, last, total, vim.bo[buf].modified and ", with unsaved changes" or ", same as on disk",
        cut and " (cut: ask for the rest by line)" or "")
    return head .. "\n" .. table.concat(lines, "\n")
end

local function diagnostics(args, root, agent)
    local ctx = { root = root }
    local lines, why
    if type(args.path) == "string" then
        local buf, reason = buffer_for(agent, root, args.path)
        if not buf then return nil, reason .. " It has no diagnostics here." end
        ctx.buf = buf
        ctx.root = vim.api.nvim_buf_get_name(buf):sub(1, #root + 1) == root .. "/" and root or (agents[agent].main or root)
        lines, why = context.get("diagnostics", ctx)
    else
        ctx.buf = vim.api.nvim_get_current_buf()
        lines, why = context.get("workspace", ctx)
    end
    if not lines then return why == "there are no diagnostics" and "No diagnostics in any open file." or "No diagnostics." end
    -- (without the prompt's heading and fence)
    return table.concat(vim.list_slice(lines, 4, #lines - 2), "\n")
end

local function quickfix(_, root)
    local lines = context.get("quickfix", { root = root, buf = vim.api.nvim_get_current_buf() })
    if not lines then return "The quickfix list is empty." end
    return lines[1] .. "\n" .. table.concat(vim.list_slice(lines, 4, #lines - 2), "\n")
end

local LSP_METHODS = {
    definition = "textDocument/definition",
    references = "textDocument/references",
    hover = "textDocument/hover",
    symbols = "textDocument/documentSymbol",
}

-- A 1-based byte column as the server counts it.
local function character(buf, row, col, encoding)
    local text = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    local index = math.min(math.max(col - 1, 0), #text)
    if encoding == "utf-8" then return index end
    -- (0.11 changed this function's arguments)
    local ok, units = pcall(vim.str_utfindex, text, encoding or "utf-16", index, false)
    if ok and type(units) == "number" then return units end
    local utf32, utf16 = vim.str_utfindex(text, index)
    return encoding == "utf-32" and utf32 or utf16
end

local function location_line(root, loc, agent)
    local uri = loc.uri or loc.targetUri
    local range = loc.range or loc.targetSelectionRange or loc.targetRange
    if not uri or not range then return nil end
    local path = vim.uri_to_fname(uri)
    local row = range.start.line
    local text = ""
    local buf = vim.fn.bufnr(path)
    if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
        text = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    else
        local ok, lines = pcall(vim.fn.readfile, path, "", row + 1)
        text = ok and lines[row + 1] or ""
    end
    return ("%s:%d: %s"):format(shown(agent, root, path), row + 1, vim.trim(text))
end

local function hover_text(contents)
    if type(contents) == "string" then return contents end
    if type(contents) ~= "table" then return "" end
    if contents.value then return contents.value end
    local parts = {}
    for _, part in ipairs(contents) do
        parts[#parts + 1] = type(part) == "table" and (part.value or "") or tostring(part)
    end
    return table.concat(parts, "\n")
end

local function symbol_lines(root, path, symbols, depth, out)
    local kinds = vim.lsp.protocol.SymbolKind
    for _, symbol in ipairs(symbols or {}) do
        local range = symbol.selectionRange or symbol.range or (symbol.location and symbol.location.range)
        out[#out + 1] = ("%s%s %s  %s:%d"):format(("  "):rep(depth), (kinds[symbol.kind] or "Symbol"):lower(),
            symbol.name, context.relative(root, path), range and (range.start.line + 1) or 0)
        symbol_lines(root, path, symbol.children, depth + 1, out)
    end
    return out
end

local function lsp(args, root, agent)
    local method = LSP_METHODS[args.action]
    if not method then return nil, "action must be one of: definition, references, hover, symbols" end
    if type(args.path) ~= "string" then return nil, "path is required" end
    local buf, reason = buffer_for(agent, root, args.path)
    if not buf then return nil, reason .. " No language server has it." end
    local get = vim.lsp.get_clients or vim.lsp.get_active_clients
    local clients = get({ bufnr = buf, method = method })
    if #clients == 0 then
        return nil, ("no language server attached to %s can do %s"):format(args.path, args.action)
    end
    local client = clients[1]
    local params = { textDocument = { uri = vim.uri_from_bufnr(buf) } }
    if args.action ~= "symbols" then
        local row = (tonumber(args.line) or 0) - 1
        if row < 0 or row >= vim.api.nvim_buf_line_count(buf) then return nil, "line is required, from 1" end
        params.position = { line = row, character = character(buf, row, tonumber(args.column) or 1, client.offset_encoding) }
        if args.action == "references" then params.context = { includeDeclaration = true } end
    end
    local results, err = vim.lsp.buf_request_sync(buf, method, params, M.LSP_TIMEOUT_MS)
    if not results then return nil, "the language server didn't answer: " .. tostring(err) end
    local answer
    for _, each in pairs(results) do
        if each.error then return nil, tostring(each.error.message or each.error) end
        if each.result ~= nil and each.result ~= vim.NIL then
            answer = each.result
            break
        end
    end
    if answer == nil or (type(answer) == "table" and next(answer) == nil) then return "Nothing found." end
    local path = vim.api.nvim_buf_get_name(buf)
    if args.action == "hover" then
        local text = vim.trim(hover_text(answer.contents))
        return text ~= "" and text or "Nothing found."
    elseif args.action == "symbols" then
        return table.concat(symbol_lines(root, absolute(root, args.path), answer, 0, {}), "\n")
    end
    local lines = {}
    for _, loc in ipairs(answer.uri and { answer } or answer) do
        lines[#lines + 1] = location_line(root, loc, agent)
    end
    if #lines > 200 then
        lines = vim.list_slice(lines, 1, 200)
        lines[#lines + 1] = "... (more not shown)"
    end
    return #lines > 0 and table.concat(lines, "\n") or "Nothing found."
end

-- The writing tools ---------------------------------------------------------

local function agent_name(agent)
    local known = require("neo.plugins.claude.registry").get(agent)
    return known and known.name or "Claude"
end

local function entries(args)
    if type(args.items) ~= "table" then return nil, "items is required: a list" end
    local list = {}
    for _, item in ipairs(args.items) do
        if type(item) == "table" and type(item.path) == "string" then
            list[#list + 1] = {
                path = item.path,
                line = math.max(tonumber(item.line) or 1, 1),
                severity = item.severity,
                message = tostring(item.message or item.text or ""),
            }
        end
    end
    return list
end

local function set_quickfix(args, root, agent)
    local list, err = entries(args)
    if not list then return nil, err end
    local results = require("neo.plugins.claude.results")
    local items = {}
    for _, entry in ipairs(list) do
        items[#items + 1] = { filename = absolute(root, entry.path), lnum = entry.line, text = entry.message }
    end
    local info = agents[agent] or {}
    agents[agent] = info
    local title = ("Claude (%s)%s"):format(agent_name(agent),
        type(args.title) == "string" and args.title ~= "" and (": " .. args.title) or "")
    info.quickfix = results.set_list(info.quickfix, title, items)
    return ("Set a quickfix list of %d entr%s. The user's earlier list is kept under it."):format(#items, #items == 1 and "y" or "ies")
end

local function set_diagnostics(args, root, agent)
    local list, err = entries(args)
    if not list then return nil, err end
    local results = require("neo.plugins.claude.results")
    results.set_diagnostics("agent:" .. agent, root, list, "Claude (" .. agent_name(agent) .. ")")
    return ("Set %d diagnostic%s, replacing the ones you set before."):format(#list, #list == 1 and "" or "s")
end

local function open(args, root)
    if type(args.path) ~= "string" then return nil, "path is required" end
    local path = absolute(root, args.path)
    if vim.fn.filereadable(path) ~= 1 then return nil, args.path .. " doesn't exist" end
    local current = vim.api.nvim_get_current_win()
    local target
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if win ~= current and vim.api.nvim_win_get_config(win).relative == ""
            and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" and not vim.wo[win].winfixbuf then
            target = win
            break
        end
    end
    local ok, failure = pcall(function()
        if not target then
            -- (the only file window is the one being typed in: beside it)
            vim.cmd("topleft vnew")
            target = vim.api.nvim_get_current_win()
        end
        vim.api.nvim_win_call(target, function()
            vim.cmd("edit " .. vim.fn.fnameescape(path))
            local line = math.min(math.max(tonumber(args.line) or 1, 1), vim.api.nvim_buf_line_count(0))
            vim.api.nvim_win_set_cursor(0, { line, 0 })
            vim.cmd("normal! zz")
        end)
    end)
    if vim.api.nvim_win_is_valid(current) then vim.api.nvim_set_current_win(current) end
    if not ok then return nil, tostring(failure):match("E%d+:.*") or tostring(failure) end
    return ("Showing %s%s."):format(args.path, args.line and (" at line " .. args.line) or "")
end

local asks = 0

-- (answers later: see M.start_json)
local function ask(args, _, agent, resolve)
    if type(args.question) ~= "string" or vim.trim(args.question) == "" then return nil, "question is required" end
    asks = asks + 1
    local question = vim.trim(args.question)
    local first = question:match("^[^\n]*")
    local lines = type(args.draft) == "string" and vim.split(args.draft, "\n", { plain = true }) or { "" }
    require("neo.plugins.claude.review").editor({
        name = ("claude-ask://%d"):format(asks),
        lines = lines,
        where = "split",
        filetype = "markdown",
        title = ("%s asks: %s · :w answers"):format(agent_name(agent), first),
        on_submit = function(text)
            resolve(vim.trim(text) ~= "" and text or "(the user sent an empty answer)")
        end,
        on_cancel = function()
            resolve("The user closed the question without answering.")
        end,
    })
    vim.notify(("claude: %s asks: %s (answer in the window below, with :w)"):format(agent_name(agent), question))
    return M.PENDING
end

local ITEMS = {
    type = "array",
    items = {
        type = "object",
        properties = {
            path = { type = "string" },
            line = { type = "integer" },
            message = { type = "string" },
            severity = { type = "string", enum = { "error", "warning", "info" } },
        },
        required = { "path", "line", "message" },
    },
}

local function schema(properties, required)
    return {
        type = "object",
        properties = next(properties) and properties or vim.empty_dict(),
        required = required and #required > 0 and required or nil,
    }
end

local PATH = { type = "string", description = "Absolute, or relative to the project" }

M.tools = {
    {
        name = "buffers",
        description = "The files open in the user's Neovim, which have unsaved changes, and the file and line the user is on.",
        inputSchema = schema({}),
        run = buffers,
    },
    {
        name = "buffer",
        description = "A file's text as the user's Neovim has it, including unsaved changes. Only for files that are open there; use it when a file has unsaved changes.",
        inputSchema = schema({ path = PATH, first = { type = "integer" }, last = { type = "integer" } }, { "path" }),
        run = buffer,
    },
    {
        name = "diagnostics",
        description = "Compiler and linter diagnostics from the user's Neovim, as path:line: severity: message. For one open file, or every open file without a path.",
        inputSchema = schema({ path = PATH }),
        run = diagnostics,
    },
    {
        name = "lsp",
        description = "Ask the language server in the user's Neovim about an open file: definition, references, or hover at a 1-based line and column, or the file's symbols.",
        inputSchema = schema({
            action = { type = "string", enum = { "definition", "references", "hover", "symbols" } },
            path = PATH,
            line = { type = "integer" },
            column = { type = "integer" },
        }, { "action", "path" }),
        run = lsp,
    },
    {
        name = "quickfix",
        description = "The user's current quickfix list in Neovim: usually the last build's errors or a search's matches.",
        inputSchema = schema({}),
        run = quickfix,
    },
    {
        name = "set_quickfix",
        description = "Give the user a list of places to step through in Neovim's quickfix list: findings, or the sites of a change.",
        inputSchema = schema({ title = { type = "string" }, items = ITEMS }, { "items" }),
        run = set_quickfix,
        writes = true,
    },
    {
        name = "set_diagnostics",
        description = "Mark findings on the lines they are about, as diagnostics in the user's Neovim. Replaces the ones you set before; an empty list clears them.",
        inputSchema = schema({ items = ITEMS }, { "items" }),
        run = set_diagnostics,
        writes = true,
    },
    {
        name = "open",
        description = "Show the user a file at a line in their Neovim, without taking the cursor from where they are typing.",
        inputSchema = schema({ path = PATH, line = { type = "integer" } }, { "path" }),
        run = open,
        writes = true,
    },
    {
        name = "ask",
        description = "Ask the user something that needs a written answer, or hand them a draft to edit. It opens in a buffer; what they save is returned. Waits for them.",
        inputSchema = schema({ question = { type = "string" }, draft = { type = "string" } }, { "question" }),
        run = ask,
        writes = true,
    },
}

--- The names Claude Code knows the tools by, for --allowedTools.
function M.allowed()
    local names = {}
    for _, tool in ipairs(M.tools) do
        if not tool.writes then names[#names + 1] = ("mcp__%s__%s"):format(M.SERVER, tool.name) end
    end
    return names
end

--- Runs a tool. Returns its text, or nil and an error. A tool that waits
--- for you returns M.PENDING and calls resolve(text, err) when it has its
--- answer.
function M.call(name, args, agent, resolve)
    for _, tool in ipairs(M.tools) do
        if tool.name == name then
            local ok, text, err = pcall(tool.run, type(args) == "table" and args or {}, root_of(agent), agent,
                resolve or function() end)
            if not ok then return nil, tostring(text) end
            return text, err
        end
    end
    return nil, "no such tool: " .. tostring(name)
end

-- For the shim, which passes these through as they are.

function M.list_json()
    local list = {}
    for _, tool in ipairs(M.tools) do
        list[#list + 1] = { name = tool.name, description = tool.description, inputSchema = tool.inputSchema }
    end
    return vim.json.encode({ tools = list })
end

local function result_json(text, err)
    return vim.json.encode({
        content = { { type = "text", text = text or err or "failed" } },
        isError = text == nil or nil,
    })
end

function M.call_json(name, args, agent)
    return result_json(M.call(name, args, agent))
end

-- A tool that waits for you can't hold the shim's request open, since
-- that would hold this Neovim. So a call either answers at once or gives
-- a ticket, which the shim asks about until the answer is there.
local tickets, last_ticket = {}, 0

--- Starts a call: "=" and the result's JSON, or "?" and a ticket.
function M.start_json(name, args, agent)
    last_ticket = last_ticket + 1
    local ticket = tostring(last_ticket)
    tickets[ticket] = false
    local text, err = M.call(name, args, agent, function(answer, failure)
        if tickets[ticket] == false then tickets[ticket] = result_json(answer, failure) end
    end)
    if text == M.PENDING then return "?" .. ticket end
    tickets[ticket] = nil
    return "=" .. result_json(text, err)
end

--- The result of a ticket, or "" while there is none yet.
function M.poll_json(ticket)
    local json = tickets[ticket]
    if json == nil then return result_json(nil, "that call is gone") end
    if json == false then return "" end
    tickets[ticket] = nil
    return json
end

--- Writes the --mcp-config file for one agent's process, and returns its
--- path, or nil when this Neovim can't be reached by a shim.
function M.config_file(agent, info)
    local address = vim.v.servername
    if address == nil or address == "" then
        local ok, started = pcall(vim.fn.serverstart)
        address = ok and started or ""
    end
    if address == "" then return nil end
    M.register(agent, info)
    local shim = vim.api.nvim_get_runtime_file("lua/neo/plugins/claude/mcp/shim.lua", false)[1]
    if not shim then
        -- (not on the runtime path: beside this file)
        shim = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "mcp", "shim.lua")
    end
    local path = vim.fn.tempname() .. ".json"
    vim.fn.writefile({ vim.json.encode({
        mcpServers = {
            [M.SERVER] = {
                command = vim.v.progpath,
                args = { "--headless", "--clean", "-l", vim.fs.normalize(shim) },
                env = { NEO_CLAUDE_SERVER = address, NEO_CLAUDE_AGENT = agent },
            },
        },
    }) }, path)
    return path
end

return M
