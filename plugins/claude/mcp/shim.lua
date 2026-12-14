-- lua/neo/plugins/claude/mcp/shim.lua
-- The MCP server Claude Code starts to reach your Neovim:
--
--   nvim --headless --clean -l shim.lua
--
-- It speaks MCP on its stdin and stdout (one JSON-RPC message per line)
-- and passes each tool call to the Neovim that started Claude, over that
-- Neovim's RPC address. The tools themselves are in mcp.lua, there.
--
-- From its environment: NEO_CLAUDE_SERVER, the address (v:servername), and
-- NEO_CLAUDE_AGENT, which agent this process belongs to.
local address = os.getenv("NEO_CLAUDE_SERVER") or ""
local agent = os.getenv("NEO_CLAUDE_AGENT") or ""

local POLL_MS = 250

local chan

local function connect()
    if chan then return chan end
    if address == "" then return nil end
    local kind = address:match("^[%w.-]+:%d+$") and "tcp" or "pipe"
    local ok, id = pcall(vim.fn.sockconnect, kind, address, { rpc = true })
    if ok and type(id) == "number" and id > 0 then chan = id end
    return chan
end

-- Asks the editor, which answers in JSON so nothing is lost on the way.
local function editor(fn, ...)
    if not connect() then return nil, "Neovim isn't reachable" end
    local ok, json = pcall(vim.rpcrequest, chan, "nvim_exec_lua",
        ("return require('neo.plugins.claude.mcp').%s(...)"):format(fn), { ... })
    if not ok then
        chan = nil
        return nil, tostring(json)
    end
    return json
end

local function send(id, body)
    io.stdout:write(('{"jsonrpc":"2.0","id":%s,%s}\n'):format(vim.json.encode(id), body))
    io.stdout:flush()
end

local function result(id, json)
    send(id, '"result":' .. json)
end

local function failure(id, code, message)
    send(id, '"error":' .. vim.json.encode({ code = code, message = message }))
end

local function tool_error(text)
    return vim.json.encode({ content = { { type = "text", text = text } }, isError = true })
end

while true do
    local line = io.stdin:read("*l")
    if not line then break end
    local ok, msg = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
    if ok and type(msg) == "table" and msg.id ~= nil and msg.method then
        local method, params = msg.method, type(msg.params) == "table" and msg.params or {}
        if method == "initialize" then
            result(msg.id, vim.json.encode({
                protocolVersion = params.protocolVersion or "2024-11-05",
                capabilities = { tools = vim.empty_dict() },
                serverInfo = { name = "neovim", version = "1" },
            }))
        elseif method == "ping" then
            result(msg.id, "{}")
        elseif method == "tools/list" then
            local json, err = editor("list_json", agent)
            if json then result(msg.id, json) else failure(msg.id, -32000, err) end
        elseif method == "tools/call" then
            local json, err = editor("start_json", params.name, params.arguments or vim.empty_dict(), agent)
            -- "?ticket": the tool is waiting for the user. Ask again
            -- until it has its answer.
            while json and json:sub(1, 1) == "?" do
                local ticket = json:sub(2)
                vim.wait(POLL_MS)
                json, err = editor("poll_json", ticket)
                if json == "" then json = "?" .. ticket end
            end
            if json and json:sub(1, 1) == "=" then json = json:sub(2) end
            result(msg.id, json or tool_error(err))
        else
            failure(msg.id, -32601, "no such method: " .. tostring(method))
        end
    end
    -- (notifications, and anything that isn't a request, need no answer)
end
vim.cmd("qall!")
