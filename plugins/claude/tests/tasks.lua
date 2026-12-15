-- lua/neo/plugins/claude/tests/tasks.lua
-- Wiki checkboxes as tasks, and the wiki context source.
return function(t)
    local tasks = require("neo.plugins.claude.tasks")

    t.eq("a checkbox item is read with its indent, marker, state and text", {
        tasks.parse("- [ ] Fix the parser  "), tasks.parse("  * [x] Done thing"), tasks.parse("3. [ ] Third"),
    }, {
        { indent = "", marker = "-", state = "open", text = "Fix the parser" },
        { indent = "  ", marker = "*", state = "done", text = "Done thing" },
        { indent = "", marker = "3.", state = "open", text = "Third" },
    })
    t.eq("other lines aren't", { tasks.parse("- plain item"), tasks.parse("text [ ] here"), tasks.parse("- [ ] "), tasks.parse("") }, {})

    local page = { "# Alpha", "", "- [ ] First", "  - [ ] Second", "- [x] Third" }
    local wiki = { text = "Second", row = 4 }
    t.eq("ticking puts the note under the item, at its depth",
        { tasks.tick(page, wiki, "2026-12-14: did it (branch claude/second)") },
        { { "# Alpha", "", "- [ ] First", "  - [x] Second", "    - 2026-12-14: did it (branch claude/second)", "- [x] Third" }, 4 })
    t.eq("an item that moved is found by its text",
        select(2, tasks.tick({ "intro", "# Alpha", "", "- [ ] First", "  - [ ] Second" }, wiki, "n")), 5)
    t.eq("one that's gone, or ticked by hand, is left alone",
        { tasks.tick({ "- [x] Second" }, wiki, "n"), tasks.tick({ "- [ ] Other" }, wiki, "n") }, {})
    local prompt = tasks.prompt("Do it", "Code/alpha", page)
    t.ok("the prompt is the task, then the page", prompt:find("^Do it\n\nThis task is a checkbox on the wiki page of the project Code/alpha")
        and prompt:find("```markdown\n# Alpha\n\n- [ ] First", 1, true) and prompt:find("end with one line that says what you did", 1, true))

    t.child(function(c)
        local tmp = t.dir()
        local function same(path) return vim.fs.normalize(path) end
        local project = tmp .. "/Code/alpha"
        vim.fn.mkdir(project, "p")
        vim.fn.mkdir(tmp .. "/loose", "p")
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
        c.start(tmp .. "/loose", { agents_file = tmp .. "/agents.json" })
        c.lua([[
            local tmp = ...
            require("neo.plugins.projects.store").file = tmp .. "/data/projects.json"
            require("neo.plugins.projects").setup({ dirs = { tmp .. "/Code" } })
            require("neo.plugins.wiki").setup({ dir = tmp .. "/wiki" })
        ]], tmp)
        local file = tmp .. "/wiki/projects/Code/alpha/index.md"
        vim.fn.mkdir(vim.fs.dirname(file), "p")
        vim.fn.writefile({ "# Alpha", "", "- [ ] Say hello to the world", "- [x] Old thing", "plain" }, file)

        local ctx = c.lua([[
            local context = require("neo.plugins.claude.context")
            local project, loose = ...
            return { context.get("wiki", context.capture({ root = project })), { context.get("wiki", context.capture({ root = loose })) } }
        ]], project, tmp .. "/loose")
        t.eq("the wiki source is the project's page", { ctx[1][1], ctx[1][3], ctx[1][4], ctx[1][6] },
            { "The wiki page of the project Code/alpha:", "```markdown", "# Alpha", "- [ ] Say hello to the world" })
        t.eq("and a reason outside a project", ctx[2][2], "this directory isn't one of your projects")
        t.eq("wiki and task complete", c.lua("return { vim.fn.getcompletion('Claude add w', 'cmdline'), vim.fn.getcompletion('Claude tas', 'cmdline') }"),
            { { "wiki", "workspace" }, { "task" } })

        c.lua("vim.cmd('edit ' .. vim.fn.fnameescape(...))", file)
        c.lua("vim.cmd('5') vim.cmd('Claude task')")
        t.eq("a line that isn't a checkbox is refused", c.lua("return notes[#notes]"), "claude: the cursor isn't on a checkbox")
        c.lua("vim.cmd('4') vim.cmd('Claude task')")
        t.eq("and so is a ticked one", c.lua("return notes[#notes]"), "claude: that box is ticked already")
        c.lua("vim.cmd('3') vim.cmd('Claude task')")
        c.wait("for _, a in ipairs(require('neo.plugins.claude.registry').list()) do if a.wiki and a.wiki.noted then return true end end return false")
        local agent = c.lua([[
            for _, a in ipairs(require('neo.plugins.claude.registry').list()) do
                if a.wiki then
                    return { a.name, a.branch, a.repo, a.task, a.session.blocks[1].text }
                end
            end
        ]])
        t.eq("the checkbox becomes an agent in a worktree of the page's project, whatever the working directory",
            { agent[1], agent[2], same(agent[3]), agent[4] }, { "say-hello-to", "claude/say-hello-to", project, "Say hello to the world" })
        t.ok("sent the task with the page under it", agent[5]:find("^Say hello to the world\n\nThis task is a checkbox on the wiki page of the project Code/alpha")
            and agent[5]:find("- [x] Old thing", 1, true))
        local today = os.date("%Y-%m-%d")
        t.eq("when its turn ends the box is ticked, with a dated note and the branch, and the page written", {
            vim.fn.readfile(file), c.lua("return vim.bo.modified"),
        }, { {
            "# Alpha", "", "- [x] Say hello to the world",
            ("  - %s: Hello from the fake, turn 1. (branch claude/say-hello-to)"):format(today),
            "- [x] Old thing", "plain",
        }, false })
        local saved = vim.json.decode(table.concat(vim.fn.readfile(tmp .. "/agents.json"), "\n"))
        t.eq("the agent's record keeps where it came from", { same(saved.agents[1].wiki.file), saved.agents[1].wiki.noted }, { file, true })

        -- A page with unsaved edits is changed but not written, and a
        -- page that isn't open is changed on disk.
        vim.fn.writefile({ "- [ ] Another hello" }, tmp .. "/wiki/other.md")
        c.lua("vim.cmd('edit ' .. vim.fn.fnameescape(...))", tmp .. "/wiki/other.md")
        c.lua("vim.cmd('cd ' .. vim.fn.fnameescape(...)) vim.cmd('1') vim.cmd('Claude task')", project)
        c.lua("vim.api.nvim_buf_set_lines(0, 1, 1, false, { 'typed since' })")
        c.wait("local n = 0 for _, a in ipairs(require('neo.plugins.claude.registry').list()) do if a.wiki and a.wiki.noted then n = n + 1 end end return n == 2")
        t.eq("a page that is no project's uses the working directory, and unsaved edits are kept unwritten", {
            c.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), c.lua("return vim.bo.modified"), vim.fn.readfile(tmp .. "/wiki/other.md"),
        }, { {
            "- [x] Another hello", ("  - %s: Hello from the fake, turn 1. (branch claude/another-hello)"):format(today), "typed since",
        }, true, { "- [ ] Another hello" } })
    end)
end
