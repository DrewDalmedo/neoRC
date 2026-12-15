-- lua/neo/plugins/claude/tests/render.lua
-- Blocks as lines.
return function(t)
    local Session = require("neo.plugins.claude.session")
    local render = require("neo.plugins.claude.render")

    local s = Session.new({ cwd = "/work" })
    t.eq("an empty session says what to do", #render.render(s).lines, 1)

    s:prompt("fix it\nplease")
    s.blocks[#s.blocks + 1] = { kind = "thinking", text = "hm\nok", open = false }
    s.blocks[#s.blocks + 1] = { kind = "text", text = "" }
    s.blocks[#s.blocks + 1] = { kind = "text", text = "Looking.\r\nNow." }
    local read = { kind = "tool", id = "t1", name = "Read", input = { file_path = "/work/src/a.lua" }, result = "     1\tone\n     2\t\n     3\tthree\n\n<system-reminder>\nfor the model\n</system-reminder>\n", done = true, open = false }
    local bash = { kind = "tool", id = "t2", name = "Bash", input = { command = "make test\nmake lint" }, open = false }
    s.blocks[#s.blocks + 1] = read
    s.blocks[#s.blocks + 1] = bash
    s:notice("1.0s")
    s:prompt("thanks")

    local out = render.render(s)
    t.eq("a conversation", out.lines, {
        "You", "", "fix it", "please", "",
        "Claude", "", "> Thinking", "", "Looking.", "Now.", "",
        "> Read  src/a.lua", "> Bash  make test  …", "",
        "  1.0s", "",
        "You", "", "thanks",
    })
    t.eq("prompt headings are the jump targets", out.heads, { 1, 18 })
    t.eq("rows map to blocks", { out.rows[13] == read, out.rows[14] == bash, out.rows[1], out.rows[3].kind },
        { true, true, nil, "user" })

    read.open, bash.open = true, true
    bash.result, bash.is_error, bash.done = "failed", true, true
    s.blocks[2].open = true
    out = render.render(s)
    t.eq("opened blocks show what's inside", vim.list_slice(out.lines, 8, 21), {
        "v Thinking", "    hm", "    ok", "", "Looking.", "Now.", "",
        "v Read  src/a.lua", "    one", "", "    three",
        "v Bash  make test", "    $ make test", "    $ make lint",
    })
    local edit
    local groups = {}
    for _, mark in ipairs(out.marks) do groups[mark[1] + 1] = mark[2] end
    t.eq("highlights by row", { groups[1], groups[6], groups[20], groups[22] },
        { "ClaudeUser", "ClaudeAssistant", "ClaudeCommand", "ClaudeError" })
    local parts = {}
    for _, mark in ipairs(out.marks) do
        if mark[1] == 18 then parts[#parts + 1] = { out.lines[19]:sub(mark[3] + 1, mark[4]), mark[2] } end
    end
    t.eq("a tool call's marker and name have their own colours", parts, { { "v", "ClaudeDim" }, { "Bash", "ClaudeError" } })
    edit = nil
    for _, line in ipairs(out.lines) do
        if line:find("[\r\n]") then t.ok("no line holds a line break", false) end
    end

    -- Permission: open whatever `open` says, with the diff and the keys.
    s = Session.new({ cwd = "/work" })
    edit = { kind = "tool", id = "e", name = "Edit", open = false,
        input = { file_path = "/elsewhere/b.lua", old_string = "a\nb", new_string = "c" },
        permission = { request_id = "r", state = "pending", suggestions = { {} } } }
    s.blocks[1] = edit
    out = render.render(s)
    t.eq("a waiting edit shows its diff and the keys", out.lines, {
        "Claude", "",
        "? Edit  /elsewhere/b.lua  (needs permission)",
        "    - a", "    - b", "    + c",
        "    a allow · A always allow · d deny · <CR> change it first",
    })
    edit.permission.suggestions = nil
    t.eq("no always without suggested rules", render.render(s).lines[7], "    a allow · d deny · <CR> change it first")
    edit.permission.state = "denied"
    edit.done = true
    edit.permission.state = "pending"
    parts = {}
    for _, mark in ipairs(render.render(s).marks) do
        if mark[1] == 2 then parts[#parts + 1] = { mark[2], mark[3], mark[4] } end
    end
    t.eq("a waiting call's name and state stand out", parts,
        { { "ClaudeDim", 0, 1 }, { "ClaudeAsk", 2, 6 }, { "ClaudeAsk", 24, 44 } })
    edit.permission.state = "denied"
    edit.done = true
    edit.result = "The user denied this."
    t.eq("an edit's result is left out", render.render(s).lines, { "Claude", "", "> Edit  /elsewhere/b.lua  (denied)" })
    edit.open, edit.is_error = true, true
    t.eq("unless it failed", render.render(s).lines[#render.render(s).lines], "    The user denied this.")
    edit.open, edit.is_error, edit.result = false, nil, nil
    t.eq("answered, it closes again", render.render(s).lines, { "Claude", "", "> Edit  /elsewhere/b.lua  (denied)" })

    s.blocks[1] = { kind = "tool", name = "Write", open = true, done = true,
        input = { file_path = "/work/big", content = ("x\n"):rep(100) } }
    out = render.render(s)
    t.eq("long content is cut", { #out.lines, out.lines[#out.lines] }, { 64, "    … 41 more lines" })

    s.blocks[1] = { kind = "tool", name = "AskUserQuestion", open = true, input = { questions = { {
        question = "Which one?", options = { { label = "A", description = "first" }, { label = "B" } },
    } } } }
    t.eq("a question shows its options", render.render(s).lines,
        { "Claude", "", "v AskUserQuestion  Which one?  …", "    Which one?", "      - A: first", "      - B" })

    s.blocks[1] = { kind = "tool", name = "Custom", open = true, done = true, input = { n = 2, list = { 1, 2 }, text = "a\nb" } }
    t.eq("other inputs are listed by key", vim.list_slice(render.render(s).lines, 4),
        { "    list: [1,2]", "    n: 2", "    text:", "      a", "      b" })

    t.eq("paths outside the directory stay whole", render.relative(s, "/workshop/x"), "/workshop/x")
end
