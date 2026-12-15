-- lua/neo/plugins/claude/tests/take.lua
-- Checkpoints, the take view, and finishing an agent.
return function(t)
    local config = require("neo.plugins.claude.config")
    local registry = require("neo.plugins.claude.registry")
    local take = require("neo.plugins.claude.take")
    local worktree = require("neo.plugins.claude.worktree")
    local parse = require("neo.plugins.keel.parse")

    local function git(dir, ...)
        local out = vim.fn.system(vim.list_extend({ "git", "-C", dir }, { ... }))
        assert(vim.v.shell_error == 0, out)
        return vim.trim(out)
    end
    local function repo()
        local dir = t.dir() .. "/proj"
        vim.fn.mkdir(dir, "p")
        git(dir, "init", "-q", "-b", "main")
        git(dir, "config", "user.name", "t")
        git(dir, "config", "user.email", "t@t")
        local lines = {}
        for i = 1, 30 do lines[i] = "line " .. i end
        vim.fn.writefile(lines, dir .. "/a.lua")
        vim.fn.writefile({ "b" }, dir .. "/b.lua")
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
    local function edit(path, changes)
        local lines = vim.fn.readfile(path)
        for row, text in pairs(changes) do lines[row] = text end
        vim.fn.writefile(lines, path)
    end

    config.setup({ agents_file = t.dir() .. "/agents.json" })
    registry.reset()
    local function agent_in(root, name)
        local made = wait(function(done) worktree.create(root, name, done) end)
        return registry.add({ id = "board:" .. made.path, name = name, dir = made.path, worktree = made.path, branch = made.branch, repo = root, task = "do " .. name })
    end

    -- Checkpoints.
    local root = repo()
    local agent = agent_in(root, "fix")
    local base = git(root, "rev-parse", "HEAD")
    t.eq("with nothing changed, a checkpoint is where the worktree already was",
        wait(function(done) take.checkpoint(agent, "first prompt", done) end), base)
    edit(agent.worktree .. "/a.lua", { [2] = "line two", [28] = "line twenty-eight" })
    vim.fn.writefile({ "new" }, agent.worktree .. "/new.lua")
    local first = wait(function(done) take.checkpoint(agent, "Fix the thing\nand more", done) end)
    t.eq("a turn's changes are one commit, named after the prompt, new files included", {
        first ~= base, git(agent.worktree, "log", "-1", "--format=%s"), git(agent.worktree, "status", "--porcelain"),
        git(agent.worktree, "show", "--stat", "--format=", "HEAD"):find("new.lua", 1, true) ~= nil,
    }, { true, "claude: Fix the thing", "", true })
    edit(agent.worktree .. "/b.lua", { [1] = "B" })
    agent.session.blocks = { { kind = "user", text = "Second prompt" } }
    take.turn_ended(agent)
    vim.wait(5000, function() return agent.checkpoints ~= nil end, 10)
    t.eq("the end of a turn records its checkpoint", { #agent.checkpoints, agent.checkpoints[1].prompt }, { 1, "Second prompt" })
    local commits = wait(function(done) take.commits(agent, done) end)
    t.eq("the agent's commits, newest first", vim.tbl_map(function(c) return c.subject end, commits),
        { "claude: Second prompt", "claude: Fix the thing" })

    -- The view's lines.
    local diff = git(root, "diff", "--no-color", "HEAD...claude/fix")
    local files = parse.diff(diff .. "\n")
    local lines, rows, _, left = take.render(files, {}, {})
    t.eq("files and hunks, with the lines of each", { lines[1], lines[2]:match("^  @@ %-1,5 %+1,5 @@") ~= nil, lines[4], lines[5], left },
        { "a.lua", true, "  -line 2", "  +line two", 4 })
    t.eq("each row knows its file and hunk", { rows[1].hunk, rows[4].file.path, rows[4].hunk ~= nil }, { nil, "a.lua", true })

    -- Rewinding.
    t.eq("rewind puts the files back to a checkpoint", {
        wait(function(done) take.rewind(agent, first, done) end),
        vim.fn.readfile(agent.worktree .. "/b.lua"), vim.fn.readfile(agent.worktree .. "/a.lua")[2],
    }, { true, { "b" }, "line two" })

    -- Finishing, each way.
    t.eq("merge stages the agent's work in your branch as one change, and removes the agent", {
        { wait(function(done) take.finish_as(agent, "merge", done) end) },
        git(root, "diff", "--cached", "--name-only"), vim.fn.isdirectory(agent.worktree),
        git(root, "branch", "--list", "claude/fix"), registry.get(agent.id) == nil, git(root, "rev-parse", "HEAD") == base,
    }, { { true, "fix's work is staged in your branch: commit it when you've looked" }, "a.lua\nnew.lua", 0, "", true, true })
    git(root, "commit", "-q", "-m", "take fix")

    agent = agent_in(root, "pick")
    edit(agent.worktree .. "/b.lua", { [1] = "picked" })
    wait(function(done) take.checkpoint(agent, "one", done) end)
    edit(agent.worktree .. "/b.lua", { [2] = "again" })
    t.eq("cherry-pick puts its commits on your branch, uncommitted work included", {
        { wait(function(done) take.finish_as(agent, "pick", done) end) },
        git(root, "log", "-2", "--format=%s"), vim.fn.readfile(root .. "/b.lua"), vim.fn.isdirectory(agent.worktree),
    }, { { true, "pick's commits are on your branch" }, "claude: work in progress\nclaude: one", { "picked", "again" }, 0 })

    agent = agent_in(root, "keep")
    edit(agent.worktree .. "/b.lua", { [1] = "kept" })
    t.eq("keep removes the worktree and leaves the branch, with the work committed", {
        { wait(function(done) take.finish_as(agent, "keep", done) end) },
        vim.fn.isdirectory(agent.worktree), git(root, "show", "claude/keep:b.lua"),
    }, { { true, "kept the branch claude/keep" }, 0, "kept\nagain" })

    agent = agent_in(root, "junk")
    edit(agent.worktree .. "/b.lua", { [1] = "junk" })
    t.eq("discard removes both", {
        { wait(function(done) take.finish_as(agent, "discard", done) end) },
        vim.fn.isdirectory(agent.worktree), git(root, "branch", "--list", "claude/junk"), vim.fn.readfile(root .. "/b.lua")[1],
    }, { { true, "discarded junk" }, 0, "", "picked" })

    agent = agent_in(root, "clash")
    edit(agent.worktree .. "/b.lua", { [1] = "theirs" })
    edit(root .. "/b.lua", { [1] = "mine, uncommitted" })
    local ok, err = wait(function(done) take.finish_as(agent, "merge", done) end)
    t.eq("a merge that can't go through removes nothing",
        { ok, err:find("nothing of the agent's was removed", 1, true) ~= nil, vim.fn.isdirectory(agent.worktree), registry.get(agent.id) ~= nil },
        { nil, true, 1, true })
    registry.reset()

    -- What Windows needs: a failed add leaves nothing, a removal that
    -- failed half way can be finished, and nothing stays in the worktree.
    local blocked = repo()
    vim.fn.writefile({ "in the way" }, blocked .. "-claude")
    local made, why = wait(function(done) worktree.create(blocked, "stuck", done) end)
    t.eq("a worktree that can't be made leaves no branch behind", { made, type(why), git(blocked, "branch", "--list", "claude/stuck") }, { nil, "string", "" })
    vim.fn.delete(blocked .. "-claude")
    made = wait(function(done) worktree.create(blocked, "stuck", done) end)
    t.eq("so the same task can be tried again", made and made.branch, "claude/stuck")
    git(blocked, "branch", "claude/taken")
    local _, taken_why = wait(function(done) worktree.create(blocked, "taken", done) end)
    t.eq("one an earlier agent left is kept too, with how to remove it",
        { taken_why:find("git branch -D claude/taken", 1, true) ~= nil, git(blocked, "branch", "--list", "claude/taken") ~= "" }, { true, true })

    local half = agent_in(blocked, "half")
    edit(half.worktree .. "/b.lua", { [1] = "half" })
    wait(function(done) take.checkpoint(half, "work", done) end)
    -- (what git leaves on Windows when the directory was in use)
    for _, name in ipairs(vim.fn.readdir(half.worktree)) do vim.fn.delete(half.worktree .. "/" .. name, "rf") end
    t.ok("a directory without its .git is a leftover", worktree.leftover(half.worktree))
    t.eq("finishing again after a removal that failed half way works", {
        { wait(function(done) take.finish_as(half, "keep", done) end) },
        vim.fn.isdirectory(half.worktree), git(blocked, "worktree", "list"):find("half", 1, true), git(blocked, "show", "claude/half:b.lua"),
    }, { { true, "kept the branch claude/half" }, 0, nil, "half" })

    local inside = agent_in(blocked, "inside")
    vim.cmd("tabnew")
    vim.cmd("tcd " .. vim.fn.fnameescape(inside.worktree))
    vim.cmd("split")
    vim.cmd("lcd " .. vim.fn.fnameescape(inside.worktree))
    take.leave(inside.worktree, blocked)
    t.eq("a tab page and a window in the worktree are moved to the repository",
        { vim.fs.normalize(vim.fn.getcwd(-1, 0)), vim.fs.normalize(vim.fn.getcwd(0, 0)) }, { blocked, blocked })
    vim.cmd("silent! tabclose!")

    local client = require("neo.plugins.claude.client")
    local fake = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/fake/claude.lua"
    local exited, told
    local proc = client.start({
        argv = { vim.v.progpath, "--headless", "--clean", "-l", fake }, cwd = blocked,
        on_message = function() end, on_exit = function() exited = true end,
    })
    proc.stop(function() told = { exited, proc.running } end)
    vim.wait(10000, function() return told ~= nil end, 10)
    t.eq("stop calls back once the process has gone", told, { true, false })
    told = nil
    proc.stop(function() told = true end)
    vim.wait(1000, function() return told end, 10)
    t.ok("and at once for one that already has", told)
    local saved_count = vim.env.GIT_CONFIG_COUNT
    vim.env.GIT_CONFIG_COUNT = nil
    t.eq("long paths are allowed through git's environment", client.long_path_env(),
        { GIT_CONFIG_COUNT = "1", GIT_CONFIG_KEY_0 = "core.longpaths", GIT_CONFIG_VALUE_0 = "true" })
    vim.env.GIT_CONFIG_COUNT = "2"
    t.eq("after any settings already passed that way", client.long_path_env({ X = "1" }),
        { X = "1", GIT_CONFIG_COUNT = "3", GIT_CONFIG_KEY_2 = "core.longpaths", GIT_CONFIG_VALUE_2 = "true" })
    vim.env.GIT_CONFIG_COUNT = saved_count
    registry.reset()
    config.setup({})

    -- The view, with keys.
    t.child(function(c)
        local project = repo()
        c.start(project, { agents_file = project .. "-agents.json" })
        c.keys(":Claude board<CR>")
        c.keys("ifix: hello there<Esc>:w<CR>")
        c.wait("return vim.api.nvim_win_get_config(0).relative ~= ''")
        c.keys("y")
        c.wait("local b = require('neo.plugins.claude.board').agents() return #b == 1 and b[1].session.id ~= nil and not b[1].session.busy")
        local wt = project .. "-claude/fix"
        edit(wt .. "/a.lua", { [2] = "line two", [28] = "line twenty-eight" })
        edit(wt .. "/b.lua", { [1] = "B" })
        c.keys("gt")
        c.wait("return vim.api.nvim_buf_get_name(0) == 'claude-take://fix' and vim.api.nvim_buf_line_count(0) > 3")
        local function view()
            return c.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)")
        end
        local function row_of(text)
            for row, line in ipairs(view()) do
                if line:find(text, 1, true) then return row end
            end
        end
        local lines = view()
        t.eq("gt on the board opens the agent's work, uncommitted changes included",
            { c.lua("return vim.fn.tabpagenr('$')"), lines[1], row_of("+line two") ~= nil, row_of("+line twenty-eight") ~= nil, row_of("b.lua") ~= nil },
            { 2, "a.lua", true, true, true })
        c.lua("vim.api.nvim_win_set_cursor(0, { ..., 0 })", row_of("+line two"))
        c.keys("a")
        c.wait("return vim.fn.readfile(... .. '/a.lua')[2] == 'line two'", project)
        t.eq("a takes the hunk under the cursor into your working tree, and only that one",
            { vim.fn.readfile(project .. "/a.lua")[28], vim.fn.readfile(project .. "/b.lua")[1], git(project, "diff", "--cached", "--name-only") },
            { "line 28", "b", "" })
        c.wait("for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do if l:find('[taken]', 1, true) then return true end end return false")
        t.ok("and the view marks it taken, folded away", row_of("+line two") == nil)
        c.lua("vim.api.nvim_win_set_cursor(0, { ..., 0 })", row_of("+line twenty-eight"))
        c.keys("d")
        t.ok("d skips a hunk", row_of("[skipped]") ~= nil and row_of("+line twenty-eight") == nil)
        c.keys("A")
        c.wait("return vim.fn.readfile(... .. '/b.lua')[1] == 'B'", project)
        t.eq("A takes what's left, not what you skipped", vim.fn.readfile(project .. "/a.lua")[28], "line 28")
        c.lua("vim.api.nvim_win_set_cursor(0, { ..., 0 })", row_of("[skipped]"))
        c.keys("u")
        t.ok("u brings a skipped hunk back", row_of("+line twenty-eight") ~= nil)
        t.eq("take, finish and rewind complete", c.lua("return { vim.fn.getcompletion('Claude tak', 'cmdline'), vim.fn.getcompletion('Claude fi', 'cmdline'), vim.fn.getcompletion('Claude rew', 'cmdline') }"),
            { { "take" }, { "findings", "finish", "fix" }, { "rewind" } })

        -- Finishing from the view.
        c.lua("_G.agent_proc = require('neo.plugins.claude.board').agents()[1].session.proc")
        -- (a tab page in the worktree, as gw on the board makes)
        c.lua("vim.cmd('tabnew') vim.cmd('tcd ' .. vim.fn.fnameescape(...)) vim.cmd('tabprevious')", wt)
        c.lua("vim.ui.select = function(items, _, done) done(items[3]) end")
        c.keys("gf")
        c.wait("return #require('neo.plugins.claude.board').agents() == 0")
        t.ok("the agent's Claude Code is stopped before its worktree goes", c.lua("return _G.agent_proc.running") == false)
        t.eq("and no tab page is left in it", c.lua([[
            local inside = 0
            for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
                if vim.fn.getcwd(-1, vim.api.nvim_tabpage_get_number(tab)):find("-claude", 1, true) then inside = inside + 1 end
            end
            return inside
        ]]), 0)
        t.eq("gf asks how, and keep leaves the branch without the worktree",
            { vim.fn.isdirectory(wt), git(project, "branch", "--list", "claude/fix") ~= "", c.lua("return notes[#notes]") },
            { 0, true, "claude: kept the branch claude/fix" })
    end)
end
