-- lua/neo/plugins/claude/tests/registry.lua
-- Agents and their states, the saved list, the agents picker, the
-- statusline count, and the permission queue.
return function(t)
    local config = require("neo.plugins.claude.config")
    local registry = require("neo.plugins.claude.registry")

    local dir = t.dir()
    config.setup({ agents_file = dir .. "/agents.json" })
    registry.reset()

    local events = 0
    vim.api.nvim_create_autocmd("User", { pattern = "ClaudeAgents", callback = function() events = events + 1 end })
    local function settle()
        vim.wait(50, function() return false end)
    end

    local a = registry.main("/p/one")
    t.eq("a directory's main agent is made once, named after it",
        { registry.main("/p/one") == a, a.id, a.name, a.session.cwd, a.main }, { true, "/p/one", "one", "/p/one", true })
    t.eq("a new agent is idle", registry.state(a), "idle")
    local b = registry.add({ id = "task-1", dir = "/p/two", name = "fix-parser", task = "Fix the parser" })
    settle()
    t.eq("adding agents fires the event once", events, 1)

    a.session.busy = true
    t.eq("working", registry.state(a), "working")
    a.session.pending = { { name = "Bash" } }
    t.eq("needs you wins over working", registry.state(a), "needs you")
    b.session.failed = true
    t.eq("failed", registry.state(b), "failed")
    b.session.failed, b.session.unread = nil, true
    t.eq("done: a turn ended unseen", registry.state(b), "done")
    t.eq("counting by state", { registry.count("needs you"), registry.count("done"), registry.count("idle") }, { 1, 1, 0 })
    t.eq("waiting lists each tool call with its agent",
        vim.tbl_map(function(e) return e.agent.name .. ":" .. e.tool.name end, registry.waiting()), { "one:Bash" })
    registry.touch()
    registry.touch()
    settle()
    t.eq("a change of state fires the event, once however often it's touched", events, 2)
    registry.touch()
    settle()
    t.eq("and no change fires nothing", events, 2)

    -- The saved list.
    a.session.id = "sess-a"
    registry.touch()
    settle()
    local doc = vim.json.decode(table.concat(vim.fn.readfile(dir .. "/agents.json"), "\n"))
    t.eq("agents with a conversation or a task are saved", { doc.version, vim.tbl_map(function(r)
        return ("%s|%s|%s|%s"):format(r.id, r.name, r.dir, tostring(r.session_id or r.task))
    end, doc.agents) }, { 1, { "/p/one|one|/p/one|sess-a", "task-1|fix-parser|/p/two|Fix the parser" } })

    registry.reset()
    t.eq("a later Neovim lists them as saved", vim.tbl_map(function(e)
        return ("%s|%s|%s"):format(e.id, tostring(e.saved), tostring(e.session_id))
    end, registry.list()), { "/p/one|true|sess-a", "task-1|true|nil" })
    local again = registry.main("/p/one")
    t.eq("an agent made here comes first, and isn't listed twice", vim.tbl_map(function(e)
        return e.id .. "|" .. tostring(e.saved)
    end, registry.list()), { "/p/one|nil", "task-1|true" })
    t.eq("a directory's new main agent starts a new conversation", again.session.id, nil)
    registry.remove("task-1")
    registry.reset()
    t.eq("removing an agent takes it out of the file", #registry.list(), 1)
    vim.fn.writefile({ "not json" }, dir .. "/agents.json")
    registry.reset()
    t.eq("a file that doesn't parse is an empty list", registry.list(), {})
    registry.reset()
    config.setup({})

    -- Two agents in one Neovim.
    local one, two = t.dir(), t.dir()
    t.child(function(c)
        c.start(one)
        local function bar()
            return c.lua("return require('neo.plugins.picker.statusline').file()")
        end
        local function has(lines, text)
            for _, line in ipairs(lines) do
                if line:find(text, 1, true) then return true end
            end
            return false
        end
        local function wait_state(d, state)
            c.wait(("local r = require('neo.plugins.claude.registry') return r.state(r.main(%q)) == %q"):format(d, state))
        end
        local function queue()
            return c.lua("return vim.api.nvim_buf_get_lines(vim.fn.bufnr('claude://queue'), 0, -1, false)")
        end
        c.send("write it")
        wait_state(one, "needs you")
        c.settle()
        t.ok("one waiting agent shows on every statusline", bar():find("  1 needs you", 1, true))
        c.lua("vim.cmd('stopinsert') vim.cmd('cd ' .. vim.fn.fnameescape(...))", two)
        c.keys(":Claude<CR>")
        t.eq("opening another directory's agent takes over the windows",
            c.lua("return { #vim.api.nvim_tabpage_list_wins(0), vim.api.nvim_buf_get_name(0) }"), { 3, "claude-prompt://" .. two })
        c.keys("write two<Esc>:w<CR>")
        wait_state(two, "needs you")
        c.settle()
        t.ok("two say so", bar():find("  2 need you", 1, true))

        local items = c.lua("return vim.tbl_map(function(i) return i.display end, claude.agent_items())")
        t.eq("the agents picker lists each with its state",
            { #items, items[1]:match("^needs you  dir%d+") ~= nil, items[2]:match("^needs you  dir%d+") ~= nil }, { 2, true, true })

        c.keys(":Claude queue<CR>")
        local lines = queue()
        t.eq("the queue lists every waiting call, by agent",
            { #lines, lines[1]:match("^dir%d+  Write  hello.txt$") ~= nil, lines[2]:match("^dir%d+  Write  hello.txt$") ~= nil }, { 2, true, true })
        t.eq("and has the focus", c.lua("return vim.api.nvim_buf_get_name(0)"), "claude://queue")
        c.keys("jd")
        wait_state(two, "idle")
        c.settle()
        t.eq("d denies the one under the cursor, and the queue redraws", #queue(), 1)
        t.ok("in its own agent", has(c.lua("return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)", "claude://" .. two), "(denied)"))
        t.ok("the count follows", bar():find("  1 needs you", 1, true))
        c.keys("<CR>")
        t.eq("<CR> goes to that agent's transcript and prompt",
            c.lua("return vim.api.nvim_buf_get_name(0)"), "claude-prompt://" .. one)
        t.ok("with the call opened", has(c.lua("return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)", "claude://" .. one), "    + hi"))

        -- Both at once, from a Visual selection.
        c.lua("vim.cmd('stopinsert') claude.send('write more', require('neo.plugins.claude.registry').main(...).session)", two)
        wait_state(two, "needs you")
        c.keys(":Claude queue<CR>")
        t.eq("two again", #queue(), 2)
        c.keys("ggVja")
        wait_state(one, "idle")
        wait_state(two, "done")
        c.settle()
        t.eq("a on a selection allows them all", queue(), { "Nothing is waiting." })
        t.ok("and the statusline is quiet again", not bar():find("need", 1, true))
        items = c.lua("return vim.tbl_map(function(i) return i.display end, claude.agent_items())")
        t.ok("an agent that finished off screen is done", items[2]:match("^done "))
        c.lua("claude.open_agent(require('neo.plugins.claude.registry').main(...))", two)
        c.settle()
        items = c.lua("return vim.tbl_map(function(i) return i.display end, claude.agent_items())")
        t.ok("until you look at it", items[2]:match("^idle "))

        -- D denies with a reason.
        c.lua("vim.cmd('stopinsert') vim.ui.input = function(_, done) done('not that file') end")
        c.send("write last")
        wait_state(two, "needs you")
        c.keys("<C-w>kD")
        wait_state(two, "idle")
        t.ok("D denies with your reason, which Claude sees",
            c.lua([[
                for _, block in ipairs(require("neo.plugins.claude.registry").main(...).session.blocks) do
                    if block.result == "not that file" then return true end
                end
                return false
            ]], two))
        t.eq("agents and queue complete", c.lua("return { vim.fn.getcompletion('Claude ag', 'cmdline'), vim.fn.getcompletion('Claude q', 'cmdline') }"),
            { { "agents" }, { "queue" } })
    end)

    -- A later Neovim.
    t.child(function(c)
        local three = t.dir()
        c.start(three, { agents_file = one .. "/.agents.json" })
        local items = c.lua("return vim.tbl_map(function(i) return i.display end, claude.agent_items())")
        t.eq("an earlier Neovim's agents are listed as stopped",
            { #items, items[1]:match("^stopped ") ~= nil, items[2]:match("^stopped ") ~= nil }, { 2, true, true })
        c.lua("claude.open_agent(claude.agent_items()[1].agent)")
        c.settle()
        t.eq("opening one shows it, in its own directory", c.lua("return vim.api.nvim_buf_get_name(0)"), "claude-prompt://" .. one)
        c.keys("argv please<Esc>:w<CR>")
        c.wait("local r = require('neo.plugins.claude.registry') local s = r.main(" .. ("%q"):format(one) .. ").session return s:status() == 'idle' and not s.render_queued and #s.blocks > 2")
        local text = table.concat(c.lua("return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)", "claude://" .. one), "\n")
        t.ok("and its next prompt picks the conversation up", text:find("--resume fake-session", 1, true))
        t.ok("saying that the earlier messages aren't shown", text:find("picks up where this agent left off", 1, true))
    end)
end
