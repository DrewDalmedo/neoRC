-- lua/neo/plugins/claude/tests/results.lua
-- Changes and findings as quickfix and diagnostics, and sending an
-- earlier prompt again.
return function(t)
    local results = require("neo.plugins.claude.results")

    t.eq("a change is one entry per hunk, at its first changed line", results.change_items({
        { path = "/p/a.lua", tool = "Edit", hunks = {
            { newStart = 10, lines = { " a", " b", "-old", "+  new text", " c" } },
            { newStart = 40, lines = { " a", "-gone", " b" } },
            { newStart = 1, lines = { "+top" } },
        } },
        { path = "/p/new.lua", tool = "Write", created = true, hunks = {} },
    }), {
        { filename = "/p/a.lua", lnum = 12, text = "Edit: new text" },
        { filename = "/p/a.lua", lnum = 41, text = "Edit: (removed) gone" },
        { filename = "/p/a.lua", lnum = 1, text = "Edit: top" },
        { filename = "/p/new.lua", lnum = 1, text = "new file" },
    })
    t.eq("no changes, no entries", results.change_items({}), {})

    t.eq("structured findings, with what's missing filled in", results.parse({ structured_output = { findings = {
        { path = "a.c", line = 3, severity = "error", message = "m" },
        { path = "b.c", line = 0, severity = "fatal", message = "n" },
        { path = "c.c", message = 5 },
        "junk",
    } } }), {
        { path = "a.c", line = 3, severity = "error", message = "m" },
        { path = "b.c", line = 1, severity = "warning", message = "n" },
    })
    t.eq("an answer in lines is read the same way", results.parse({ result = table.concat({
        "Findings:", "src/a.c:12: error: null deref", "- `b.c`:3: might overflow", "  c.c:7: info: fyi", "no colon here", "",
    }, "\n") }), {
        { path = "src/a.c", line = 12, severity = "error", message = "null deref" },
        { path = "b.c", line = 3, severity = "warning", message = "might overflow" },
        { path = "c.c", line = 7, severity = "info", message = "fyi" },
    })
    t.eq("nothing found is an empty list", results.parse({ structured_output = { findings = {} }, result = "a.c:1: x" }), {})
    t.ok("a review of a ref says how to see it", results.target({ ref = "main" }):find("git diff main...HEAD", 1, true))
    t.eq("a review of lines names them", results.target({ path = "a.c", first = 2, last = 9 }), "lines 2 to 9 of `a.c`")

    local function has(lines, text)
        for _, line in ipairs(lines) do
            if line:find(text, 1, true) then return true end
        end
        return false
    end

    t.child(function(c)
        local dir = t.dir()
        c.start(dir)
        local function qf()
            return c.lua([[
                local list = vim.fn.getqflist({ title = 1, items = 1 })
                local items = {}
                for i, item in ipairs(list.items) do
                    items[i] = ("%s:%d:%s:%s"):format(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(item.bufnr), ":t"), item.lnum, item.type, item.text)
                end
                return { list.title, items }
            ]])
        end

        -- A turn's changes.
        c.lua("vim.fn.setqflist({}, ' ', { title = 'mine', items = { { text = 'my own list' } } })")
        c.send("hello")
        c.idle()
        t.eq("a turn that changes nothing leaves quickfix alone", qf()[1], "mine")
        c.send("write it")
        c.wait("return claude.session():status() == 'needs permission'")
        c.keys(":Claude allow<CR>")
        c.idle()
        t.eq("a turn's changed hunks go to quickfix",
            qf(), { "Claude: changes", { "hello.txt:2::Write: hi", "hello.txt:9::Write: (removed) gone" } })
        t.ok("and the transcript says so", has(c.transcript(), "2 changes in quickfix (:Claude changes)"))
        c.keys(":colder<CR>")
        t.eq("your own list is still under it", qf()[1], "mine")
        c.send("write again")
        c.wait("return claude.session():status() == 'needs permission'")
        c.keys(":Claude allow<CR>")
        c.idle()
        t.eq("the next turn's changes replace the last, not stack on them",
            c.lua("return { vim.fn.getqflist({ nr = '$' }).nr, vim.fn.getqflist({ title = 1 }).title }"), { 2, "mine" })
        c.keys(":Claude changes<CR>")
        t.eq(":Claude changes opens them", { qf()[1], c.lua("return vim.fn.getqflist({ winid = 1 }).winid ~= 0") },
            { "Claude: changes", true })
        t.eq("without taking you out of where you were",
            c.lua("return vim.bo.buftype ~= 'quickfix'"), true)
        c.keys(":cclose<CR>")

        -- A review.
        c.lua([[
            local dir = ...
            vim.fn.writefile({ "one", "two", "three" }, dir .. "/a.lua")
            vim.fn.writefile({ "x" }, dir .. "/b.lua")
            vim.cmd("wincmd t | edit " .. vim.fn.fnameescape(dir .. "/a.lua"))
        ]], dir)
        local function diags(name)
            return c.lua([[
                local buf = vim.fn.bufnr(...)
                local out = {}
                for _, d in ipairs(vim.diagnostic.get(buf, { namespace = require("neo.plugins.claude.results").ns })) do
                    out[#out + 1] = ("%d:%d:%s"):format(d.lnum, d.severity, d.message)
                end
                table.sort(out)
                return out
            ]], dir .. "/" .. name)
        end
        c.keys(":Claude review<CR>")
        c.wait("return not claude.session().reviewing")
        t.eq("a review's findings go to quickfix, with their kind", qf(), { "Claude: review", {
            "a.lua:2:E:off by one", "a.lua:99:I:past the end", "b.lua:1:W:tools ok",
        } })
        t.eq("and to diagnostics, a line past the end on the last one", diags("a.lua"), { "1:1:off by one", "2:3:past the end" })
        t.eq("a file that isn't open gets none yet", c.lua("return vim.fn.bufloaded(... .. '/b.lua')", dir), 0)
        c.keys(":edit b.lua<CR>")
        t.eq("and gets them when it's opened", diags("b.lua"), { "0:2:tools ok" })
        t.ok("the transcript says what was reviewed", has(c.transcript(), "Reviewing the uncommitted changes in this repository ..."))
        t.ok("and what it found and cost", has(c.transcript(), "Review: 3 findings  $0.02"))

        c.keys(":1,1Claude review<CR>")
        c.wait("return not claude.session().reviewing")
        t.ok("a range reviews those lines of the file", has(c.transcript(), "Reviewing lines 1 to 1 of `b.lua` ..."))
        c.keys(":Claude review a.lua<CR>")
        c.wait("return not claude.session().reviewing")
        t.ok("a file name reviews the file", has(c.transcript(), "Reviewing the file `a.lua` ..."))

        c.keys(":Claude review plain-review<CR>")
        c.wait("return not claude.session().reviewing")
        t.eq("an answer in lines replaces the last findings", { qf(), diags("a.lua"), diags("b.lua") }, {
            { "Claude: review", { "b.lua:1:E:plain one", "c.lua:2:W:also plain" } }, {}, { "0:1:plain one" },
        })
        t.ok("anything else is a ref to compare with", has(c.transcript(), "Reviewing the changes on this branch against `plain-review` ..."))

        c.keys(":Claude findings clear<CR>")
        t.eq(":Claude findings clear removes the diagnostics", diags("b.lua"), {})
        c.keys(":colder<CR>:Claude findings<CR>")
        t.eq(":Claude findings reopens the list", qf()[1], "Claude: review")
        c.keys(":cclose<CR>")

        c.keys(":Claude review fail-review<CR>")
        c.wait("return not claude.session().reviewing")
        t.ok("a failed review says why", c.lua("return notes[#notes]"):find("the review failed (exit 0): no credit", 1, true))
        t.eq("review and findings complete",
            c.lua("return { vim.fn.getcompletion('Claude rev', 'cmdline'), vim.fn.getcompletion('Claude findings ', 'cmdline') }"),
            { { "review" }, { "clear" } })
    end)

    -- An earlier prompt, sent again.
    t.child(function(c)
        local dir = t.dir()
        c.start(dir)
        local function on(text)
            c.lua([[
                local text = ...
                local s = claude.session()
                vim.api.nvim_set_current_win(vim.fn.bufwinid(s.view.buf))
                vim.cmd("stopinsert")
                for row, line in ipairs(vim.api.nvim_buf_get_lines(s.view.buf, 0, -1, false)) do
                    if line == text then vim.api.nvim_win_set_cursor(0, { row, 0 }) end
                end
            ]], text)
            c.settle()
        end
        c.send("hello")
        c.idle()
        c.send("again")
        c.idle()
        c.send("third")
        c.idle()

        on("Hello from the fake, turn 1.")
        c.keys("e")
        t.eq("e needs one of your prompts", c.lua("return notes[#notes]"), "claude: put the cursor on one of your prompts")

        on("again")
        c.keys("e")
        t.eq("e puts the earlier prompt in the prompt buffer", c.lua("return { vim.api.nvim_buf_get_name(0):match('^[^:]+'), vim.api.nvim_buf_get_lines(0, 0, -1, false) }"),
            { "claude-prompt", { "again" } })
        t.ok("and the statusline says where it will be sent from",
            c.lua("return vim.api.nvim_eval_statusline(vim.wo.statusline, {}).str"):find("From an earlier prompt", 1, true))
        c.keys("<C-c>")
        t.eq("<C-c> cancels that", { c.lua("return claude.session().fork == nil"), c.lua("return notes[#notes]") },
            { true, "claude: the prompt will be sent as a new one" })

        on("again")
        c.keys("e")
        c.keys("ccargv instead<Esc>:w<CR>")
        c.idle()
        local lines = c.transcript()
        t.eq("sending it goes on from before that prompt", vim.list_slice(lines, 1, 11), {
            "You", "", "hello", "",
            "Claude", "", "Hello from the fake, turn 1.", "",
            "  1.2s · $0.01", "",
            "You",
        })
        t.eq("with the changed text", lines[13], "argv instead")
        t.ok("as a fork of the conversation at that point",
            has(lines, "--resume fake-session --resume-session-at uuid-1 --fork-session"))
        t.ok("what came after it is gone from the transcript", not has(lines, "turn 3."))

        -- r sends as it was, after asking.
        on("hello")
        c.keys("r")
        c.keys("n")
        t.eq("r asks first, and n keeps everything", #c.transcript(), #lines)
        on("hello")
        c.keys("r")
        c.keys("y")
        c.idle()
        t.eq("r on the first prompt starts over with it", c.transcript(), {
            "You", "", "hello", "",
            "Claude", "", "Hello from the fake, turn 1.", "",
            "  1.2s · $0.01",
        })

        -- Not while Claude is working.
        c.send("slow one")
        c.wait("return #claude.session().blocks >= 5 and not claude.session().render_queued")
        on("hello")
        c.keys("r")
        c.keys("y")
        t.ok("not while Claude is working", c.lua("return notes[#notes]"):find("interrupt it first", 1, true))
        c.keys("<C-c>")
        c.idle()
    end)
end
