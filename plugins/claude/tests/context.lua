-- lua/neo/plugins/claude/tests/context.lua
-- The context sources and the prompt files, then both through the keys.
return function(t)
    local context = require("neo.plugins.claude.context")
    local prompts = require("neo.plugins.claude.prompts")
    local config = require("neo.plugins.claude.config")

    local dir = t.dir()
    local function file(name, lines)
        local path = dir .. "/" .. name
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile(lines, path)
        return path
    end

    vim.cmd("edit " .. vim.fn.fnameescape(file("src/a.lua", { "one", "two", "three" })))
    local buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].filetype = "lua"
    local ctx = context.capture({ root = dir })

    t.eq("file: the path, relative to the project", context.get("file", ctx), { "`src/a.lua`", "" })
    t.eq("a path outside the project stays absolute", context.relative(dir, "/etc/hosts"), "/etc/hosts")
    t.eq("selection needs lines", { context.get("selection", ctx) }, { nil, "select some lines first" })
    t.eq("selection: the lines in a fence",
        context.get("selection", context.capture({ root = dir, first = 2, last = 3 })),
        { "`src/a.lua` lines 2-3:", "", "```lua", "two", "three", "```", "" })
    t.eq("the default is the file, or the lines of a range",
        { context.default(ctx), context.default(context.capture({ first = 1, last = 1 })) }, { "file", "selection" })
    t.eq("an unknown source says so", { context.get("nope", ctx) }, { nil, "no such context: nope" })

    t.eq("no diagnostics is a reason, not an empty block",
        { context.get("diagnostics", ctx) }, { nil, "this file has no diagnostics" })
    local ns = vim.api.nvim_create_namespace("claude.test")
    vim.diagnostic.set(ns, buf, {
        { lnum = 2, col = 0, message = "unused\nvariable", severity = vim.diagnostic.severity.WARN, source = "luals." },
        { lnum = 0, col = 4, message = "bad thing", severity = vim.diagnostic.severity.ERROR },
    })
    t.eq("diagnostics: path:line: severity: message, in line order", context.get("diagnostics", ctx), {
        "Diagnostics:", "", "```",
        "src/a.lua:1: error: bad thing",
        "src/a.lua:3: warning: unused variable (luals)",
        "```", "",
    })
    vim.cmd("edit " .. vim.fn.fnameescape(file("b.lua", { "x" })))
    local other = vim.api.nvim_get_current_buf()
    vim.diagnostic.set(ns, other, { { lnum = 0, col = 0, message = "elsewhere", severity = vim.diagnostic.severity.HINT } })
    t.eq("workspace: every file's", vim.list_slice(context.get("workspace", context.capture({ root = dir })), 4, 6), {
        "b.lua:1: hint: elsewhere",
        "src/a.lua:1: error: bad thing",
        "src/a.lua:3: warning: unused variable (luals)",
    })

    t.eq("an empty quickfix list is a reason", { context.get("quickfix", ctx) }, { nil, "the quickfix list is empty" })
    vim.fn.setqflist({}, " ", { title = "make", items = {
        { filename = dir .. "/src/a.lua", lnum = 2, text = "expected ')'" },
        { text = "make: *** [all] Error 1" },
        { text = "  " },
    } })
    t.eq("quickfix: entries with their place, and bare lines", context.get("quickfix", ctx), {
        "The quickfix list (make):", "", "```",
        "src/a.lua:2: expected ')'",
        "make: *** [all] Error 1",
        "```", "",
    })

    -- A long list is cut and says so.
    local many = {}
    for i = 1, context.MAX_LINES + 5 do many[i] = { filename = dir .. "/b.lua", lnum = i, text = "e" } end
    vim.fn.setqflist(many, "r")
    local lines = context.get("quickfix", ctx)
    t.eq("a long list is cut, and says by how much", lines[#lines - 2], "... (5 more entries not shown)")

    -- Anchors, from a store of its own.
    local store = require("neo.plugins.anchor.store")
    store.file = dir .. "/anchor.json"
    t.eq("no anchors is a reason", { context.get("anchors", ctx) }, { nil, "this project has no anchors" })
    vim.fn.writefile({ vim.json.encode({ version = 1, projects = { [store.real(dir)] = { "src/a.lua", "", "/etc/hosts" } } }) }, store.file)
    t.eq("anchors: the slots that hold something", context.get("anchors", ctx), { "`src/a.lua`", "`/etc/hosts`", "" })

    -- Git.
    t.eq("diff outside a repository", { context.get("diff", ctx) }, { nil, "this isn't a Git repository" })
    local function git(...)
        local result = vim.fn.system(vim.list_extend({ "git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t" }, { ... }))
        assert(vim.v.shell_error == 0, result)
    end
    git("init", "-q")
    git("add", "b.lua")
    git("commit", "-q", "-m", "one")
    t.eq("a clean tree is a reason", { context.get("diff", ctx) }, { nil, "the working tree has no changes" })
    t.eq("as is nothing staged", { context.get("staged", ctx) }, { nil, "nothing is staged" })
    vim.fn.writefile({ "y" }, dir .. "/b.lua")
    lines = context.get("diff", ctx)
    t.eq("diff: the working tree's changes, as a diff",
        { lines[1], lines[3], vim.tbl_contains(lines, "-x"), vim.tbl_contains(lines, "+y"), lines[#lines - 1] },
        { "The changes in the working tree:", "```diff", true, true, "```" })
    git("add", "b.lua")
    lines = context.get("staged", ctx)
    t.eq("staged: what's in the index", { lines[1], vim.tbl_contains(lines, "+y") }, { "The staged changes:", true })

    -- Prompt files: the project's win over the global ones.
    config.setup({ prompts = dir .. "/global" })
    t.eq("no prompt files is an empty list", prompts.list(dir), {})
    file("global/review.md", { "Review this, globally.", "" })
    file("global/explain.txt", { "Explain:", "", "- briefly", "", "" })
    file(".claude/prompts/review.md", { "Review this project." })
    file(".claude/prompts/.hidden", { "no" })
    t.eq("prompt files, by name, the project's first",
        vim.tbl_map(function(item) return item.name .. ":" .. item.scope end, prompts.list(dir)),
        { "explain:global", "review:project" })
    t.eq("a prompt's lines, without trailing blanks", prompts.get(dir, "explain"), { "Explain:", "", "- briefly", "" })
    t.eq("the project's file wins", prompts.get(dir, "review"), { "Review this project.", "" })
    t.eq("a missing one says so", { prompts.get(dir, "nope") }, { nil, "no prompt file called nope" })
    config.setup({})
    vim.cmd("silent! %bwipeout!")

    -- Through the commands and keys.
    t.child(function(c)
        local project = t.dir()
        c.start(project, { prompts = project .. "/global" })
        c.lua([[
            local dir = ...
            vim.fn.mkdir(dir .. "/global", "p")
            vim.fn.writefile({ "Explain this." }, dir .. "/global/explain.md")
            vim.fn.writefile({ "one", "two", "three" }, dir .. "/notes.lua")
            vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/notes.lua"))
            vim.diagnostic.set(vim.api.nvim_create_namespace("t"), 0, { { lnum = 1, col = 0, message = "wrong" } })
        ]], project)
        local function prompt()
            return c.lua("return vim.api.nvim_buf_get_lines(claude.session().input.buf, 0, -1, false)")
        end
        c.keys(":Claude add diagnostics<CR>")
        t.eq(":Claude add <source> puts it in the prompt", prompt(),
            { "Diagnostics:", "", "```", "notes.lua:2: error: wrong", "```", "" })
        c.keys("<C-w>t:Claude add quickfix<CR>")
        t.eq("a source with nothing says why", c.lua("return notes[#notes]"), "claude: the quickfix list is empty")
        t.eq("and leaves you where you were", c.lua("return vim.fn.expand('%:t')"), "notes.lua")
        t.eq("add completes the sources",
            c.lua("return vim.fn.getcompletion('Claude add d', 'cmdline')"), { "diagnostics", "diff" })
        t.eq("prompt completes the prompt files",
            c.lua("return vim.fn.getcompletion('Claude prompt ', 'cmdline')"), { "explain" })
        c.keys(":Claude prompt explain<CR>")
        t.eq(":Claude prompt adds a prompt file after what's there",
            vim.list_slice(prompt(), 7), { "Explain this.", "" })

        -- The picker, from the prompt: it reads the window you came from.
        c.keys("<C-w>t2GVj<Esc>:Claude<CR><Esc>ggdG")
        c.keys("<C-a>")
        t.ok("<C-a> in the prompt lists sources and prompt files",
            c.lua([[
                local shown = table.concat(vim.tbl_map(function(i) return i.display end, claude.context_items(claude.session())), "\n")
                return shown:find("selection", 1, true) and shown:find("prompt       explain", 1, true) and true
            ]]))
        c.keys("selection<CR>")
        t.eq("picking selection adds the file's last Visual selection", prompt(),
            { "`notes.lua` lines 2-3:", "", "```lua", "two", "three", "```", "" })
        t.eq("and leaves you in the prompt, not typing", { c.lua("return vim.api.nvim_get_current_buf() == claude.session().input.buf"), c.mode() }, { true, "n" })
        c.keys("ggdG")
        c.keys("<C-a>")
        c.keys("explain")
        -- (the picker filters a moment after the last key)
        c.lua("vim.wait(100)")
        c.keys("<CR>")
        t.eq("picking a prompt file adds it", prompt(), { "Explain this.", "" })
    end)

    -- Anchors at the top of a conversation, when asked for.
    t.child(function(c)
        local project = t.dir()
        c.start(project, { anchors = true })
        c.lua([[
            local dir = ...
            local store = require("neo.plugins.anchor.store")
            store.file = dir .. "/anchor.json"
            vim.fn.writefile({ vim.json.encode({ version = 1, projects = { [store.real(dir)] = { "init.lua" } } }) }, store.file)
        ]], project)
        c.send("hello")
        c.idle()
        t.eq("anchors = true starts the conversation with them", vim.list_slice(c.transcript(), 3, 6),
            { "The project's anchored files:", "`init.lua`", "", "hello" })
        c.send("again")
        c.idle()
        local count = 0
        for _, line in ipairs(c.transcript()) do
            if line == "`init.lua`" then count = count + 1 end
        end
        t.eq("once, not with every prompt", count, 1)
    end)
end
