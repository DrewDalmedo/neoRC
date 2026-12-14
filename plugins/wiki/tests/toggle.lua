-- lua/neo/plugins/wiki/tests/toggle.lua
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local paths = require("neo.plugins.wiki.paths")

local function cursor()
    return vim.api.nvim_win_get_cursor(0)
end

return function(t)
    local fx = H.fixture()
    H.reset()
    local orig_cwd = vim.fn.getcwd()
    local alpha = fx.wiki .. "/projects/Code/alpha/index.md"
    local main = fx.tmp .. "/Code/alpha/main.txt"

    -- there and back, with nothing written
    H.cd(fx.tmp .. "/Code/alpha")
    vim.cmd("edit main.txt")
    vim.api.nvim_win_set_cursor(0, { 4, 2 })
    local file_buf = vim.api.nvim_get_current_buf()
    t.ok("the toggle goes to the page", wiki.toggle())
    t.eq("the page of the working directory's project", H.current(), alpha)
    t.eq("a new page starts with its title", H.lines(), { "# alpha", "" })
    t.eq("unmodified", vim.bo.modified, false)
    t.eq("with the cursor under the title", cursor(), { 2, 0 })
    t.ok("the page has its keys", vim.fn.maparg("<CR>", "n", false, true).buffer == 1)
    t.ok("the toggle goes back", wiki.toggle())
    t.eq("to the buffer you were in", vim.api.nvim_get_current_buf(), file_buf)
    t.eq("and the cursor's place", cursor(), { 4, 2 })
    t.ok("an untouched page makes no file", not H.exists(alpha))
    t.ok("nor its directories", not H.exists(fx.wiki .. "/projects"))

    -- a note is saved on the way back
    wiki.toggle()
    vim.api.nvim_buf_set_lines(0, 1, -1, false, { "", "remember this", "and this" })
    vim.api.nvim_win_set_cursor(0, { 3, 4 })
    t.eq("typing modifies the page", vim.bo.modified, true)
    wiki.toggle()
    t.eq("back at the file", vim.api.nvim_get_current_buf(), file_buf)
    t.eq("the page was written", vim.fn.readfile(alpha), { "# alpha", "", "remember this", "and this" })
    wiki.toggle()
    t.eq("the page comes back as it was left", { H.current(), cursor() }, { alpha, { 3, 4 } })
    wiki.toggle()

    -- the view is restored, not just the cursor
    local long = {}
    for i = 1, 200 do long[i] = "line " .. i end
    H.write(fx.tmp .. "/Code/alpha/long.txt", long)
    vim.cmd("edit long.txt")
    vim.api.nvim_win_set_cursor(0, { 120, 3 })
    vim.cmd("normal! zt")
    local view = vim.fn.winsaveview()
    wiki.toggle()
    wiki.toggle()
    t.eq("the scroll position comes back", vim.fn.winsaveview().topline, view.topline)
    t.eq("with the cursor", cursor(), { 120, 3 })

    -- a page read afresh opens where you last were in it
    -- (unloaded, not wiped: a wiped buffer's marks go with it, where a
    -- restart would have them back from shada)
    vim.cmd("edit " .. vim.fn.fnameescape(alpha))
    vim.api.nvim_win_set_cursor(0, { 4, 1 })
    vim.cmd("edit " .. vim.fn.fnameescape(main))
    vim.cmd("bdelete " .. vim.fn.bufnr(alpha))
    t.eq("the page's buffer is unloaded", vim.api.nvim_buf_is_loaded(vim.fn.bufnr(alpha)), false)
    wiki.toggle()
    t.eq("a page read afresh opens at its last place", cursor(), { 4, 1 })
    wiki.toggle()

    -- back from wherever the links led
    wiki.toggle()
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "[design](design.md)" })
    vim.api.nvim_win_set_cursor(0, { 5, 2 })
    H.feed("<CR>")
    t.eq("a link from the page stays in the project's directory",
        H.current(), fx.wiki .. "/projects/Code/alpha/design.md")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Design" })
    wiki.toggle()
    t.eq("the toggle returns from a linked page", H.current(), paths.real(main))
    t.eq("having written it", vim.fn.readfile(fx.wiki .. "/projects/Code/alpha/design.md"), { "# Design" })
    wiki.toggle()
    H.clear_notes()
    H.feed("<BS>")
    t.ok("a fresh visit has no link history", H.noted("no page to go back to"))
    wiki.toggle()

    -- :Wiki project is the same toggle; with a name it opens that page
    vim.cmd("Wiki project")
    t.eq(":Wiki project goes to the page", H.current(), alpha)
    vim.cmd("Wiki project")
    t.eq(":Wiki project comes back", H.current(), paths.real(main))
    vim.cmd("Wiki project Pinned/Gamma")
    t.eq(":Wiki project {name} opens that project's page",
        H.current(), fx.wiki .. "/projects/Pinned/Gamma/index.md")
    t.eq("titled by its name", H.lines()[1], "# Gamma")
    wiki.toggle()
    t.eq("and the toggle returns from it", H.current(), paths.real(main))

    -- the index, from the same key's point of view
    vim.cmd("Wiki")
    t.eq(":Wiki from a file opens the index", H.current(), fx.wiki .. "/index.md")
    wiki.toggle()
    t.eq("and the toggle returns from it too", H.current(), paths.real(main))

    -- a working directory that isn't a project
    H.cd(fx.tmp .. "/loose")
    H.clear_notes()
    wiki.toggle()
    t.eq("outside a project the toggle opens the index", H.current(), fx.wiki .. "/index.md")
    t.ok("and says why", H.noted("isn't a project; here is the index"))
    wiki.toggle()
    t.eq("and still comes back", H.current(), paths.real(main))

    -- :lcd counts
    vim.cmd("lcd " .. vim.fn.fnameescape(fx.tmp .. "/Code/beta"))
    wiki.toggle()
    t.eq("the window's own directory decides the project",
        H.current(), fx.wiki .. "/projects/Code/beta/index.md")
    wiki.toggle()
    H.cd(fx.tmp .. "/Code/alpha")

    -- each window has its own place
    vim.cmd("edit " .. vim.fn.fnameescape(main))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local first = vim.api.nvim_get_current_win()
    vim.cmd("split long.txt")
    local second = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_cursor(0, { 50, 0 })
    wiki.toggle()
    vim.api.nvim_set_current_win(first)
    wiki.toggle()
    t.eq("both windows show the page", vim.api.nvim_win_get_buf(first), vim.api.nvim_win_get_buf(second))
    wiki.toggle()
    t.eq("the first returns to its own file", { H.current(), cursor() }, { paths.real(main), { 2, 0 } })
    vim.api.nvim_set_current_win(second)
    wiki.toggle()
    t.eq("the second to its own", { vim.fn.fnamemodify(H.current(), ":t"), cursor() }, { "long.txt", { 50, 0 } })
    vim.cmd("only")

    -- the buffer you came from is gone
    vim.cmd("edit " .. vim.fn.fnameescape(fx.tmp .. "/Code/alpha/temp.txt"))
    local temp = vim.api.nvim_get_current_buf()
    wiki.toggle()
    vim.api.nvim_buf_delete(temp, { force = true })
    H.clear_notes()
    t.eq("with its buffer gone the toggle stays", wiki.toggle(), false)
    t.eq("on the page", H.current(), alpha)
    t.ok("and says so", H.noted("the buffer you came from is gone"))

    -- a page opened some other way goes to the alternate buffer
    H.reset()
    vim.cmd("edit " .. vim.fn.fnameescape(main))
    vim.cmd("edit " .. vim.fn.fnameescape(alpha))
    wiki.toggle()
    t.eq("with nothing remembered, the alternate buffer", H.current(), paths.real(main))
    H.reset()
    vim.cmd("edit " .. vim.fn.fnameescape(alpha))
    H.clear_notes()
    t.eq("with no alternate either, it stays", wiki.toggle(), false)
    t.ok("and says so", H.noted("nowhere to go back to"))

    -- a page that can't be saved keeps you on it
    H.reset()
    vim.cmd("edit " .. vim.fn.fnameescape(main))
    wiki.toggle()
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "unsaved" })
    vim.bo.readonly = true
    H.clear_notes()
    t.eq("a failed save stays on the page", wiki.toggle(), false)
    t.eq("still there", H.current(), alpha)
    t.ok("with the reason", H.noted("couldn't be saved"))
    vim.bo.readonly = false
    wiki.toggle()
    t.eq("once it can be saved the toggle goes back", H.current(), paths.real(main))

    -- from views that aren't files
    H.reset()
    H.cd(fx.tmp .. "/Code/alpha")
    local scratch = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "a", "b", "c" })
    vim.api.nvim_win_set_buf(0, scratch)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    wiki.toggle()
    t.eq("from a scratch buffer to the page", H.current(), alpha)
    wiki.toggle()
    t.eq("and back to it", { vim.api.nvim_get_current_buf(), cursor() }, { scratch, { 3, 0 } })

    -- the keys, in every mode, against a Neovim that takes real keystrokes
    t.child(function(c)
        c.lua([[
            local root, tmp, wiki_dir = ...
            vim.g.mapleader = " "
            require("neo.plugins.projects.store").file = tmp .. "/data/child.json"
            require("neo.plugins.projects").setup({ dirs = { tmp .. "/Code" } })
            require("neo.plugins.wiki").setup({ dir = wiki_dir })
            dofile(root .. "/keybinds/wiki.lua")
            vim.cmd("cd " .. vim.fn.fnameescape(tmp .. "/Code/beta"))
            vim.fn.writefile({ "one", "two" }, "b.txt")
            vim.cmd("edit b.txt")
        ]], t.root, fx.tmp, fx.wiki)
        local function name()
            return c.lua([[return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")]])
        end
        local function at_page()
            return c.lua([[return require("neo.plugins.wiki.paths").is_page(0)]])
        end
        c.keys(" wp")
        t.ok("<leader>wp goes to the page", at_page())
        c.keys(" wp")
        t.eq("<leader>wp comes back", name(), "b.txt")
        c.keys("<C-'>")
        t.ok("<C-'> goes to the page", at_page())
        c.keys("Goa note<C-'>")
        t.eq("<C-'> while inserting comes back", name(), "b.txt")
        t.eq("in Normal mode", c.mode(), "n")
        t.eq("with the note saved", c.lua([[
            local page = require("neo.plugins.wiki.projects").at(vim.fn.getcwd()).path
            return vim.fn.readfile(page)
        ]]), { "# beta", "", "a note" })
        c.keys("ix<C-'>")
        t.ok("<C-'> while inserting goes to the page", at_page())
        t.eq("leaving Insert mode", c.mode(), "n")
        c.keys("<C-'>")
        t.eq("the text typed before it is kept", c.lua([[return vim.api.nvim_get_current_line()]]), "xone")
        c.keys("V<C-'>")
        t.ok("<C-'> from Visual mode goes to the page", at_page())
        t.eq("leaving Visual mode", c.mode(), "n")
        c.keys("<C-'>")
        c.keys(" ww")
        t.eq("<leader>ww opens the index", name(), "index.md")
        c.keys(" wp")
        t.eq("and the toggle returns from it", name(), "b.txt")

        -- from a terminal: one running Neovim, so no shell is needed
        c.lua([[
            local cmd = { vim.v.progpath, "--clean", "--headless" }
            vim.cmd("enew")
            if vim.fn.has("nvim-0.11") == 1 then
                vim.fn.jobstart(cmd, { term = true })
            else
                vim.fn.termopen(cmd)
            end
            vim.cmd("startinsert")
        ]])
        c.settle()
        t.eq("in Terminal mode", c.mode(), "t")
        local term = c.lua([[return vim.api.nvim_get_current_buf()]])
        c.keys("<C-'>")
        t.ok("<C-'> from a terminal goes to the page", at_page())
        t.eq("leaving Terminal mode", c.mode(), "n")
        c.keys("<C-'>")
        t.eq("and back to the terminal's buffer", c.lua([[return vim.api.nvim_get_current_buf()]]), term)
        c.lua([[vim.cmd("bwipeout!")]])
    end)

    H.reset()
    H.cd(orig_cwd)
end
