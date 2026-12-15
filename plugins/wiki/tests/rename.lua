-- lua/neo/plugins/wiki/tests/rename.lua
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local paths = require("neo.plugins.wiki.paths")
local rename = require("neo.plugins.wiki.rename")

local function raw(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

local function edit(path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
end

-- one line of a page, rewritten
local function one(line, page, was, moves)
    local out, changed = rename.rewrite({ line }, page, was or page, moves)
    return out[1], changed
end

return function(t)
    -- paths relative to the wiki
    t.eq("dirname", rename.dirname("a/b/c.md"), "a/b")
    t.eq("dirname at the top", rename.dirname("c.md"), "")
    t.eq("join", rename.join("a/b", "c.md"), "a/b/c.md")
    t.eq("join up", rename.join("a/b", "../c.md"), "a/c.md")
    t.eq("join from the top", rename.join("a/b", "/c.md"), "c.md")
    t.eq("join with dots", rename.join("a", "./b/../c.md"), "a/c.md")
    t.eq("join out of the wiki", rename.join("a", "../../c.md"), nil)
    t.eq("relpath beside", rename.relpath("a", "a/c.md"), "c.md")
    t.eq("relpath down", rename.relpath("", "a/b/c.md"), "a/b/c.md")
    t.eq("relpath up", rename.relpath("a/b", "c.md"), "../../c.md")
    t.eq("relpath across", rename.relpath("a/b", "a/x/c.md"), "../x/c.md")
    t.eq("relpath to its own directory", rename.relpath("a/b", "a/b"), ".")

    -- links to a page that moved
    local moved = { { from = "notes.md", to = "archive/old notes.md" } }
    t.eq("a link to it follows", one("see [n](notes.md) ok", "index.md", nil, moved),
        "see [n](archive/old%20notes.md) ok")
    t.eq("its heading is kept", one("[n](notes.md#Some-Part)", "index.md", nil, moved),
        "[n](archive/old%20notes.md#Some-Part)")
    t.eq("a link without .md stays without", one("[n](notes#top)", "index.md", nil, moved),
        "[n](archive/old%20notes#top)")
    t.eq("a link from the top stays from the top", one("[n](/notes.md)", "sub/x.md", nil, moved),
        "[n](/archive/old%20notes.md)")
    t.eq("a link from below", one("[n](../notes.md)", "sub/x.md", nil, moved),
        "[n](../archive/old%20notes.md)")
    t.eq("angle brackets give way to an encoded target", one("[n](<notes.md>)", "index.md", nil, moved),
        "[n](archive/old%20notes.md)")
    t.eq("a title is kept", one('[n](notes.md "T") x', "index.md", nil, moved),
        '[n](archive/old%20notes.md "T") x')
    t.eq("every link on a line", one("[a](notes.md) and [b](other.md) and [c](./notes.md)", "index.md", nil, moved),
        "[a](archive/old%20notes.md) and [b](other.md) and [c](archive/old%20notes.md)")
    for _, line in ipairs({ "[o](other.md)", "[u](https://example.com/notes.md)", "[h](#notes.md)", "[e]()",
        "[x](~/notes.md)", "[d](C:/notes.md)", "[out](../../notes.md)", "notes.md", "[n][notes.md]",
        "[n](notes.mdx)", "[n](sub/notes.md)" }) do
        local out, changed = one(line, "index.md", nil, moved)
        t.eq("left alone: " .. line, { out, changed }, { line, false })
    end

    -- links in a page that moved
    local page, was = "archive/old notes.md", "notes.md"
    t.eq("its link to a page that stayed", one("[o](sub/other.md)", page, was, moved), "[o](../sub/other.md)")
    t.eq("its link to the index", one("[i](index.md#x)", page, was, moved), "[i](../index.md#x)")
    t.eq("its link from the top needs nothing", one("[i](/index.md)", page, was, moved), "[i](/index.md)")
    t.eq("its link to itself", one("[me](notes.md)", page, was, moved), "[me](old%20notes.md)")
    t.eq("its link to a heading of its own", one("[me](#part)", page, was, moved), "[me](#part)")

    -- a directory that moved
    local dir_moved = { { from = "projects/Code/alpha", to = "projects/Code/alpha2" } }
    t.eq("a link into it follows", one("[a](projects/Code/alpha/index.md)", "index.md", nil, dir_moved),
        "[a](projects/Code/alpha2/index.md)")
    t.eq("a link to the directory follows", one("[a](projects/Code/alpha/)", "index.md", nil, dir_moved),
        "[a](projects/Code/alpha2/)")
    t.eq("a directory with a longer name isn't it", one("[a](projects/Code/alphabet/index.md)", "index.md", nil, dir_moved),
        "[a](projects/Code/alphabet/index.md)")
    t.eq("links inside it are right as they are",
        one("[d](design.md) [s](sub/x.md)", "projects/Code/alpha2/index.md", "projects/Code/alpha/index.md", dir_moved),
        "[d](design.md) [s](sub/x.md)")
    t.eq("its links out are right as they are",
        one("[b](../beta/index.md)", "projects/Code/alpha2/index.md", "projects/Code/alpha/index.md", dir_moved),
        "[b](../beta/index.md)")

    -- two pages changing places
    local swap = { { from = "a.md", to = "b.md" }, { from = "b.md", to = "a.md" } }
    t.eq("a swap turns each link once", one("[a](a.md) [b](b.md)", "index.md", nil, swap), "[a](b.md) [b](a.md)")

    -- :Wiki rename
    local fx = H.fixture()
    H.reset()
    local w = fx.wiki
    H.write(w .. "/index.md", { "# Index", "[n](notes.md) and [t](notes#top) and [o](sub/other.md)" })
    H.write(w .. "/notes.md", { "# Notes", "[o](sub/other.md) [i](index.md)" })
    H.write(w .. "/sub/other.md", { "[n](../notes.md)", "[r](/notes.md)" })
    local f = assert(io.open(w .. "/dos.md", "wb"))
    f:write("first\r\n[n](notes.md)\r\nlast\r\n")
    f:close()
    H.write(w .. "/taken.md", { "x" })

    edit(w .. "/index.md")
    H.clear_notes()
    vim.cmd("Wiki rename elsewhere")
    t.ok("the index keeps its name", H.noted("the index keeps its name") and H.exists(w .. "/index.md"))
    edit(fx.tmp .. "/Code/alpha/main.txt")
    vim.cmd("Wiki rename x")
    t.ok("only a page can be renamed", H.noted("not a wiki page"))

    edit(w .. "/sub/other.md")
    local other_buf = vim.api.nvim_get_current_buf()
    edit(w .. "/notes.md")
    local notes_buf = vim.api.nvim_get_current_buf()
    H.clear_notes()
    vim.cmd("Wiki rename taken")
    t.ok("a name in use is refused", H.noted("taken.md already exists") and H.exists(w .. "/notes.md"))
    vim.cmd("Wiki rename notes.md")
    t.ok("its own name is refused", H.noted("that is its name already"))
    vim.cmd("Wiki rename ../../out")
    t.ok("a name outside the wiki is refused", H.noted("isn't a page in the wiki"))

    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "# Notes, edited" })
    H.clear_notes()
    vim.cmd("Wiki rename archive/old notes")
    local new = w .. "/archive/old notes.md"
    t.ok("the page is at its new name", H.exists(new) and not H.exists(w .. "/notes.md"))
    t.eq("the buffer has it too", { vim.api.nvim_get_current_buf(), H.current() }, { notes_buf, new })
    t.eq("unsaved changes were saved first", vim.fn.readfile(new)[1], "# Notes, edited")
    t.eq("its own links still lead where they did", vim.fn.readfile(new)[2], "[o](../sub/other.md) [i](../index.md)")
    t.eq("the buffer shows them", H.lines()[2], "[o](../sub/other.md) [i](../index.md)")
    t.eq("and isn't left modified", vim.bo.modified, false)
    t.eq("links to it follow, on disk", vim.fn.readfile(w .. "/index.md")[2],
        "[n](archive/old%20notes.md) and [t](archive/old%20notes#top) and [o](sub/other.md)")
    t.eq("and in an open buffer, which is written",
        { vim.api.nvim_buf_get_lines(other_buf, 0, -1, false), vim.bo[other_buf].modified, vim.fn.readfile(w .. "/sub/other.md") },
        { { "[n](../archive/old%20notes.md)", "[r](/archive/old%20notes.md)" }, false,
            { "[n](../archive/old%20notes.md)", "[r](/archive/old%20notes.md)" } })
    t.eq("a dos file keeps its line endings", raw(w .. "/dos.md"),
        "first\r\n[n](archive/old%20notes.md)\r\nlast\r\n")
    t.ok("and says what it did", H.noted("renamed notes.md to archive/old notes.md; updated the links in 4 pages"))
    t.eq("the page keeps its keys", vim.fn.maparg("<CR>", "n", false, true).buffer, 1)
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    H.feed("<CR>")
    t.eq("and its links work from where it is now", H.current(), w .. "/sub/other.md")
    H.feed("<BS>")

    -- a buffer with changes of yours gets the new links and keeps them unsaved
    vim.api.nvim_buf_set_lines(other_buf, 2, 2, false, { "mine, unsaved" })
    vim.cmd("Wiki rename /back.md")
    t.eq("a name from the wiki's top", H.current(), w .. "/back.md")
    t.eq("a modified buffer gets the links", vim.api.nvim_buf_get_lines(other_buf, 0, -1, false),
        { "[n](../back.md)", "[r](/back.md)", "mine, unsaved" })
    t.eq("stays modified", vim.bo[other_buf].modified, true)
    t.eq("and isn't written", #vim.fn.readfile(w .. "/sub/other.md"), 2)
    vim.api.nvim_buf_call(other_buf, function() vim.cmd("silent write") end)

    -- the name is asked for when none is given
    local saved_input = vim.ui.input
    local asked
    vim.ui.input = function(opts, cb)
        asked = opts
        cb("asked")
    end
    vim.cmd("Wiki rename")
    vim.ui.input = saved_input
    t.eq("with no name it asks, offering the current one", asked.default, "back.md")
    t.eq("and renames to the answer", H.current(), w .. "/asked.md")

    -- a page not written yet can be renamed too
    edit(w .. "/unwritten.md")
    vim.cmd("Wiki rename written")
    t.ok("a page not on disk yet is written under its new name",
        H.exists(w .. "/written.md") and not H.exists(w .. "/unwritten.md"))

    -- moved(): things moved by something else
    H.reset()
    H.write(w .. "/index.md", { "[a](docs/a.md) [b](docs/deep/b.md) [x](one.md) [y](two.md)" })
    H.write(w .. "/docs/a.md", { "[b](deep/b.md) [i](../index.md)" })
    H.write(w .. "/docs/deep/b.md", { "[a](../a.md)" })
    H.write(w .. "/one.md", { "1" })
    H.write(w .. "/two.md", { "2" })
    edit(w .. "/docs/a.md")
    local a_buf = vim.api.nvim_get_current_buf()
    vim.uv.fs_rename(w .. "/docs", w .. "/manual")
    H.clear_notes()
    t.eq("a moved directory: one page's links change", rename.moved({ { from = w .. "/docs", to = w .. "/manual" } }), 1)
    t.eq("links into it follow", vim.fn.readfile(w .. "/index.md")[1],
        "[a](manual/a.md) [b](manual/deep/b.md) [x](one.md) [y](two.md)")
    t.eq("links within it are untouched", vim.fn.readfile(w .. "/manual/deep/b.md"), { "[a](../a.md)" })
    t.ok("it says so", H.noted("updated the links in 1 page"))
    t.eq("moved() leaves buffers' names to whoever moved the files",
        paths.real(vim.api.nvim_buf_get_name(a_buf)), w .. "/docs/a.md")
    vim.cmd("bwipeout! " .. a_buf)

    vim.uv.fs_rename(w .. "/one.md", w .. "/tmp.md")
    vim.uv.fs_rename(w .. "/two.md", w .. "/one.md")
    vim.uv.fs_rename(w .. "/tmp.md", w .. "/two.md")
    rename.moved({ { from = w .. "/one.md", to = w .. "/two.md" }, { from = w .. "/two.md", to = w .. "/one.md" } })
    t.eq("two pages that changed places", vim.fn.readfile(w .. "/index.md")[1],
        "[a](manual/a.md) [b](manual/deep/b.md) [x](two.md) [y](one.md)")

    H.clear_notes()
    t.eq("a move outside the wiki is nothing to it",
        rename.moved({ { from = fx.tmp .. "/loose/a.txt", to = fx.tmp .. "/loose/b.txt" } }), 0)
    t.eq("a move out of the wiki is left alone",
        rename.moved({ { from = w .. "/gone.md", to = fx.tmp .. "/loose/gone.md" } }), 0)
    t.eq("and nothing is said", #H.notes, 0)

    -- a project renamed: its notes follow
    H.write(w .. "/projects/Code/alpha/index.md", { "# alpha", "[d](design.md)" })
    H.write(w .. "/projects/Code/alpha/design.md", { "[up](index.md) [b](../beta/index.md)" })
    H.write(w .. "/projects/Code/beta/index.md", { "[a](../alpha/index.md)" })
    H.write(w .. "/index.md", { "[mine](projects/Code/alpha/design.md)" })
    edit(w .. "/projects/Code/alpha/design.md")
    local design_buf = vim.api.nvim_get_current_buf()
    vim.uv.fs_rename(fx.tmp .. "/Code/alpha", fx.tmp .. "/Code/alpha2")
    H.clear_notes()
    rename.moved({ { from = fx.tmp .. "/Code/alpha", to = fx.tmp .. "/Code/alpha2" } })
    t.ok("a renamed project's notes move with it",
        H.exists(w .. "/projects/Code/alpha2/index.md") and not H.exists(w .. "/projects/Code/alpha"))
    t.ok("and it says so", H.noted("the notes of alpha are now alpha2's"))
    t.eq("an open page of it takes its new name",
        paths.real(vim.api.nvim_buf_get_name(design_buf)), w .. "/projects/Code/alpha2/design.md")
    t.eq("links to its pages follow", vim.fn.readfile(w .. "/index.md"), { "[mine](projects/Code/alpha2/design.md)" })
    t.eq("from its neighbours too", vim.fn.readfile(w .. "/projects/Code/beta/index.md"), { "[a](../alpha2/index.md)" })
    t.eq("its own links stay", vim.fn.readfile(w .. "/projects/Code/alpha2/design.md"),
        { "[up](index.md) [b](../beta/index.md)" })
    H.cd(fx.tmp .. "/Code/alpha2")
    edit(fx.tmp .. "/Code/alpha2/main.txt")
    wiki.toggle()
    t.eq("the toggle finds the notes under the new name", H.lines(), { "# alpha", "[d](design.md)" })
    wiki.toggle()

    -- notes already under the new name: nothing is overwritten
    -- (out of the directory first: Windows renames none that is in use)
    H.cd(fx.tmp .. "/loose")
    vim.uv.fs_rename(fx.tmp .. "/Code/alpha2", fx.tmp .. "/Code/beta2")
    H.write(w .. "/projects/Code/beta2/index.md", { "already here" })
    H.clear_notes()
    rename.moved({ { from = fx.tmp .. "/Code/alpha2", to = fx.tmp .. "/Code/beta2" } })
    t.ok("notes aren't moved onto other notes",
        H.exists(w .. "/projects/Code/alpha2/index.md") and vim.fn.readfile(w .. "/projects/Code/beta2/index.md")[1] == "already here")
    t.ok("and it says why", H.noted("beta2 has notes already"))

    -- a project with no notes, and a directory that is no project
    vim.uv.fs_rename(fx.tmp .. "/Code/beta", fx.tmp .. "/Code/beta3")
    vim.fn.delete(w .. "/projects/Code/beta", "rf")
    t.eq("a project without notes moves nothing",
        rename.moved({ { from = fx.tmp .. "/Code/beta", to = fx.tmp .. "/Code/beta3" } }), 0)
    t.ok("and makes nothing", not H.exists(w .. "/projects/Code/beta3"))
    vim.fn.mkdir(fx.tmp .. "/loose/dir", "p")
    vim.uv.fs_rename(fx.tmp .. "/loose/dir", fx.tmp .. "/loose/dir2")
    t.eq("a directory that is no project",
        rename.moved({ { from = fx.tmp .. "/loose/dir", to = fx.tmp .. "/loose/dir2" } }), 0)

    -- before setup there is no wiki to keep right
    local saved_dir = paths.dir
    paths.dir = nil
    t.eq("moved() before setup does nothing", rename.moved({ { from = "/a", to = "/b" } }), 0)
    paths.dir = saved_dir

    -- Harbor, for real: a page renamed in a listing
    H.reset()
    H.cd(fx.tmp .. "/loose")
    H.write(w .. "/index.md", { "[p](page.md)" })
    H.write(w .. "/page.md", { "# Page" })
    t.child(function(c)
        c.lua([[
            local tmp, wiki_dir = ...
            vim.o.swapfile = false
            require("neo.plugins.projects.store").file = tmp .. "/data/child.json"
            require("neo.plugins.projects").setup({ dirs = { tmp .. "/Code" } })
            require("neo.plugins.harbor").setup()
            require("neo.plugins.wiki").setup({ dir = wiki_dir })
            vim.cmd("Harbor " .. vim.fn.fnameescape(wiki_dir))
        ]], fx.tmp, w)
        c.lua([[vim.cmd("silent %s/page\\.md$/renamed.md/")]])
        c.keys(":w<CR>")
        c.settle()
        c.keys("y")
        local done = c.lua([[
            local path = ...
            return vim.wait(3000, function() return vim.uv.fs_stat(path) ~= nil end, 20)
        ]], w .. "/renamed.md")
        t.ok("Harbor renamed the page", done)
        c.lua([[vim.wait(200)]])
        t.eq("and the wiki's links followed", vim.fn.readfile(w .. "/index.md"), { "[p](renamed.md)" })
    end)

    H.reset()
    H.cd(vim.fn.fnamemodify(t.root, ":p"))
end
