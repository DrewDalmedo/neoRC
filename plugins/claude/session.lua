-- lua/neo/plugins/claude/session.lua
-- One conversation as data: the blocks the transcript shows, built from the
-- messages Claude Code sends. Nothing here touches a buffer or a process,
-- so the whole protocol can be tested by feeding it tables.
--
--   local session = Session.new({ cwd = dir })
--   session.out = function(msg) proc.send(msg) end
--   session:handle(msg)            -- a decoded line of the CLI's stdout
--   session:prompt("fix the bug")
--   session:answer(tool, "allow")  -- or "always", "deny"
--
-- session.blocks is a list of:
--   { kind = "user", text }
--   { kind = "text", text }                    Claude's prose
--   { kind = "thinking", text, open }
--   { kind = "tool", id, name, input, result, is_error, open, permission }
--   { kind = "notice", text, error }           turn footers and errors
--
-- A tool's permission is { request_id, input, suggestions, state }, with
-- state "pending" until answered. session.pending lists the tools waiting.
local M = {}

local Session = {}
Session.__index = Session

local DENIED = "The user denied this tool use."

function M.new(opts)
    local self = setmetatable({ cwd = opts.cwd, mode = opts.mode }, Session)
    self:reset()
    return self
end

--- Forgets the conversation. The process is the caller's to stop.
function Session:reset()
    self.blocks = {}
    self.tools = {}
    self.pending = {}
    self.streamed = {}
    self.stream = {}
    self.busy = false
    self.interrupting = nil
    self.id = nil
    self.model = nil
    self.cost = nil
    self.requests = 0
    -- The files this turn changed: { path, hunks }, in order.
    self.changes = {}
    -- How many times each file was edited in this conversation, by path.
    self.edited = {}
    -- The id of Claude's latest message: where a later prompt forks from.
    self.at = nil
end

function Session:send(msg)
    if self.out then self.out(msg) end
end

local function add(self, block)
    self.blocks[#self.blocks + 1] = block
    return block
end

function Session:notice(text, is_error)
    return add(self, { kind = "notice", text = text, error = is_error or nil })
end

local function add_tool(self, id, name)
    local tool = add(self, { kind = "tool", id = id, name = name or "Tool", open = false })
    if id then self.tools[id] = tool end
    return tool
end

local function drop_pending(self, tool)
    for i, other in ipairs(self.pending) do
        if other == tool then
            table.remove(self.pending, i)
            return
        end
    end
end

-- Messages from Claude ------------------------------------------------------

local function on_init(self, msg)
    self.id = msg.session_id or self.id
    self.model = msg.model or self.model
    self.mode = msg.permissionMode or self.mode
end

local function on_status(self, msg)
    if msg.permissionMode then self.mode = msg.permissionMode end
end

-- Text as it's written. Only the main conversation is shown: a subagent's
-- messages carry the id of the tool call that started it.
local function on_stream(self, msg)
    if msg.parent_tool_use_id then return end
    local event = msg.event or {}
    if event.type == "message_start" then
        -- (Claude also starts turns itself, when background work finishes)
        self.busy = true
        self.stream = {}
        if event.message and event.message.id then
            self.streamed[event.message.id] = true
        end
    elseif event.type == "content_block_start" then
        local start = event.content_block or {}
        local block
        if start.type == "text" then
            block = add(self, { kind = "text", text = start.text or "" })
        elseif start.type == "thinking" then
            block = add(self, { kind = "thinking", text = start.thinking or "", open = false })
        elseif start.type == "tool_use" then
            block = self.tools[start.id] or add_tool(self, start.id, start.name)
            block.partial = ""
        end
        self.stream[event.index] = block
    elseif event.type == "content_block_delta" then
        local block, delta = self.stream[event.index], event.delta or {}
        if not block then return end
        if delta.type == "text_delta" then
            block.text = block.text .. (delta.text or "")
        elseif delta.type == "thinking_delta" then
            block.text = block.text .. (delta.thinking or "")
        elseif delta.type == "input_json_delta" and block.partial then
            block.partial = block.partial .. (delta.partial_json or "")
        end
    elseif event.type == "content_block_stop" then
        local block = self.stream[event.index]
        if block and block.partial and not block.input then
            local ok, input = pcall(vim.json.decode, block.partial)
            if ok and type(input) == "table" then block.input = input end
        end
    end
end

-- A finished block. Text that was streamed is already there.
local function on_assistant(self, msg)
    if msg.parent_tool_use_id then return end
    if msg.uuid then self.at = msg.uuid end
    local message = msg.message or {}
    for _, part in ipairs(message.content or {}) do
        if part.type == "tool_use" then
            local tool = self.tools[part.id] or add_tool(self, part.id, part.name)
            tool.input = part.input or tool.input
            tool.partial = nil
        elseif not self.streamed[message.id] then
            if part.type == "text" and (part.text or "") ~= "" then
                add(self, { kind = "text", text = part.text })
            elseif part.type == "thinking" and (part.thinking or "") ~= "" then
                add(self, { kind = "thinking", text = part.thinking, open = false })
            end
        end
    end
end

local function result_text(content)
    if type(content) == "string" then return content end
    local parts = {}
    for _, part in ipairs(content or {}) do
        if type(part) == "table" and part.type == "text" then
            parts[#parts + 1] = part.text or ""
        elseif type(part) == "table" and part.type then
            parts[#parts + 1] = "[" .. part.type .. "]"
        end
    end
    return table.concat(parts, "\n")
end

-- Tool results come back as user messages.
local function on_user(self, msg)
    if msg.parent_tool_use_id then return end
    local content = msg.message and msg.message.content
    if type(content) ~= "table" then return end
    -- An edit's result says where in the file it landed.
    local detail = type(msg.tool_use_result) == "table" and msg.tool_use_result or nil
    for _, part in ipairs(content) do
        local tool = part.type == "tool_result" and self.tools[part.tool_use_id]
        if tool then
            tool.result = result_text(part.content)
            tool.is_error = part.is_error == true
            tool.done = true
            if detail and not tool.is_error and type(detail.filePath) == "string"
                and type(detail.structuredPatch) == "table" then
                self.edited[detail.filePath] = (self.edited[detail.filePath] or 0) + 1
                self.changes[#self.changes + 1] = {
                    path = detail.filePath,
                    tool = tool.name,
                    hunks = detail.structuredPatch,
                    created = detail.type == "create" or nil,
                }
            end
        end
    end
end

local function on_control_request(self, msg)
    local request = msg.request or {}
    if request.subtype ~= "can_use_tool" then
        -- Answered, so Claude never waits on something this client can't do.
        self:send({
            type = "control_response",
            response = {
                subtype = "error",
                request_id = msg.request_id,
                error = "unsupported: " .. tostring(request.subtype),
            },
        })
        return
    end
    local tool = self.tools[request.tool_use_id]
    if not tool then
        tool = add_tool(self, request.tool_use_id, request.tool_name)
    end
    tool.input = request.input or tool.input
    tool.permission = {
        request_id = msg.request_id,
        input = request.input,
        suggestions = request.permission_suggestions,
        state = "pending",
    }
    self.pending[#self.pending + 1] = tool
end

local function cancel_pending(self, request_id)
    for i = #self.pending, 1, -1 do
        local tool = self.pending[i]
        if not request_id or tool.permission.request_id == request_id then
            tool.permission.state = "cancelled"
            table.remove(self.pending, i)
        end
    end
end

local function on_result(self, msg)
    self.busy = false
    cancel_pending(self)
    self.id = msg.session_id or self.id
    if msg.total_cost_usd then self.cost = msg.total_cost_usd end
    local interrupted = self.interrupting
    self.interrupting = nil
    if msg.is_error and interrupted then
        -- (the CLI's own text for this is a diagnostic, not a reason)
        self:notice("Interrupted")
    elseif msg.is_error then
        local detail = msg.result
        if type(detail) ~= "string" or detail == "" then
            detail = type(msg.errors) == "table" and table.concat(msg.errors, "\n") or nil
        end
        self:notice(detail or tostring(msg.subtype or "error"), true)
    end
    local parts = {}
    if msg.duration_ms then parts[#parts + 1] = ("%.1fs"):format(msg.duration_ms / 1000) end
    if msg.total_cost_usd then parts[#parts + 1] = ("$%.2f"):format(msg.total_cost_usd) end
    if msg.num_turns and msg.num_turns > 1 then parts[#parts + 1] = msg.num_turns .. " turns" end
    if #parts > 0 then self:notice(table.concat(parts, " · ")) end
end

--- Takes one message from Claude Code. Unknown kinds are ignored: the
--- CLI adds new ones freely.
function Session:handle(msg)
    local kind = msg.type
    if kind == "stream_event" then
        on_stream(self, msg)
    elseif kind == "assistant" then
        on_assistant(self, msg)
    elseif kind == "user" then
        on_user(self, msg)
    elseif kind == "system" and msg.subtype == "init" then
        on_init(self, msg)
    elseif kind == "system" and msg.subtype == "status" then
        on_status(self, msg)
    elseif kind == "control_request" then
        on_control_request(self, msg)
    elseif kind == "control_cancel_request" then
        cancel_pending(self, msg.request_id)
    elseif kind == "result" then
        on_result(self, msg)
    end
end

-- Messages to Claude --------------------------------------------------------

--- Sends a prompt. During a turn it joins the turn that's running.
function Session:prompt(text)
    -- (at: Claude's last message before this prompt, for forking from it)
    add(self, { kind = "user", text = text, at = self.at, first = self.at == nil or nil })
    if not self.busy then self.changes = {} end
    self.busy = true
    self:send({
        type = "user",
        message = { role = "user", content = text },
        parent_tool_use_id = vim.NIL,
    })
end

local function request(self, body)
    self.requests = self.requests + 1
    self:send({ type = "control_request", request_id = "neo-" .. self.requests, request = body })
end

--- Stops the turn that's running.
function Session:interrupt()
    if not self.busy then return false end
    self.interrupting = true
    request(self, { subtype = "interrupt" })
    return true
end

function Session:set_mode(mode)
    self.mode = mode
    request(self, { subtype = "set_permission_mode", mode = mode })
end

--- Answers a tool's pending permission request. how: "allow", "always"
--- (allow, and apply the rules Claude Code suggested so it won't ask
--- again), or "deny". extra: the input to run with instead, or the reason
--- for a denial.
function Session:answer(tool, how, extra)
    local permission = tool and tool.permission
    if not permission or permission.state ~= "pending" then return false end
    local response
    if how == "deny" then
        response = { behavior = "deny", message = extra or DENIED }
    else
        -- (a tool's input is always an object, even when it's empty)
        local input = extra or permission.input
        if type(input) ~= "table" or next(input) == nil then input = vim.empty_dict() end
        response = { behavior = "allow", updatedInput = input }
        if how == "always" and permission.suggestions and #permission.suggestions > 0 then
            response.updatedPermissions = permission.suggestions
        end
    end
    self:send({
        type = "control_response",
        response = { subtype = "success", request_id = permission.request_id, response = response },
    })
    permission.state = how == "deny" and "denied" or "allowed"
    drop_pending(self, tool)
    return true
end

--- Drops block and everything after it, for a conversation that goes
--- on from before it.
function Session:truncate(block)
    for i, other in ipairs(self.blocks) do
        if other == block then
            for j = #self.blocks, i, -1 do
                local dropped = table.remove(self.blocks, j)
                if dropped.kind == "tool" and dropped.id then self.tools[dropped.id] = nil end
            end
            break
        end
    end
    self.pending, self.changes, self.stream = {}, {}, {}
    self.busy = false
    self.at = block.at
end

--- The process is gone: nothing is running or waiting any more.
function Session:exited(code, stderr)
    local was_busy = self.busy
    self.busy = false
    cancel_pending(self)
    if code ~= 0 or was_busy then
        local detail = vim.trim(table.concat(stderr or {}, "\n"))
        self:notice(("claude exited with code %d%s"):format(code, detail ~= "" and (":\n" .. detail) or ""), true)
    end
end

--- "idle", "working", or "needs permission".
function Session:status()
    if #self.pending > 0 then return "needs permission" end
    return self.busy and "working" or "idle"
end

return M
