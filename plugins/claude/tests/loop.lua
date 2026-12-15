-- lua/neo/plugins/claude/tests/loop.lua
-- The build loop, earlier conversations, and what the board's agents cost.
return function(t)
    local client = require("neo.plugins.claude.client")
    local config = require("neo.plugins.claude.config")
    local loop = require("neo.plugins.claude.loop")
    local sessions = require("neo.plugins.claude.sessions")

    -- Options.
    config.setup({ makeprg = "ninja" })
    t.eq("a makeprg string is every project's", loop.makeprg("/work/app"), "ninja")
    -- (real directories: a path that doesn't exist has no one full form
    -- on Windows)
    local work = vim.fs.normalize(vim.uv.fs_realpath(t.dir()))
    for _, dir in ipairs({ "/work/app/src", "/work/other", "/else" }) do vim.fn.mkdir(work .. dir, "p") end
    config.setup({ makeprg = { [work .. "/work"] = "make all", [work .. "/work/app"] = "cargo build" } })
    t.eq("a makeprg table gives the deepest directory's",
        { loop.makeprg(work .. "/work/app/src"), loop.makeprg(work .. "/work/other"), loop.makeprg(work .. "/else") or "none" },
        { "cargo build", "make all", "none" })
    local ignore = loop.ignore_case
    loop.ignore_case = false
    local exact = loop.makeprg(work .. "/WORK/other") or "none"
    loop.ignore_case = true
    t.eq("directories are matched without regard to case where the system does", { exact, loop.makeprg(work .. "/WORK/other") }, { "none", "make all" })
    loop.ignore_case = ignore
    config.setup({})
    t.eq("without the option, Neovim's own makeprg stays", loop.makeprg("/work/app"), nil)
    t.eq("bad options are refused", {
        (pcall(config.setup, { budget = "lots" })), (pcall(config.setup, { fix_rounds = 0 })), (pcall(config.setup, { makeprg = 3 })),
    }, { false, false, false })
    config.setup({})
    local argv = table.concat(client.argv({ cmd = { "claude" } }, { budget = 2.5 }), " ")
    t.ok("a budget becomes --max-budget-usd", argv:find("--max-budget-usd 2.5", 1, true))
    t.ok("and without one the flag is absent", not table.concat(client.argv({ cmd = { "claude" } }, {}), " "):find("budget", 1, true))

    -- Earlier conversations.
    local home = t.dir()
    local saved = vim.env.CLAUDE_CONFIG_DIR
    vim.env.CLAUDE_CONFIG_DIR = home
    t.eq("a directory's conversations are under its name with every other character a dash",
        sessions.dir("/home/me/my.proj_x"):sub(#home + 1):gsub("\\", "/"), "/projects/-home-me-my-proj-x")
    local dir = sessions.dir("/work/app")
    vim.fn.mkdir(dir, "p")
    local function conversation(id, lines, time)
        local encoded = {}
        for _, line in ipairs(lines) do encoded[#encoded + 1] = type(line) == "string" and line or vim.json.encode(line) end
        vim.fn.writefile(encoded, dir .. "/" .. id .. ".jsonl")
        vim.uv.fs_utime(dir .. "/" .. id .. ".jsonl", time, time)
    end
    local now = os.time()
    conversation("aaaa", {
        { type = "queue-operation", content = "ignored" },
        { type = "user", isMeta = true, message = { role = "user", content = "meta" } },
        { type = "user", message = { role = "user", content = "<command-name>/clear</command-name>" } },
        { type = "user", message = { role = "user", content = "Fix the\n  parser" } },
        { type = "user", message = { role = "user", content = "second" } },
    }, now - 7200)
    conversation("bbbb", {
        "not json at all",
        { type = "user", message = { role = "user", content = { { type = "tool_result", content = "x" } } } },
        { type = "user", message = { role = "user", content = { { type = "text", text = "Newer one" } } } },
    }, now - 120)
    conversation("cccc", { { type = "summary" } }, now)
    vim.fn.writefile({ "x" }, dir .. "/notes.txt")
    local list = sessions.list("/work/app")
    t.eq("newest first, each with its first real prompt; ones without a prompt are left out",
        vim.tbl_map(function(s) return { s.id, s.prompt } end, list), { { "bbbb", "Newer one" }, { "aaaa", "Fix the parser" } })
    t.eq("no conversations is an empty list", sessions.list("/nowhere"), {})
    t.eq("ages are short", { sessions.ago(now - 120, now), sessions.ago(now - 7200, now), sessions.ago(now - 200000, now) }, { "2m", "2h", "2d" })
    vim.env.CLAUDE_CONFIG_DIR = saved

    -- The loop, the picker, and the board's total, against the fake.
    t.child(function(c)
        local project = t.dir() .. "/proj"
        vim.fn.mkdir(project, "p")
        project = vim.fs.normalize(vim.uv.fs_realpath(project))
        vim.fn.writefile({ "x" }, project .. "/a.lua")
        -- Fails with one error fewer each time the "fixed" file gains a line.
        vim.fn.writefile({
            "local f = io.open('fixed', 'r')",
            "local n = 0",
            "if f then for _ in f:lines() do n = n + 1 end f:close() end",
            "for i = n + 1, 2 do io.stdout:write(('a.lua:%d: broken thing %d\\n'):format(i, i)) end",
            "os.exit(n >= 2 and 0 or 1)",
        }, project .. "/build.lua")
        local build = ("%s --headless --clean -l build.lua"):format(vim.fn.shellescape(vim.v.progpath))
        c.start(project, { makeprg = build, fix_rounds = 3 })
        c.lua("vim.env.CLAUDE_CONFIG_DIR = ...", home)

        c.lua("vim.cmd('Claude fix')")
        c.wait("return not require('neo.plugins.claude.loop').running(claude.session()) and claude.session():status() == 'idle'")
        local text = table.concat(c.transcript(), "\n")
        if os.getenv("SHOW") then print(text) end
        t.eq("fix sends the errors, builds again, and stops when the build is clean", {
            vim.fn.readfile(project .. "/fixed"), c.lua("return #vim.fn.getqflist()"),
            text:find("fails. Fix these errors. This is round 1 of 3", 1, true) ~= nil,
            text:find("a.lua:1: broken thing 1", 1, true) ~= nil,
            text:find("round 2 of 3", 1, true) ~= nil,
            text:find("The build is clean after 2 rounds", 1, true) ~= nil,
            c.lua("return vim.bo.makeprg"),
        }, { { "round", "round" }, 0, true, true, true, true, "" })
        c.lua("vim.cmd('Claude fix')")
        t.eq("a clean build has nothing to fix", c.lua("return notes[#notes]"), "claude: The build is clean: nothing to fix")

        vim.fn.delete(project .. "/fixed")
        c.lua("vim.cmd('Claude fix 1')")
        c.wait("return not require('neo.plugins.claude.loop').running(claude.session()) and claude.session():status() == 'idle'")
        t.eq("it stops after the rounds it was given, with what's left in quickfix",
            { c.lua("return notes[#notes]"), c.lua("return #vim.fn.getqflist()"), vim.fn.readfile(project .. "/fixed") },
            { "claude: Stopped after 1 round: 1 error left, in quickfix", 1, { "round" } })
        c.lua("vim.cmd('Claude fix stop')")
        t.eq("stopping when nothing runs says so", c.lua("return notes[#notes]"), "claude: no build loop is running")
        t.eq("fix completes stop", c.lua("return vim.fn.getcompletion('Claude fix ', 'cmdline')"), { "stop" })

        -- Offering what Claude edited as anchors.
        vim.fn.writefile({ "y" }, project .. "/b.lua")
        local offered = c.lua([[
            local project = ...
            local store = require("neo.plugins.anchor.store")
            store.file = project .. "-anchor.json"
            store.set(store.root(), { "a.lua" })
            claude.session().edited = { [project .. "/a.lua"] = 5, [project .. "/b.lua"] = 2, [project .. "/build.lua"] = 3, [project .. "/gone.lua"] = 9 }
            return vim.tbl_map(function(item) return { item.stored, item.count } end, claude.anchor_items(claude.session()))
        ]], project)
        t.eq("edited files are offered most-edited first, without anchored and missing ones", offered, { { "build.lua", 3 }, { "b.lua", 2 } })
        c.lua("vim.cmd('Claude anchor')")
        c.lua("vim.wait(150)")
        c.keys("<CR>")
        c.wait("return #require('neo.plugins.anchor.store').get(require('neo.plugins.anchor.store').root()) == 2")
        t.eq("choosing one puts it in the next slot",
            c.lua("local store = require('neo.plugins.anchor.store') return { store.get(store.root()), notes[#notes] }"),
            { { "a.lua", "build.lua" }, "claude: build.lua is in slot 2" })

        -- Earlier conversations of this directory.
        local stored = sessions.dir(project):gsub("^" .. vim.pesc(sessions.config_dir()), home)
        vim.fn.mkdir(stored, "p")
        vim.fn.writefile({ vim.json.encode({ type = "user", message = { role = "user", content = "An old question" } }) }, stored .. "/old-id-1234.jsonl")
        c.lua("vim.cmd('Claude sessions')")
        c.lua("vim.wait(150)")
        c.keys("<CR>")
        c.wait("return claude.session().id == 'old-id-1234'")
        c.send("argv please")
        c.idle()
        t.ok("picking one resumes it with the next prompt", table.concat(c.transcript(), "\n"):find("--resume old-id-1234", 1, true))
    end)

    t.child(function(c)
        local project = t.dir() .. "/repo"
        vim.fn.mkdir(project, "p")
        local function git(...)
            local out = vim.fn.system(vim.list_extend({ "git", "-C", project }, { ... }))
            assert(vim.v.shell_error == 0, out)
        end
        git("init", "-q", "-b", "main")
        git("config", "user.name", "t")
        git("config", "user.email", "t@t")
        vim.fn.writefile({ "x" }, project .. "/a.lua")
        git("add", ".")
        git("commit", "-q", "-m", "one")
        c.start(project, { agents_file = project .. "-agents.json", budget = 1.5 })
        c.keys(":Claude board<CR>")
        c.keys("ione: argv<CR>two: hello<Esc>:w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        c.keys("y")
        c.wait("local b = require('neo.plugins.claude.board') local a = b.agents() return #a == 2 and a[1].session.cost and a[2].session.cost and not a[1].session.busy and not a[2].session.busy")
        c.lua("vim.wait(100)")
        local total = c.lua([[
            local board = require('neo.plugins.claude.board')
            local buf = vim.fn.bufnr('claude://board')
            local shown
            for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
                if mark[4].virt_lines then shown = vim.trim(mark[4].virt_lines[1][1][1]) end
            end
            return { board.total(), shown }
        ]])
        t.eq("the board adds up what its agents cost, under the last line", total, { 0.02, "Total $0.02" })
        local one = c.lua("local a = require('neo.plugins.claude.board').agents()[1] return table.concat(require('neo.plugins.claude.render').render(a.session).lines, '\\n')")
        t.ok("board agents start with the budget", one:find("--max-budget-usd 1.5", 1, true))
        c.send("argv again")
        c.idle()
        t.ok("your own session has no budget", not table.concat(c.transcript(), "\n"):find("budget", 1, true))
    end)
end
