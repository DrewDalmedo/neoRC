-- lua/neo/plugins/wiki/tests/index.lua
local H = require("neo.plugins.wiki.tests.helpers")
local projects = require("neo.plugins.projects")
local index = require("neo.plugins.wiki.index")
local wprojects = require("neo.plugins.wiki.projects")

local S, F = index.START, index.FINISH

local LIST = {
    "- Code",
    "  - [alpha](projects/Code/alpha/index.md)",
    "  - [beta](projects/Code/beta/index.md)",
    "- Pinned",
    "  - [Gamma](projects/Pinned/Gamma/index.md)",
}

-- lines, around the list's comments
local function around(before, list, after)
    local out = vim.deepcopy(before)
    out[#out + 1] = S
    vim.list_extend(out, list)
    out[#out + 1] = F
    return vim.list_extend(out, after or {})
end

local function raw(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

local function edit(path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
end

return function(t)
    local fx = H.fixture()
    H.reset()
    local file = fx.wiki .. "/index.md"

    -- where the list is
    t.eq("find the comments", index.find({ "a", S, "x", F, "b" }), { 2, 4 })
    t.eq("find them indented", index.find({ "  " .. S .. " ", F }), { 1, 2 })
    t.eq("find none", { index.find({ "a", "b" }) }, { nil, "none" })
    t.ok("one without the other is refused", select(2, index.find({ S, "x" })):find("needs one", 1, true))
    t.ok("the end alone is refused", select(2, index.find({ "x", F })):find("needs one", 1, true))
    t.ok("out of order is refused", select(2, index.find({ F, S })):find("needs one", 1, true))
    t.ok("two starts are refused", select(2, index.find({ S, S, F })):find("needs one", 1, true))
    t.ok("two lists are refused", select(2, index.find({ S, F, S, F })):find("needs one", 1, true))
    t.eq("a comment inside a line isn't one", { index.find({ "see " .. S .. " here" }) }, { nil, "none" })

    -- replacing what is between them
    local out, changed = index.render({ "mine", S, "old", "older", F, "", "also mine" }, { "- new" })
    t.eq("render replaces the list only", out, { "mine", S, "- new", F, "", "also mine" })
    t.eq("and says it changed", changed, true)
    out, changed = index.render(out, { "- new" })
    t.eq("render again changes nothing", changed, false)
    out = index.render({ S, F }, { "- a", "  - b" })
    t.eq("render into an empty list", out, { S, "- a", "  - b", F })
    out = index.render({ S, "x", F }, {})
    t.eq("render an empty list", out, { S, F })
    t.eq("render without the comments", { index.render({ "a" }, { "- x" }) }, { nil, "none" })

    -- what is listed, and in what order
    t.eq("the list for the fixture", index.block((index.entries())), LIST)
    local pages = wprojects.pages()
    local reversed = {}
    for i = #pages, 1, -1 do reversed[#reversed + 1] = pages[i] end
    t.eq("the picker's order doesn't matter", index.block((index.entries(reversed))), LIST)
    t.eq("no projects, no list", index.block((index.entries({}))), {})
    t.eq("names are encoded in the target, not the text",
        index.block({ { tag = "My Tag", name = "a (b)", rel = "projects/My Tag/a (b)/index.md" } }),
        { "- My Tag", "  - [a (b)](projects/My%20Tag/a%20%28b%29/index.md)" })
    t.eq("order ignores case", index.block((index.entries({
        { tag = "b", name = "x", label = "b/x", rel = "projects/b/x/index.md" },
        { tag = "A", name = "Zed", label = "A/Zed", rel = "projects/A/Zed/index.md" },
        { tag = "A", name = "apple", label = "A/apple", rel = "projects/A/apple/index.md" },
    }))), { "- A", "  - [apple](projects/A/apple/index.md)", "  - [Zed](projects/A/Zed/index.md)",
        "- b", "  - [x](projects/b/x/index.md)" })

    -- the index fills in when it is first opened
    vim.cmd("Wiki")
    local template = around({ "# Wiki", "", "## Projects", "" }, LIST)
    t.eq("a new index lists the projects", H.lines(), template)
    t.eq("on disk too", vim.fn.readfile(file), template)
    t.eq("without being left modified", vim.bo.modified, false)
    t.ok("the wiki's pages weren't made by listing them", not H.exists(fx.wiki .. "/projects"))
    t.eq("refreshing again changes nothing", index.refresh(0), false)

    -- a link in the list makes the page it names
    vim.api.nvim_win_set_cursor(0, { 7, 6 })
    H.feed("<CR>")
    t.eq("a listed link leads to the project's page", H.current(), fx.wiki .. "/projects/Code/alpha/index.md")
    H.feed("<BS>")

    -- your own text around the list is kept as it is
    H.reset()
    local mine = around({ "# Notes", "", "My own text.", "" }, { "stale", "lines" }, { "", "## After", "- [ ] mine" })
    H.write(file, mine)
    edit(file)
    t.eq("reading the index refreshes the list",
        H.lines(), around({ "# Notes", "", "My own text.", "" }, LIST, { "", "## After", "- [ ] mine" }))
    t.eq("and writes it", vim.fn.readfile(file), H.lines())
    t.eq("leaving the buffer unmodified", vim.bo.modified, false)

    -- a project appears, and :Wiki brings an open index up to date
    vim.fn.mkdir(fx.tmp .. "/Code/delta", "p")
    t.eq("an open index is stale until asked", #H.lines(), #mine + 3)
    vim.cmd("Wiki")
    t.eq(":Wiki refreshes an index already open", H.lines()[9], "  - [delta](projects/Code/delta/index.md)")
    t.eq("and writes that too", vim.fn.readfile(file), H.lines())

    -- pages stay listed without their project
    H.write(fx.wiki .. "/projects/Old/gone/index.md", { "# gone" })
    H.write(fx.wiki .. "/projects/Code/elsewhere/index.md", { "# elsewhere" })
    vim.fn.mkdir(fx.wiki .. "/projects/Old/empty", "p")
    H.write(fx.wiki .. "/projects/Old/notes.md", { "not a project" })
    vim.fn.delete(fx.tmp .. "/Code/delta", "rf")
    vim.cmd("Wiki")
    t.eq("a page with no project here stays listed, among its tag's", vim.list_slice(H.lines(), 5, 14), {
        S,
        "- Code",
        "  - [alpha](projects/Code/alpha/index.md)",
        "  - [beta](projects/Code/beta/index.md)",
        "  - [elsewhere](projects/Code/elsewhere/index.md)",
        "- Old",
        "  - [gone](projects/Old/gone/index.md)",
        "- Pinned",
        "  - [Gamma](projects/Pinned/Gamma/index.md)",
        F,
    })

    -- your unsaved edits are kept, and the buffer isn't written for you
    vim.fn.mkdir(fx.tmp .. "/Code/epsilon", "p")
    vim.api.nvim_buf_set_lines(0, 2, 3, false, { "Edited, not saved." })
    local on_disk = vim.fn.readfile(file)
    vim.cmd("Wiki")
    t.ok("a modified index gets the new list", vim.tbl_contains(H.lines(), "  - [epsilon](projects/Code/epsilon/index.md)"))
    t.eq("keeps your edit", H.lines()[3], "Edited, not saved.")
    t.eq("stays modified", vim.bo.modified, true)
    t.eq("and isn't written", vim.fn.readfile(file), on_disk)

    -- :w writes the list as it should be, whatever was done to it
    vim.fn.delete(fx.tmp .. "/Code/epsilon", "rf")
    local at = index.find(H.lines())
    vim.api.nvim_buf_set_lines(0, at[1], at[2] - 1, false, { "scribbled over" })
    vim.cmd("silent write")
    t.ok("a write puts the list right", not vim.tbl_contains(vim.fn.readfile(file), "scribbled over"))
    t.ok("without the project that went", not vim.tbl_contains(vim.fn.readfile(file), "  - [epsilon](projects/Code/epsilon/index.md)"))
    t.eq("with your edit", vim.fn.readfile(file)[3], "Edited, not saved.")

    -- line endings are the file's own
    H.reset()
    local f = assert(io.open(file, "wb"))
    f:write("# Dos\r\n\r\n" .. S .. "\r\nold\r\n" .. F .. "\r\nend\r\n")
    f:close()
    edit(file)
    t.eq("a dos file is read as one", vim.bo.fileformat, "dos")
    local text = raw(file)
    t.ok("the list was written", text:find("[alpha](projects/Code/alpha/index.md)", 1, true))
    t.eq("every line still ends in CRLF", select(2, text:gsub("\r\n", "")), select(2, text:gsub("\n", "")))
    t.eq("with the text around it unchanged", { text:sub(1, 9), text:sub(-7) }, { "# Dos\r\n\r\n", "\r\nend\r\n" })

    -- an index without the comments has no list
    H.reset()
    H.write(file, { "# Plain", "second", "third" })
    edit(file)
    t.eq("no comments, no list", H.lines(), { "# Plain", "second", "third" })
    t.eq("and nothing said", #H.notes, 0)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd("Wiki projects")
    t.eq(":Wiki projects puts the list under the cursor's line",
        H.lines(), vim.list_extend(around({ "# Plain", "second" }, vim.list_slice(H.lines(), 4, #H.lines() - 2)), { "third" }))
    t.eq("filled in", H.lines()[4], "- Code")
    t.ok("and says so", H.noted("the project list is up to date"))
    t.eq("it is left for you to save", vim.bo.modified, true)
    vim.cmd("silent write")

    -- :Wiki projects from anywhere goes to the index
    H.reset()
    edit(fx.tmp .. "/Code/alpha/main.txt")
    vim.cmd("Wiki projects")
    t.eq(":Wiki projects opens the index", H.current(), file)
    require("neo.plugins.wiki").toggle()
    t.eq("and the toggle returns from it", vim.fn.fnamemodify(H.current(), ":t"), "main.txt")

    -- half a pair of comments is left alone, and said
    H.reset()
    H.write(file, { "# Half", S, "kept" })
    edit(file)
    t.eq("one comment alone changes nothing", H.lines(), { "# Half", S, "kept" })
    t.ok("and you're told", H.noted("needs one"))
    H.clear_notes()
    vim.cmd("Wiki projects")
    t.eq(":Wiki projects doesn't add a second pair", H.lines(), { "# Half", S, "kept" })
    t.ok("it says why", H.noted("needs one"))

    -- a read-only index is left as it is
    H.reset()
    H.write(file, around({ "# RO" }, { "stale" }))
    vim.cmd("view " .. vim.fn.fnameescape(file))
    t.eq("a read-only index isn't touched", H.lines(), around({ "# RO" }, { "stale" }))
    t.eq("nor modified", vim.bo.modified, false)

    -- two projects after one page: the second is left out, and said once
    H.reset()
    vim.fn.mkdir(fx.tmp .. "/x/neo", "p")
    vim.fn.mkdir(fx.tmp .. "/y/Neo", "p")
    projects.setup({ dirs = {
        { fx.tmp .. "/x/neo", single = true, tag = "Same" },
        { fx.tmp .. "/y/Neo", single = true, tag = "same" },
    } })
    vim.fn.delete(fx.wiki .. "/projects", "rf")
    H.write(file, around({}, {}))
    edit(file)
    t.eq("a shadowed project isn't listed", H.lines(), around({}, { "- Same", "  - [neo](projects/Same/neo/index.md)" }))
    t.ok("and you're told which", H.noted("same/Neo isn't listed"))
    H.clear_notes()
    index.refresh(0)
    t.eq("but only once", #H.notes, 0)

    H.reset()
end
