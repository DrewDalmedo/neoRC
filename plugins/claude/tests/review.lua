-- lua/neo/plugins/claude/tests/review.lua
-- Changing an edit or a plan before allowing it.
return function(t)
    local review = require("neo.plugins.claude.review")

    local dir = t.dir()
    local path = dir .. "/calc.lua"
    vim.fn.writefile({ "local M = {}", "function M.add(a, b)", "    return a - b", "end", "return M" }, path)
    local function tool(name, input)
        return { name = name, id = "t1", permission = { state = "pending", input = input } }
    end

    local edit = tool("Edit", { file_path = path, old_string = "    return a - b", new_string = "    return a + b", replace_all = false })
    t.eq("an Edit, Write, or plan that's waiting can be opened", {
        review.can(edit), review.can(tool("Write", { file_path = path, content = "x" })),
        review.can(tool("ExitPlanMode", { plan = "p" })), review.can(tool("Bash", { command = "ls" })),
        review.can({ name = "Edit", permission = { state = "allowed", input = edit.permission.input } }),
    }, { true, true, true, false, false })

    local p = review.proposal(edit)
    t.eq("an edit found once is shown as the whole file", { p.whole, p.old[3], p.new, #p.old },
        { true, "    return a - b", { "local M = {}", "function M.add(a, b)", "    return a + b", "end", "return M" }, 5 })
    t.eq("left as proposed, it's allowed as Claude sent it", p.build(p.new), edit.permission.input)
    local mine = vim.deepcopy(p.new)
    mine[1] = "-- mine"
    t.eq("changed anywhere, it's one replacement of the whole file", p.build(mine), {
        file_path = path, replace_all = false,
        old_string = "local M = {}\nfunction M.add(a, b)\n    return a - b\nend\nreturn M\n",
        new_string = "-- mine\nfunction M.add(a, b)\n    return a + b\nend\nreturn M\n",
    })
    t.eq("put back as the file is, it says to deny instead",
        { p.build(p.old) }, { nil, "that's the file as it is now: deny the edit instead" })

    local twice = tool("Edit", { file_path = path, old_string = "M", new_string = "N" })
    p = review.proposal(twice)
    t.eq("text that's there more than once is shown as the two strings", { p.whole, p.old, p.new }, { false, { "M" }, { "N" } })
    t.eq("and only the new string changes", p.build({ "Q", "R" }), { file_path = path, old_string = "M", new_string = "Q\nR" })
    p = review.proposal(tool("Edit", { file_path = dir .. "/gone.lua", old_string = "a", new_string = "b" }))
    t.eq("as is an edit to a file that can't be read", p.whole, false)

    p = review.proposal(tool("Write", { file_path = path, content = "new\ntext\n" }))
    t.eq("a Write is the file against the new text", { p.old[1], p.new }, { "local M = {}", { "new", "text" } })
    t.eq("and sends your text, keeping its final newline", p.build({ "my", "text" }), { file_path = path, content = "my\ntext\n" })
    p = review.proposal(tool("Write", { file_path = dir .. "/new.lua", content = "x" }))
    t.eq("a new file has nothing on the left", { p.old, p.build({ "y" }).content }, { {}, "y" })

    local function has(lines, text)
        for _, line in ipairs(lines) do
            if line:find(text, 1, true) then return true end
        end
        return false
    end

    t.child(function(c)
        local project = t.dir()
        c.start(project)
        c.lua("vim.fn.writefile({ 'local M = {}', 'function M.add(a, b)', '    return a - b', 'end', 'return M' }, ... .. '/calc.lua')", project)
        local function on(text)
            c.lua([[
                local text = ...
                local s = claude.session()
                vim.api.nvim_set_current_win(vim.fn.bufwinid(s.view.buf))
                vim.cmd("stopinsert")
                for row, line in ipairs(vim.api.nvim_buf_get_lines(s.view.buf, 0, -1, false)) do
                    if line:find(text, 1, true) then vim.api.nvim_win_set_cursor(0, { row, 0 }) end
                end
            ]], text)
            c.settle()
        end

        c.send("edit it")
        c.wait("return claude.session():status() == 'needs permission'")
        t.ok("a waiting edit says it can be changed first", has(c.transcript(), "<CR> change it first"))
        on("? Edit")
        c.keys("<CR>")
        t.eq("<CR> on it opens a tab page with the file and Claude's version, in diff mode", c.lua([==[
            local wins = vim.api.nvim_tabpage_list_wins(0)
            return { vim.fn.tabpagenr("$"), #wins, vim.wo[wins[1]].diff, vim.wo[wins[2]].diff,
                vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins[1]), 2, 3, false)[1],
                vim.api.nvim_buf_get_lines(0, 2, 3, false)[1], vim.bo.modifiable, vim.bo[vim.api.nvim_win_get_buf(wins[1])].modifiable,
                vim.bo.filetype, vim.bo.modified }
        ]==]), { 2, 2, true, true, "    return a - b", "    return a + b", true, false, "lua", false })
        t.eq("with the cursor on the change", c.lua("return vim.api.nvim_win_get_cursor(0)[1]"), 3)
        t.ok("and what :w will do above it", c.lua("return vim.wo.winbar"):find(":w allows your version", 1, true))
        c.keys("A -- checked<Esc>ggO-- mine<Esc>:w<CR>")
        c.idle()
        local lines = table.concat(c.transcript(), "\n")
        t.ok(":w allows the edit with your text", lines:find("behavior=allow", 1, true)
            and lines:find("new=[-- mine|local M = {}|function M.add(a, b)|    return a + b -- checked|end|return M|]", 1, true))
        t.ok("as a replacement of the whole file", lines:find("old=[local M = {}|function M.add(a, b)|    return a - b|end|return M|]", 1, true))
        t.eq("and closes the tab page and its buffers", c.lua("vim.wait(50) return { vim.fn.tabpagenr('$'), vim.fn.bufnr('claude-edit://toolu_Edit1') }"), { 1, -1 })

        -- Left waiting, then denied the usual way.
        c.send("edit again")
        c.wait("return claude.session():status() == 'needs permission'")
        on("? Edit")
        c.keys("<CR>")
        c.keys(":tabclose<CR>")
        t.eq("closing it leaves the call waiting", c.lua("return claude.session():status()"), "needs permission")
        c.keys(":Claude deny<CR>")
        c.idle()

        -- Unchanged: as Claude sent it.
        c.send("edit once more")
        c.wait("return claude.session():status() == 'needs permission'")
        on("? Edit")
        c.keys("<CR>")
        c.keys(":w<CR>")
        c.idle()
        lines = c.transcript()
        t.ok(":w without a change allows it as Claude wrote it", has(lines, "old=[    return a - b] new=[    return a + b]"))

        -- A Write.
        c.send("write it")
        c.wait("return claude.session():status() == 'needs permission'")
        on("? Write")
        c.keys("<CR>")
        t.eq("a Write to a new file opens against nothing", c.lua([==[
            local wins = vim.api.nvim_tabpage_list_wins(0)
            return { vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins[1]), 0, -1, false), vim.api.nvim_buf_get_lines(0, 0, -1, false) }
        ]==]), { { "" }, { "hi", "there" } })
        c.keys("ggcchello<Esc>:w<CR>")
        c.idle()
        t.ok("and writes your text", has(c.transcript(), "content=hello"))

        -- A plan.
        c.send("plan it")
        c.wait("return claude.session():status() == 'needs permission'")
        lines = c.transcript()
        t.ok("a waiting plan shows the plan", has(lines, "    1. Do this") and has(lines, "    2. Do that"))
        on("? ExitPlanMode")
        c.keys("<CR>")
        t.eq("<CR> opens the plan to rewrite", c.lua("return { vim.fn.tabpagenr('$'), vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.modified }"),
            { 2, { "1. Do this", "2. Do that" }, false })
        c.keys("Gcc2. Do the other thing<Esc>:w<CR>")
        c.idle()
        t.ok(":w approves the plan as you left it, with the rest of the input kept",
            has(c.transcript(), "behavior=allow plan=[1. Do this|2. Do the other thing] file=/tmp/plan.md"))
        t.eq("and closes its tab page", c.lua("return vim.fn.tabpagenr('$')"), 1)

        c.send("plan again")
        c.wait("return claude.session():status() == 'needs permission'")
        on("? ExitPlanMode")
        c.keys("<CR>")
        c.keys("ggdG:w<CR>")
        t.ok("an empty plan isn't approved", c.lua("return notes[#notes]"):find("an empty plan can't be approved", 1, true))
        t.eq("and stays open", c.lua("return { vim.fn.tabpagenr('$'), claude.session():status() }"), { 2, "needs permission" })
        c.keys("u:tabclose!<CR>")
        c.keys(":Claude allow<CR>")
        c.idle()
        t.ok("a allows a plan as it was", has(c.transcript(), "plan=[1. Do this|2. Do that]"))
    end)
end
