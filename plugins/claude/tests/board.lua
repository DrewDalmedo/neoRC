-- lua/neo/plugins/claude/tests/board.lua
-- Worktrees, the board's reading of its lines, and the board itself.
return function(t)
    local board = require("neo.plugins.claude.board")
    local worktree = require("neo.plugins.claude.worktree")

    local function git(dir, ...)
        local out = vim.fn.system(vim.list_extend({ "git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t" }, { ... }))
        assert(vim.v.shell_error == 0, out)
        return vim.trim(out)
    end
    local function repo()
        local dir = t.dir() .. "/proj"
        vim.fn.mkdir(dir, "p")
        git(dir, "init", "-q", "-b", "main")
        git(dir, "config", "user.name", "t")
        git(dir, "config", "user.email", "t@t")
        vim.fn.writefile({ "one", "two" }, dir .. "/a.lua")
        git(dir, "add", ".")
        git(dir, "commit", "-q", "-m", "one")
        return dir
    end
    local function wait(fn)
        local result
        fn(function(...) result = { ... } end)
        vim.wait(10000, function() return result ~= nil end, 10)
        return unpack(result or {})
    end

    -- Worktrees.
    t.eq("a name becomes a safe slug", { worktree.slug("Fix the Parser!"), worktree.slug("a/b c"), worktree.slug("  ") },
        { "fix-the-parser", "a-b-c", nil })
    t.eq("a worktree lives beside the repository", worktree.path("/home/me/proj", "fix"), "/home/me/proj-claude/fix")

    local root = repo()
    local made = wait(function(done) worktree.create(root, "fix", done) end)
    t.eq("create makes the worktree on a branch of its own",
        { made, vim.fn.isdirectory(root .. "-claude/fix"), git(root .. "-claude/fix", "branch", "--show-current") },
        { { path = root .. "-claude/fix", branch = "claude/fix" }, 1, "claude/fix" })
    local again, err = wait(function(done) worktree.create(root, "fix", done) end)
    t.eq("a name that's taken is refused", { again, err }, { nil, root .. "-claude/fix already exists" })
    local list = wait(function(done) worktree.list(root, done) end)
    t.eq("list reads them from git, the repository first", vim.tbl_map(function(w)
        return ("%s|%s|%s"):format(vim.fs.basename(w.path), w.branch, tostring(w.main))
    end, list), { "proj|main|true", "fix|claude/fix|nil" })
    t.eq("a worktree as made is clean", wait(function(done) worktree.dirty(made.path, done) end), false)
    vim.fn.writefile({ "changed" }, made.path .. "/a.lua")
    t.eq("an edit makes it dirty", wait(function(done) worktree.dirty(made.path, done) end), true)
    local ok, why, dirty = wait(function(done) worktree.remove(root, made, done) end)
    t.eq("remove refuses one with uncommitted changes", { ok, why, dirty, vim.fn.isdirectory(made.path) },
        { nil, "it has uncommitted changes", true, 1 })
    git(made.path, "commit", "-qam", "work")
    local removed, info = wait(function(done) worktree.remove(root, made, done) end)
    t.eq("remove takes a clean one away, and keeps a branch that isn't merged",
        { removed, info, vim.fn.isdirectory(made.path), git(root, "branch", "--list", "claude/fix") ~= "" }, { true, { branch_kept = true }, 0, true })
    made = wait(function(done) worktree.create(root, "tidy", done) end)
    removed, info = wait(function(done) worktree.remove(root, made, done) end)
    t.eq("and deletes one that is", { removed, info, git(root, "branch", "--list", "claude/tidy") }, { true, {}, "" })
    made = wait(function(done) worktree.create(root, "junk", done) end)
    vim.fn.writefile({ "x" }, made.path .. "/new.lua")
    removed = wait(function(done) worktree.remove(root, { path = made.path, branch = made.branch, force = true }, done) end)
    t.eq("force removes one with changes", { removed, vim.fn.isdirectory(made.path) }, { true, 0 })

    -- The board's lines.
    local agents = {
        { name = "fix-parser", task = "Make the parser accept trailing commas" },
        { name = "docs", task = "Update the docs\nfor the new keys" },
    }
    local lines = board.render(agents)
    t.eq("one line per agent, names in a column", lines, {
        "fix-parser  Make the parser accept trailing commas",
        "docs        Update the docs for the new keys",
    })
    t.eq("an empty board is one empty line", board.render({}), { "" })
    local function plan(new_lines)
        local actions, errors = board.plan(agents, new_lines)
        return { vim.tbl_map(board.describe, actions), errors }
    end
    t.eq("saved as it was, nothing happens", plan(lines), { {}, {} })
    t.eq("a new line starts an agent named after its task", plan({ lines[1], lines[2], "Add a :Claude cost command", "" }),
        { { "start  add-a-claude: Add a :Claude cost command" }, {} })
    t.eq("or named as you say", plan({ lines[1], lines[2], "cost: Add a cost command" }),
        { { "start  cost: Add a cost command" }, {} })
    t.eq("a changed task is sent to its agent", plan({ "fix-parser  And objects too", lines[2] }),
        { { "send   fix-parser: And objects too" }, {} })
    t.eq("a deleted line stops its agent", plan({ lines[2] }),
        { { "stop   fix-parser (its worktree and branch stay)" }, {} })
    t.eq("all three at once, sends first and stops last", plan({ "docs  Shorter", "Do a new thing", "Do a new thing" }), { {
        "send   docs: Shorter", "start  do-a-new: Do a new thing", "start  do-a-new-2: Do a new thing",
        "stop   fix-parser (its worktree and branch stay)",
    }, {} })
    t.eq("an agent twice, an emptied task, and a taken name are errors",
        plan({ lines[1], lines[1], "docs", "docs: something" })[2], {
            "line 2: fix-parser is on the board twice",
            "line 3: docs has no task (delete the line to stop it)",
            "line 4: there is already an agent called docs",
        })
    t.eq("reordering lines changes nothing", plan({ lines[2], lines[1] }), { {}, {} })

    local function has(list, text)
        for _, line in ipairs(list) do
            if line:find(text, 1, true) then return true end
        end
        return false
    end

    -- The board itself.
    t.child(function(c)
        local project = repo()
        c.start(project, { agents_file = project .. "-agents.json" })
        local function buf_lines(name)
            return c.lua("return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)", name)
        end
        -- An agent's transcript as it would be drawn: it has no buffer
        -- until it's opened.
        local function transcript_of(name)
            return table.concat(c.lua([[
                for _, agent in ipairs(require("neo.plugins.claude.board").agents()) do
                    if agent.name == ... then return require("neo.plugins.claude.render").render(agent.session).lines end
                end
                return {}
            ]], name), "\n")
        end
        local function states()
            return c.lua([[
                local r = require("neo.plugins.claude.registry")
                local out = {}
                for _, agent in ipairs(require("neo.plugins.claude.board").agents()) do
                    out[#out + 1] = agent.name .. ":" .. (agent.saved and "stopped" or r.state(agent))
                end
                return out
            ]])
        end
        c.keys(":Claude board<CR>")
        t.eq("the board opens empty, in this window", { c.lua("return vim.api.nvim_buf_get_name(0)"), buf_lines("claude://board") },
            { "claude://board", { "" } })
        c.keys("iargv check<CR>docs: Update the docs<Esc>:w<CR>")
        -- (saving asks git first, which takes longer than a keypress
        -- settles, most of all on Windows: wait for what it leads to)
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        t.ok("saving asks first, saying what it will do",
            has(c.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), "start  argv-check: argv check"))
        t.eq("and nothing has started", states(), {})
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        c.keys("y")
        c.wait("local b = require('neo.plugins.claude.board').agents() return #b == 2 and not b[1].session.busy and not b[2].session.busy and b[1].session.id ~= nil and b[2].session.id ~= nil")
        c.settle()
        t.eq("y starts an agent per new line", states(), { "argv-check:done", "docs:done" })
        t.eq("each in a worktree of its own, on its own branch", {
            vim.fn.isdirectory(project .. "-claude/argv-check"), vim.fn.isdirectory(project .. "-claude/docs"),
            git(project .. "-claude/docs", "branch", "--show-current"),
        }, { 1, 1, "claude/docs" })
        t.eq("the board redraws with their names in a column", { buf_lines("claude://board"), c.lua("return vim.bo.modified") },
            { { "argv-check  argv check", "docs        Update the docs" }, false })
        t.ok("with each agent's state drawn in front, not as text", c.lua([[
            local buf = vim.fn.bufnr("claude://board")
            for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
                local text = mark[4].virt_text
                if text and text[1][1]:find("[done]", 1, true) and mark[4].virt_text_pos == "inline" then return true end
            end
            return false
        ]]))
        local transcript = transcript_of("argv-check")
        t.ok("an agent starts in the board's permission mode", transcript:find("--permission-mode acceptEdits", 1, true))
        t.ok("with the task as its first prompt", transcript:find("You\n\nargv check", 1, true))

        -- <CR> opens its transcript.
        c.keys("gg<CR>")
        t.eq("<CR> opens the agent on that line", c.lua("return vim.api.nvim_buf_get_name(0)"), "claude-prompt://" .. project .. "-claude/argv-check")
        c.keys("<Esc>:Claude<CR>")
        t.eq("which makes it read, so idle", states()[1], "argv-check:idle")

        -- A changed task is a follow-up.
        c.lua("vim.cmd('stopinsert') vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr('claude://board')))")
        c.settle()
        c.keys(":2<CR>0wCargv once more<Esc>:w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        t.ok("a changed task is shown as a send", has(c.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), "send   docs: argv once more"))
        c.keys("y")
        c.wait("local b = require('neo.plugins.claude.board').agents()[2] return #b.session.blocks >= 6 and not b.session.busy")
        transcript = transcript_of("docs")
        t.ok("and goes to that agent as its next prompt", transcript:find("You\n\nargv once more", 1, true))
        t.ok("in the same conversation", transcript:find("Hello from the fake, turn 1.", 1, true))

        -- n keeps editing.
        c.keys("ggdd:w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        t.ok("a deleted line is shown as a stop", has(c.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), "stop   argv-check"))
        c.keys("n")
        t.eq("n does nothing and keeps your edit", { #states(), c.lua("return vim.bo.modified") }, { 2, true })
        c.keys(":w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        c.keys("y")
        c.wait("return #require('neo.plugins.claude.board').agents() == 1")
        c.settle()
        t.eq("y stops the agent and takes it off the board", { states(), buf_lines("claude://board") },
            { { "docs:done" }, { "docs  argv once more" } })
        t.eq("its worktree and transcript: one stays, one goes",
            { vim.fn.isdirectory(project .. "-claude/argv-check"), c.lua("return vim.fn.bufnr(...)", "claude://" .. project .. "-claude/argv-check") }, { 1, -1 })

        -- gw: its worktree in Keel.
        c.lua("pcall(function() require('neo.plugins.keel').setup() end)")
        c.keys("gw")
        c.settle()
        t.eq("gw opens a tab page in the agent's worktree", c.lua("return { vim.fn.tabpagenr('$'), vim.fs.normalize(vim.fn.getcwd()) }"),
            { 2, project .. "-claude/docs" })
        c.keys(":tabclose<CR>")

        -- The editor tools, from a worktree.
        c.lua([[
            local project = ...
            vim.cmd("edit " .. vim.fn.fnameescape(project .. "/a.lua"))
            vim.diagnostic.set(vim.api.nvim_create_namespace("t"), 0, { { lnum = 1, col = 0, message = "wrong" } })
            _G.agent_id = require("neo.plugins.claude.board").agents()[1].id
            _G.call = function(name, args) return { require("neo.plugins.claude.mcp").call(name, args, agent_id) } end
        ]], project)
        t.eq("a worktree agent's file is answered from your copy while they're the same",
            c.lua("return call('diagnostics', { path = 'a.lua' })"), { "a.lua:2: error: wrong" })
        vim.fn.writefile({ "one", "two", "three" }, project .. "-claude/docs/a.lua")
        t.eq("and not once they differ", c.lua("return call('diagnostics', { path = 'a.lua' })[2]"),
            "a.lua differs between the user's working tree and your worktree, so Neovim's answers wouldn't fit your copy. It has no diagnostics here.")
    end)

    -- Limits, and a later Neovim.
    t.child(function(c)
        local project = repo()
        c.start(project, { agents_file = project .. "-agents.json", max_agents = 1 })
        c.keys(":Claude board<CR>")
        c.keys("islow one<CR>slow two<Esc>:w<CR>")
        c.wait("return (notes[#notes] or ''):find('working at once', 1, true) ~= nil")
        t.ok("more new agents than max_agents is refused", c.lua("return notes[#notes]"):find("more than 1 agents working at once", 1, true))
        c.keys("Gdd:w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        c.keys("y")
        c.wait("local b = require('neo.plugins.claude.board').agents() return #b == 1 and b[1].session.id ~= nil")
        c.lua("notes = {}")
        c.keys("oanother<Esc>:w<CR>")
        c.wait("return (notes[#notes] or ''):find('max_agents', 1, true) ~= nil")
        t.ok("as is one more while that many are working", c.lua("return notes[#notes]"):find("max_agents", 1, true))
    end)
    t.child(function(c)
        local plain = t.dir()
        c.start(plain)
        c.keys(":Claude board<CR>")
        c.keys("ido a thing<Esc>:w<CR>")
        c.wait("return (notes[#notes] or ''):find('Git repository', 1, true) ~= nil")
        t.ok("outside a repository the board says why it can't start one",
            c.lua("return notes[#notes]"):find("isn't a Git repository", 1, true))
        t.eq("board completes", c.lua("return vim.fn.getcompletion('Claude bo', 'cmdline')"), { "board" })
    end)
end
