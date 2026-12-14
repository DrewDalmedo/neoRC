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
-- All five only read, so Claude may call them without asking. Only file
-- buffers are ever reported: no transcripts, prompts, terminals, or other
-- views.
--
-- Each tool's description is sent to Claude with every turn, so they are
-- few and short.
local context = require("neo.plugins.claude.context")

local M = {}

M.SERVER = "neovim"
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

local function diagnostics(args, root)
    local ctx = { root = root }
    local lines, why
    if type(args.path) == "string" then
        ctx.buf = buffer_of(root, args.path)
        if not ctx.buf then return nil, args.path .. " isn't open in Neovim, so it has no diagnostics here." end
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

local function location_line(root, loc)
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
    return ("%s:%d: %s"):format(context.relative(root, path), row + 1, vim.trim(text))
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

local function lsp(args, root)
    local method = LSP_METHODS[args.action]
    if not method then return nil, "action must be one of: definition, references, hover, symbols" end
    if type(args.path) ~= "string" then return nil, "path is required" end
    local buf = buffer_of(root, args.path)
    if not buf then return nil, args.path .. " isn't open in Neovim, so no language server has it." end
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
        return table.concat(symbol_lines(root, path, answer, 0, {}), "\n")
    end
    local lines = {}
    for _, loc in ipairs(answer.uri and { answer } or answer) do
        lines[#lines + 1] = location_line(root, loc)
    end
    if #lines > 200 then
        lines = vim.list_slice(lines, 1, 200)
        lines[#lines + 1] = "... (more not shown)"
    end
    return #lines > 0 and table.concat(lines, "\n") or "Nothing found."
end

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
}

--- The names Claude Code knows the tools by, for --allowedTools.
function M.allowed()
    local names = {}
    for _, tool in ipairs(M.tools) do
        if not tool.writes then names[#names + 1] = ("mcp__%s__%s"):format(M.SERVER, tool.name) end
    end
    return names
end

--- Runs a tool. Returns its text, or nil and an error.
function M.call(name, args, agent)
    for _, tool in ipairs(M.tools) do
        if tool.name == name then
            local ok, text, err = pcall(tool.run, type(args) == "table" and args or {}, root_of(agent), agent)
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

function M.call_json(name, args, agent)
    local text, err = M.call(name, args, agent)
    return vim.json.encode({
        content = { { type = "text", text = text or err or "failed" } },
        isError = text == nil or nil,
    })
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
