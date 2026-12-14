-- lua/neo/plugins/claude/tests/flow.lua
-- The whole thing with real keystrokes, against the fake CLI.
return function(t)
    local function has(lines, text)
        for _, line in ipairs(lines) do
            if line:find(text, 1, true) then return true end
        end
        return false
    end

    t.child(function(c)
        local dir = t.dir()
        c.start(dir)
        c.keys(":Claude<CR>")
        t.eq("opening lands in the prompt, typing", c.mode(), "i")
        t.eq("the prompt is its own buffer", c.lua("return vim.api.nvim_buf_get_name(0)"), "claude-prompt://" .. dir)
        t.eq("with the transcript above it",
            c.lua("return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(vim.fn.win_getid(vim.fn.winnr('k'))))"),
            "claude://" .. dir)
        t.eq("nothing runs until a prompt is sent", c.lua("return claude.session().proc == nil"), true)

        c.keys("hello<Esc>:w<CR>")
        c.idle()
        t.eq("a turn", c.transcript(), {
            "You", "", "hello", "",
            "Claude", "", "Hello from the fake, turn 1.", "",
            "  1.2s · $0.01",
        })
        t.ok("the prompt's statusline says what to do",
            c.lua("return vim.api.nvim_eval_statusline(vim.wo.statusline, {}).str"):find("Prompt · :w sends", 1, true))
        t.eq("sending empties the prompt", c.lua("return { vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.modified }"), { { "" }, false })
        t.ok("the statusline shows the model and state",
            c.lua("local w = vim.fn.bufwinid(claude.session().view.buf) return vim.api.nvim_eval_statusline(vim.wo[w].statusline, { winid = w }).str"):find("fake-model · idle", 1, true))

        c.keys(":w<CR>")
        t.eq("an empty prompt isn't sent", { #c.transcript(), c.lua("return notes[#notes]") }, { 9, "claude: write a prompt first" })

        -- <CR> sends too, and the same process takes the next turn.
        c.keys("ccagain<Esc><CR>")
        c.idle()
        t.ok("the second turn used the same process", has(c.transcript(), "turn 2."))
        t.eq("the transcript followed the new text",
            c.lua("local w = vim.fn.bufwinid(claude.session().view.buf) return vim.api.nvim_win_get_cursor(w)[1]"),
            #c.transcript())

        -- Permission: allow from the transcript.
        c.send("write it")
        c.wait("return claude.session():status() == 'needs permission'")
        local lines = c.transcript()
        t.ok("the request waits in the transcript", has(lines, "? Write  hello.txt  (needs permission)"))
        t.ok("with what would be written", has(lines, "    + hi") and has(lines, "    + there"))
        c.keys("<C-w>ka")
        c.idle()
        lines = c.transcript()
        t.ok("a allows, with the input sent back", has(lines, "behavior=allow always=false content=hi"))
        t.ok("and the right request is answered", has(lines, "id=req_3"))
        t.ok("the tool call closes once done", has(lines, "> Write  hello.txt") and not has(lines, "    + hi"))

        -- <Tab> opens it again; <CR> goes to its file.
        c.lua([[
            for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
                if line:find("> Write", 1, true) then vim.api.nvim_win_set_cursor(0, { row, 0 }) end
            end
        ]])
        c.keys("<Tab>")
        t.ok("<Tab> expands a tool call", has(c.transcript(), "    + hi"))
        t.ok("without an edit's own report", not has(c.transcript(), "File created"))
        c.keys("<Tab>")
        t.ok("and collapses it", not has(c.transcript(), "    + hi"))
        c.keys("<CR>")
        t.eq("<CR> opens the tool call's file in a file window",
            c.lua("return vim.fs.normalize(vim.api.nvim_buf_get_name(0))"), dir .. "/hello.txt")
        t.eq("a file window keeps your statusline", c.lua("return vim.wo.statusline == vim.go.statusline"), true)
        t.eq("without taking the transcript's window",
            c.lua("return vim.fn.bufwinid(claude.session().view.buf) ~= -1"), true)

        -- Deny, from anywhere, by command.
        c.send("write more")
        c.wait("return claude.session():status() == 'needs permission'")
        c.keys(":Claude deny<CR>")
        c.idle()
        lines = c.transcript()
        t.ok("deny refuses", has(lines, "behavior=deny"))
        t.ok("and the tool call says so", has(lines, "Write  hello.txt  (denied)"))

        -- Always.
        c.send("write again")
        c.wait("return claude.session():status() == 'needs permission'")
        c.keys(":Claude always<CR>")
        c.idle()
        t.ok("always sends the suggested rules", has(c.transcript(), "behavior=allow always=true"))

        -- A refresh never moves a Visual selection.
        c.send("write once more")
        c.wait("return claude.session():status() == 'needs permission'")
        c.keys("<C-w>kggVj")
        local before = c.transcript()
        c.keys(":<C-u>Claude allow<CR>")
        c.keys("<C-w>kggVj")
        c.lua("claude.session().blocks[1].text = 'changed under you'  require('neo.plugins.claude.ui').draw(claude.session())")
        c.settle()
        t.eq("a redraw waits while you select", c.transcript()[3], before[3])
        c.keys("<Esc>")
        t.eq("and lands when you're done", c.transcript()[3], "changed under you")
        c.idle()
    end)

    t.child(function(c)
        local dir = t.dir()
        c.start(dir, { model = "opus", permission_mode = "plan", args = { "--add-dir", "lib" } })
        c.send("argv please")
        c.idle()
        local lines = table.concat(c.transcript(), "\n")
        t.ok("options reach the command line",
            lines:find("--model opus --permission-mode plan --add-dir lib", 1, true))
        t.ok("the first start resumes nothing", not lines:find("--resume", 1, true))
        t.ok("the statusline shows a mode that isn't the default",
            c.lua("local w = vim.fn.bufwinid(claude.session().view.buf) return vim.api.nvim_eval_statusline(vim.wo[w].statusline, { winid = w }).str"):find("· plan ·", 1, true))

        -- Interrupt.
        c.send("slow one")
        c.wait("return #claude.session().blocks >= 4 and not claude.session().render_queued")
        t.ok("text shows while the turn runs", vim.tbl_contains(c.transcript(), "Starting"))
        t.eq("and the session is working", c.lua("return claude.session():status()"), "working")
        c.keys("<C-c>")
        c.idle()
        t.ok("<C-c> interrupts", vim.tbl_contains(c.transcript(), "  Interrupted"))

        c.keys(":Claude mode acceptEdits<CR>")
        c.wait("return claude.session().mode == 'acceptEdits'")
        t.eq("the mode changes on the running process", c.lua("return claude.session().proc.running"), true)

        -- A crash is shown, and the next prompt resumes the conversation.
        c.send("crash now")
        c.idle()
        lines = table.concat(c.transcript(), "\n")
        t.ok("a crash shows the exit code and stderr", lines:find("claude exited with code 3:\n  boom", 1, true))
        c.send("argv again")
        c.idle()
        lines = table.concat(c.transcript(), "\n")
        t.ok("the next prompt resumes the session", lines:find("--resume fake-session", 1, true))
        t.ok("in the mode you'd set", lines:find("--permission-mode acceptEdits", 1, true))

        -- :Claude new.
        c.keys(":Claude new<CR>")
        c.settle()
        t.eq("new clears the transcript", #c.transcript(), 1)
        t.eq("and stops the process", c.lua("return claude.session().proc == nil and claude.session().id == nil"), true)
        c.keys("<Esc>:Claude continue<CR>")
        c.send("argv third")
        c.idle()
        lines = table.concat(c.transcript(), "\n")
        t.ok("continue picks up the last conversation", lines:find("--continue", 1, true) and not lines:find("--resume", 1, true))

        -- Toggle, and adding context.
        c.keys(":Claude<CR>")
        t.eq("from inside, :Claude closes both windows", c.lua("return #vim.api.nvim_tabpage_list_wins(0)"), 1)
        c.keys(":Claude<CR><Esc>:only<CR>:enew<CR>")
        t.eq("a window that moves on to another buffer is yours again",
            c.lua("return { vim.wo.statusline == vim.go.statusline, vim.wo.fillchars == vim.go.fillchars, vim.w.claude_window }"), { true, true })
        c.lua([[
            local dir = ...
            vim.fn.writefile({ "one", "two", "three" }, dir .. "/notes.lua")
            vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/notes.lua"))
        ]], dir)
        c.keys(":2,3Claude add<CR>")
        t.eq("a range goes in the prompt with its lines",
            c.lua("return vim.api.nvim_buf_get_lines(claude.session().input.buf, 0, -1, false)"),
            { "`notes.lua` lines 2-3:", "", "```lua", "two", "three", "```", "" })
        t.eq("and you're in the prompt, not typing yet",
            { c.lua("return vim.api.nvim_get_current_buf() == claude.session().input.buf"), c.mode() }, { true, "n" })
        c.keys("<C-w>t:Claude add<CR>")
        t.eq("a file is added after what's there",
            c.lua("return vim.list_slice(vim.api.nvim_buf_get_lines(claude.session().input.buf, 0, -1, false), 7)"),
            { "", "`notes.lua`", "" })

        -- Wiping the transcript ends the session.
        c.lua("_G.job = claude.session().proc.id  vim.cmd('bwipeout! ' .. claude.session().view.buf)")
        c.settle()
        t.eq("wiping the transcript stops Claude", c.lua("return vim.fn.jobwait({ job }, 3000)[1] ~= -1"), true)
        t.eq("and the next :Claude starts clean", c.lua("return #claude.session().blocks"), 0)
    end)

    t.child(function(c)
        c.start(t.dir(), { cmd = "no-such-claude-binary" })
        c.send("hello")
        t.ok("a missing CLI is reported", c.lua("return notes[#notes]"):find("isn't installed", 1, true))
        t.eq("and the prompt keeps its text", c.lua("return { vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.modified }"), { { "hello" }, true })
        t.eq("nothing is added to the transcript", #c.transcript(), 1)
    end)
end
