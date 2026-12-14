-- lua/neo/plugins/wiki/tests/find.lua
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local find = require("neo.plugins.wiki.find")
local paths = require("neo.plugins.wiki.paths")

local function displays(p)
    local out = {}
    for _, item in ipairs(p.items) do
        out[#out + 1] = item.display
    end
    return out
end

return function(t)
    local fx = H.fixture()
    H.reset()

    -- before there is a wiki
    t.eq("no pages in a wiki that isn't there", find.list(), {})
    t.eq(":Wiki pages with none opens nothing", wiki.pages(), nil)
    t.ok("and says so", H.noted("no pages yet"))
    t.eq(":Wiki grep with no wiki opens nothing", wiki.grep(), nil)

    H.write(fx.wiki .. "/index.md", { "# Index" })
    H.write(fx.wiki .. "/Zebra.md", { "stripes", "a needle here" })
    H.write(fx.wiki .. "/apple.MD", { "fruit" })
    -- names Scope's file scan would skip are projects' names here
    H.write(fx.wiki .. "/projects/Code/build/index.md", { "# build", "", "the needle again" })
    H.write(fx.wiki .. "/projects/vendor/dist/notes.md", { "x" })
    H.write(fx.wiki .. "/projects/Code/alpha/data.txt", { "needle in a text file" })
    H.write(fx.wiki .. "/.git/config.md", { "needle in git" })
    t.eq("every page, by path, ignoring case; no other files, no dot directories", find.list(), {
        "apple.MD",
        "index.md",
        "projects/Code/build/index.md",
        "projects/vendor/dist/notes.md",
        "Zebra.md",
    })

    -- the picker of pages
    local orig_cwd = vim.fn.getcwd()
    H.cd(fx.tmp .. "/Code/alpha")
    vim.cmd("edit main.txt")
    vim.api.nvim_win_set_cursor(0, { 3, 1 })
    local p = wiki.pages()
    t.eq(":Wiki pages lists them", displays(p), find.list())
    p:select(3)
    p:choose()
    t.eq("choosing one opens it", H.current(), fx.wiki .. "/projects/Code/build/index.md")
    t.ok("with a page's keys", vim.fn.maparg("<CR>", "n", false, true).buffer == 1)
    wiki.toggle()
    t.eq("and the toggle returns to where you were",
        { vim.fn.fnamemodify(H.current(), ":t"), vim.api.nvim_win_get_cursor(0) }, { "main.txt", { 3, 1 } })
    vim.cmd("stopinsert")

    -- the search
    p = wiki.grep()
    t.ok(":Wiki grep opens a picker", p and p:valid())
    vim.api.nvim_buf_set_lines(p.ui.prompt_buf, 0, -1, false, { "needle" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = p.ui.prompt_buf })
    vim.wait(5000, function() return p:count() >= 3 end, 20)
    vim.wait(300)
    local hits = {}
    for _, item in ipairs(p.items) do
        hits[#hits + 1] = ("%s:%d"):format(item.rel, item.lnum)
    end
    table.sort(hits)
    t.eq("it searches the wiki, wherever you are", hits,
        { "Zebra.md:2", "projects/Code/alpha/data.txt:1", "projects/Code/build/index.md:3" })
    for i, item in ipairs(p.filtered or p.items) do
        if item.rel == "Zebra.md" then p:select(i) end
    end
    local chosen = p:selection()
    p:choose()
    t.eq("choosing a hit opens its page", H.current(), fx.wiki .. "/" .. chosen.rel)
    t.eq("on its line", vim.api.nvim_win_get_cursor(0)[1], chosen.lnum)
    t.eq("at its column", vim.api.nvim_win_get_cursor(0)[2], chosen.col - 1)
    wiki.toggle()
    t.eq("and the toggle returns from it", vim.fn.fnamemodify(H.current(), ":t"), "main.txt")
    vim.cmd("stopinsert")

    t.ok("the wiki's directory was never the working directory",
        paths.real(vim.fn.getcwd()) == fx.tmp .. "/Code/alpha")
    H.reset()
    H.cd(orig_cwd)
end
