-- lua/neo/plugins/claude/tests/session.lua
-- The protocol, fed as tables: what each message does to the blocks, and
-- what goes back to Claude.
return function(t)
    local Session = require("neo.plugins.claude.session")

    local function new()
        local session = Session.new({ cwd = "/work" })
        session.sent = {}
        session.out = function(msg) table.insert(session.sent, msg) end
        return session
    end
    local function stream(session, event)
        session:handle({ type = "stream_event", event = event })
    end
    local function kinds(session)
        local out = {}
        for i, block in ipairs(session.blocks) do out[i] = block.kind end
        return out
    end

    -- A prompt and a streamed answer.
    local s = new()
    s:prompt("hello")
    t.eq("a prompt is sent as a user message", s.sent[1].message, { role = "user", content = "hello" })
    t.eq("a prompt makes the session busy", s:status(), "working")
    s:handle({ type = "system", subtype = "init", session_id = "sid", model = "m1", permissionMode = "plan" })
    t.eq("init gives the id, model and mode", { s.id, s.model, s.mode }, { "sid", "m1", "plan" })
    stream(s, { type = "message_start", message = { id = "msg1" } })
    stream(s, { type = "content_block_start", index = 0, content_block = { type = "thinking", thinking = "" } })
    stream(s, { type = "content_block_delta", index = 0, delta = { type = "thinking_delta", thinking = "hm" } })
    stream(s, { type = "content_block_start", index = 1, content_block = { type = "text", text = "" } })
    stream(s, { type = "content_block_delta", index = 1, delta = { type = "text_delta", text = "Hi " } })
    stream(s, { type = "content_block_delta", index = 1, delta = { type = "text_delta", text = "there" } })
    s:handle({ type = "assistant", message = { id = "msg1", content = { { type = "text", text = "Hi there" } } } })
    t.eq("streamed text isn't added again by its finished message", kinds(s), { "user", "thinking", "text" })
    t.eq("deltas join", { s.blocks[2].text, s.blocks[3].text }, { "hm", "Hi there" })
    s:handle({ type = "result", subtype = "success", is_error = false, duration_ms = 1500, total_cost_usd = 0.126, num_turns = 1, session_id = "sid2" })
    t.eq("a result ends the turn", s:status(), "idle")
    t.eq("and leaves a footer", s.blocks[4], { kind = "notice", text = "1.5s · $0.13" })
    t.eq("and the cost and newest id", { s.cost, s.id }, { 0.126, "sid2" })

    -- Without streaming, finished messages are the text.
    s = new()
    s:handle({ type = "assistant", message = { id = "m", content = {
        { type = "thinking", thinking = "plan" }, { type = "text", text = "Done" },
    } } })
    t.eq("an unstreamed message adds its blocks", kinds(s), { "thinking", "text" })
    s:handle({ type = "assistant", parent_tool_use_id = "toolu_x", message = { id = "sub", content = { { type = "text", text = "inner" } } } })
    t.eq("a subagent's messages aren't shown", #s.blocks, 2)
    s:handle({ type = "rate_limit_event" })
    s:handle({ type = "system", subtype = "post_turn_summary" })
    t.eq("unknown messages are ignored", #s.blocks, 2)

    -- A tool call, streamed, then finished, then its result.
    s = new()
    stream(s, { type = "message_start", message = { id = "msg2" } })
    stream(s, { type = "content_block_start", index = 0, content_block = { type = "tool_use", id = "t1", name = "Bash" } })
    stream(s, { type = "content_block_delta", index = 0, delta = { type = "input_json_delta", partial_json = '{"comm' } })
    stream(s, { type = "content_block_delta", index = 0, delta = { type = "input_json_delta", partial_json = 'and":"ls"}' } })
    stream(s, { type = "content_block_stop", index = 0 })
    t.eq("a streamed tool call's input is put together", s.blocks[1].input, { command = "ls" })
    s:handle({ type = "assistant", message = { id = "msg2", content = { { type = "tool_use", id = "t1", name = "Bash", input = { command = "ls -a" } } } } })
    t.eq("the finished message doesn't add it twice", #s.blocks, 1)
    t.eq("and its input is the one that counts", s.blocks[1].input, { command = "ls -a" })
    s:handle({ type = "user", message = { role = "user", content = { { type = "tool_result", tool_use_id = "t1", content = { { type = "text", text = "a" }, { type = "text", text = "b" } } } } } })
    t.eq("a result lands on its tool call", { s.blocks[1].result, s.blocks[1].is_error, s.blocks[1].done }, { "a\nb", false, true })

    -- Permission.
    local function ask(session, id)
        session:handle({ type = "assistant", message = { id = "m" .. id, content = { { type = "tool_use", id = id, name = "Write", input = { file_path = "/work/a", content = "x" } } } } })
        session:handle({ type = "control_request", request_id = "req-" .. id, request = {
            subtype = "can_use_tool", tool_name = "Write", tool_use_id = id,
            input = { file_path = "/work/a", content = "x" },
            permission_suggestions = { { type = "setMode", mode = "acceptEdits" } },
        } })
        return session.tools[id]
    end
    s = new()
    local tool = ask(s, "t1")
    t.eq("a permission request waits on its tool call", { #s.blocks, s:status(), s.pending[1] == tool }, { 1, "needs permission", true })
    t.ok("allowing answers it", s:answer(tool, "allow"))
    t.eq("allow sends the input back", s.sent[1], { type = "control_response", response = {
        subtype = "success", request_id = "req-t1",
        response = { behavior = "allow", updatedInput = { file_path = "/work/a", content = "x" } },
    } })
    t.eq("and nothing is waiting", { #s.pending, tool.permission.state }, { 0, "allowed" })
    t.eq("a second answer does nothing", { s:answer(tool, "deny"), #s.sent }, { false, 1 })

    tool = ask(s, "t2")
    s:answer(tool, "always")
    t.eq("always sends the suggested rules too", s.sent[2].response.response.updatedPermissions, { { type = "setMode", mode = "acceptEdits" } })
    tool = ask(s, "t3")
    s:answer(tool, "deny")
    t.eq("deny says so", s.sent[3].response.response.behavior, "deny")
    t.ok("with a reason", type(s.sent[3].response.response.message) == "string")
    tool = ask(s, "t4")
    s:answer(tool, "allow", { file_path = "/work/a", content = "y", answers = { q = "a" } })
    t.eq("allow can send a changed input", s.sent[4].response.response.updatedInput.answers, { q = "a" })

    tool = ask(s, "t5")
    s:handle({ type = "control_cancel_request", request_id = "req-t5" })
    t.eq("Claude can take a request back", { #s.pending, tool.permission.state }, { 0, "cancelled" })

    s = new()
    s:handle({ type = "control_request", request_id = "r9", request = { subtype = "mcp_message" } })
    t.eq("a request this client can't serve is refused, not left waiting",
        { s.sent[1].response.subtype, s.sent[1].response.request_id }, { "error", "r9" })
    s:handle({ type = "control_request", request_id = "r10", request = { subtype = "can_use_tool", tool_name = "Bash", input = {} } })
    t.eq("a request for an unseen tool call makes its block", { s.blocks[1].name, #s.pending }, { "Bash", 1 })
    s:answer(s.pending[1], "allow")
    t.eq("an empty input goes back as an object", vim.json.encode(s.sent[2].response.response.updatedInput), "{}")

    -- Interrupt, mode, errors, exit.
    s = new()
    t.eq("nothing to interrupt when idle", { s:interrupt(), #s.sent }, { false, 0 })
    s:prompt("go")
    tool = ask(s, "t1")
    t.ok("interrupt while busy", s:interrupt())
    t.eq("as a control request", s.sent[2].request, { subtype = "interrupt" })
    s:handle({ type = "result", subtype = "error_during_execution", is_error = true, result = "interrupted" })
    t.eq("an interrupted turn says so, not as an error", { s.blocks[#s.blocks].text, s.blocks[#s.blocks].error }, { "Interrupted", nil })
    t.eq("and drops what was waiting", { #s.pending, tool.permission.state, s:status() }, { 0, "cancelled", "idle" })
    s:set_mode("plan")
    t.eq("the mode is sent", s.sent[3].request, { subtype = "set_permission_mode", mode = "plan" })
    s:handle({ type = "system", subtype = "status", permissionMode = "acceptEdits" })
    t.eq("and follows what Claude reports", s.mode, "acceptEdits")
    t.ok("request ids differ", s.sent[2].request_id ~= s.sent[3].request_id)

    s = new()
    s:handle({ type = "stream_event", event = { type = "message_start", message = { id = "own" } } })
    t.eq("a turn Claude starts itself is a turn too", s:status(), "working")
    s:handle({ type = "result", subtype = "error_max_turns", is_error = true, errors = { "too many", "turns" } })
    t.eq("an error result shows why", { s.blocks[1].text, s.blocks[1].error, s:status() }, { "too many\nturns", true, "idle" })
    s:handle({ type = "result", subtype = "error_other", is_error = true })
    t.eq("or at least its kind", s.blocks[2].text, "error_other")

    s = new()
    s:exited(0, {})
    t.eq("a quiet exit says nothing", #s.blocks, 0)
    s:prompt("go")
    s:exited(1, { "bad flag", "" })
    t.eq("a failed exit shows stderr", s.blocks[2].text, "claude exited with code 1:\nbad flag")
    t.eq("and nothing is running", s:status(), "idle")

    s.out = nil
    s:prompt("into the void")
    t.ok("sending without a process isn't an error", true)

    s = new()
    s:prompt("x")
    s.id = "sid"
    s:reset()
    t.eq("reset forgets everything", { #s.blocks, s.id, s:status() }, { 0, nil, "idle" })

    -- What the answers rely on: decoded input survives being sent back.
    local round = vim.json.encode(require("neo.plugins.claude.client").decode('{"edits":[],"opts":{},"n":1,"z":null}'))
    t.ok("empty lists and objects round-trip", round:find('"edits":[]', 1, true) and round:find('"opts":{}', 1, true))
end
