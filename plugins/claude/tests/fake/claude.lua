-- lua/neo/plugins/claude/tests/fake/claude.lua
-- A stand-in for the Claude Code CLI, run as `nvim -l claude.lua <flags>`:
-- it speaks the same stream-json lines, with what it does chosen by words
-- in the prompt ("write", "slow", "argv", "crash", "think").
local argv = table.concat(arg or {}, " ")
local turns = 0
local uuids = 0

-- A review: one prompt on stdin, one JSON answer.
if argv:find("--output-format json", 1, true) then
    local prompt = io.stdin:read("*a") or ""
    local answer = { type = "result", subtype = "success", is_error = false, total_cost_usd = 0.02, result = "done" }
    if prompt:find("fail-review", 1, true) then
        answer.is_error, answer.result = true, "no credit"
    elseif prompt:find("plain-review", 1, true) or not argv:find("--json-schema", 1, true) then
        answer.result = "Here:\n- `b.lua`:1: error: plain one\nc.lua:2: also plain\nnot a finding"
    else
        answer.structured_output = { findings = {
            { path = "a.lua", line = 2, severity = "error", message = "off by one" },
            { path = "a.lua", line = 99, severity = "info", message = "past the end" },
            { path = "b.lua", line = 1, severity = "warning", message = argv:find("git diff", 1, true) and "tools ok" or "no tools" },
        } }
        answer.result = prompt
    end
    io.stdout:write(vim.json.encode(answer) .. "\n")
    os.exit(0)
end

local function emit(msg)
    io.stdout:write(vim.json.encode(msg) .. "\n")
    io.stdout:flush()
end

local function read()
    while true do
        local line = io.stdin:read("*l")
        if not line then os.exit(0) end
        local ok, msg = pcall(vim.json.decode, line)
        if ok and type(msg) == "table" then return msg end
    end
end

local function stream(event)
    emit({ type = "stream_event", event = event })
end

local function say(text, id)
    id = id or ("msg_" .. turns .. "_" .. #text)
    local half = math.floor(#text / 2)
    stream({ type = "message_start", message = { id = id } })
    stream({ type = "content_block_start", index = 0, content_block = { type = "text", text = "" } })
    stream({ type = "content_block_delta", index = 0, delta = { type = "text_delta", text = text:sub(1, half) } })
    stream({ type = "content_block_delta", index = 0, delta = { type = "text_delta", text = text:sub(half + 1) } })
    uuids = uuids + 1
    emit({ type = "assistant", uuid = "uuid-" .. uuids, message = { id = id, content = { { type = "text", text = text } } } })
    stream({ type = "content_block_stop", index = 0 })
end

local function result(extra)
    emit(vim.tbl_extend("force", {
        type = "result", subtype = "success", is_error = false, session_id = "fake-session",
        duration_ms = 1200, total_cost_usd = 0.01 * turns, num_turns = 1,
    }, extra or {}))
end

local function write_turn()
    local input = { file_path = vim.fs.normalize(vim.fn.getcwd()) .. "/hello.txt", content = "hi\nthere" }
    local id = "toolu_" .. turns
    stream({ type = "message_start", message = { id = "msg_tool_" .. turns } })
    stream({ type = "content_block_start", index = 0, content_block = { type = "tool_use", id = id, name = "Write" } })
    emit({ type = "assistant", message = { id = "msg_tool_" .. turns, content = { { type = "tool_use", id = id, name = "Write", input = input } } } })
    emit({
        type = "control_request", request_id = "req_" .. turns,
        request = {
            subtype = "can_use_tool", tool_name = "Write", tool_use_id = id, input = input,
            permission_suggestions = { { type = "setMode", mode = "acceptEdits", destination = "session" } },
        },
    })
    local reply
    repeat reply = read() until reply.type == "control_response"
    local answer = reply.response.response
    local allowed = answer.behavior == "allow"
    emit({ type = "user", message = { role = "user", content = { {
        type = "tool_result", tool_use_id = id,
        content = allowed and "File created" or answer.message, is_error = not allowed,
    } } }, tool_use_result = allowed and {
        type = "update", filePath = input.file_path, content = input.content,
        structuredPatch = {
            { oldStart = 1, oldLines = 2, newStart = 1, newLines = 2, lines = { " keep", "-old", "+hi" } },
            { oldStart = 9, oldLines = 1, newStart = 9, newLines = 0, lines = { "-gone" } },
        },
    } or nil })
    say(("behavior=%s always=%s content=%s id=%s"):format(
        answer.behavior, tostring(answer.updatedPermissions ~= nil),
        tostring(answer.updatedInput and answer.updatedInput.content), reply.response.request_id))
    result()
end

-- Asks to use a tool and returns the answer: behavior, updatedInput, message.
local function permission(name, input)
    local id = "toolu_" .. name .. turns
    stream({ type = "message_start", message = { id = "msg_tool_" .. turns } })
    stream({ type = "content_block_start", index = 0, content_block = { type = "tool_use", id = id, name = name } })
    emit({ type = "assistant", message = { id = "msg_tool_" .. turns, content = { { type = "tool_use", id = id, name = name, input = input } } } })
    emit({
        type = "control_request", request_id = "req_" .. turns,
        request = { subtype = "can_use_tool", tool_name = name, tool_use_id = id, input = input },
    })
    local reply
    repeat reply = read() until reply.type == "control_response"
    local answer = reply.response.response
    emit({ type = "user", message = { role = "user", content = { {
        type = "tool_result", tool_use_id = id,
        content = answer.behavior == "allow" and "ok" or answer.message, is_error = answer.behavior ~= "allow",
    } } } })
    return answer
end

local function edit_turn()
    local path = vim.fs.normalize(vim.fn.getcwd()) .. "/calc.lua"
    local answer = permission("Edit", { file_path = path, old_string = "    return a - b", new_string = "    return a + b", replace_all = false })
    local input = answer.updatedInput or {}
    say(("behavior=%s old=[%s] new=[%s]"):format(answer.behavior,
        tostring(input.old_string):gsub("\n", "|"), tostring(input.new_string):gsub("\n", "|")))
    result()
end

local function plan_turn()
    local answer = permission("ExitPlanMode", { plan = "1. Do this\n2. Do that", planFilePath = "/tmp/plan.md" })
    local input = answer.updatedInput or {}
    say(("behavior=%s plan=[%s] file=%s"):format(answer.behavior, tostring(input.plan):gsub("\n", "|"), tostring(input.planFilePath)))
    result()
end

local function slow_turn()
    stream({ type = "message_start", message = { id = "msg_slow_" .. turns } })
    stream({ type = "content_block_start", index = 0, content_block = { type = "text", text = "" } })
    stream({ type = "content_block_delta", index = 0, delta = { type = "text_delta", text = "Starting" } })
    local msg
    repeat msg = read() until msg.type == "control_request" and msg.request.subtype == "interrupt"
    emit({ type = "control_response", response = { subtype = "success", request_id = msg.request_id } })
    result({ subtype = "error_during_execution", is_error = true, result = "[Request interrupted by user]" })
end

local started = false
while true do
    local msg = read()
    if msg.type == "user" then
        turns = turns + 1
        if not started then
            started = true
            emit({ type = "system", subtype = "init", session_id = "fake-session", model = "fake-model",
                permissionMode = argv:match("%-%-permission%-mode (%S+)") or "default" })
        end
        local text = msg.message.content
        if text:find("The build (", 1, true) then
            -- Each such turn "fixes" one thing: the test's build passes
            -- once the file has two lines.
            local f = assert(io.open("fixed", "a"))
            f:write("round\n")
            f:close()
            say("Fixed one.")
            result({ result = "Looked at the errors.\nFixed one." })
        elseif text:find("write", 1, true) then
            write_turn()
        elseif text:find("edit", 1, true) then
            edit_turn()
        elseif text:find("plan", 1, true) then
            plan_turn()
        elseif text:find("slow", 1, true) then
            slow_turn()
        elseif text:find("crash", 1, true) then
            io.stderr:write("boom\n")
            io.stderr:flush()
            os.exit(3)
        elseif text:find("mcpfile", 1, true) then
            local path = argv:match("%-%-mcp%-config (%S+)")
            local f = path and io.open(path, "r")
            say(f and f:read("*a") or "no mcp config")
            if f then f:close() end
            result()
        elseif text:find("argv", 1, true) then
            say(argv)
            result()
        else
            emit({ type = "some_future_kind", value = 1 })
            say("Hello from the fake, turn " .. turns .. ".")
            result()
        end
    elseif msg.type == "control_request" and msg.request.subtype == "set_permission_mode" then
        emit({ type = "system", subtype = "status", permissionMode = msg.request.mode })
    end
end
