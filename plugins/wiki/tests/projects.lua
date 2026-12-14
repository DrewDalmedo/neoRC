-- lua/neo/plugins/wiki/tests/projects.lua
local H = require("neo.plugins.wiki.tests.helpers")
local projects = require("neo.plugins.projects")
local wiki = require("neo.plugins.wiki")
local wprojects = require("neo.plugins.wiki.projects")

local function by_label(pages)
    local out = {}
    for _, page in ipairs(pages) do
        out[page.label] = page
    end
    return out
end

return function(t)
    local fx = H.fixture()
    H.reset()

    -- projects.find: the picker's item for a working directory
    local item = projects.find(fx.tmp .. "/Code/alpha")
    t.eq("find gives the project's tag and name", { item.tag, item.name }, { "Code", "alpha" })
    item = projects.find(fx.tmp .. "/Other/gamma")
    t.eq("find gives a single project's own tag and name", { item.tag, item.name }, { "Pinned", "Gamma" })
    t.eq("find of a directory that is no project", projects.find(fx.tmp .. "/loose"), nil)
    t.eq("find of a directory inside a project", projects.find(fx.tmp .. "/Code"), nil)
    t.eq("find of a missing directory", projects.find(fx.tmp .. "/nowhere"), nil)
    t.eq("name still goes by it", projects.name(fx.tmp .. "/Other/gamma"), "Gamma")
    t.eq("name of no project", projects.name(fx.tmp .. "/loose"), nil)

    -- every project has a page, by tag and name
    local pages = wprojects.pages()
    t.eq("a page per project, in the picker's order",
        vim.tbl_map(function(p) return p.label end, pages), { "Code/alpha", "Code/beta", "Pinned/Gamma" })
    local page = by_label(pages)["Code/alpha"]
    t.eq("a page's place in the wiki", page.rel, "projects/Code/alpha/index.md")
    t.eq("a page's path", page.path, fx.wiki .. "/projects/Code/alpha/index.md")
    t.eq("a page knows its project", vim.fs.normalize(page.project), fx.tmp .. "/Code/alpha")
    t.eq("a single project goes by its tag and name",
        by_label(pages)["Pinned/Gamma"].rel, "projects/Pinned/Gamma/index.md")
    t.ok("nothing is made by asking", not H.exists(fx.wiki))

    t.eq("at a project", wprojects.at(fx.tmp .. "/Code/beta").label, "Code/beta")
    t.eq("at no project", wprojects.at(fx.tmp .. "/loose"), nil)
    t.eq("named by tag and name", wprojects.named("Code/alpha").rel, "projects/Code/alpha/index.md")
    t.eq("named by name alone", wprojects.named(" Gamma ").label, "Pinned/Gamma")
    local none, why = wprojects.named("nope")
    t.eq("named nothing", { none, why }, { nil, "no project called nope" })
    t.eq("labels", wprojects.labels(), { "Code/alpha", "Code/beta", "Pinned/Gamma" })
    t.eq("completion: projects", wiki.complete("", "Wiki project ", 13),
        { "Code/alpha", "Code/beta", "Pinned/Gamma" })
    t.eq("completion: by prefix", wiki.complete("Code/b", "Wiki project Code/b", 19), { "Code/beta" })

    -- a directory already in the wiki under another case is the one used
    vim.fn.mkdir(fx.wiki .. "/projects/code/Alpha", "p")
    t.eq("a page keeps the spelling on disk",
        by_label(wprojects.pages())["Code/alpha"].rel, "projects/code/Alpha/index.md")
    t.eq("for its neighbours' tag too",
        by_label(wprojects.pages())["Code/beta"].rel, "projects/code/beta/index.md")

    -- names that can't be file names, and file entries
    local odd = fx.tmp .. "/Odd"
    vim.fn.mkdir(odd .. "/one", "p")
    vim.fn.mkdir(odd .. "/two", "p")
    H.write(odd .. "/conf.lua", { "x" })
    projects.setup({ dirs = {
        { odd .. "/one", single = true, tag = "A/B: c", name = "what?" },
        { odd .. "/two", single = true, tag = "Tools", name = "CON" },
        { odd .. "/conf.lua", file = true, tag = "Tools", name = "Conf" },
    } })
    pages = by_label(wprojects.pages())
    t.eq("a tag and name are made safe", pages["A/B: c/what?"].rel, "projects/A_B_ c/what_/index.md")
    t.eq("a device name is made safe", pages["Tools/CON"].rel, "projects/Tools/CON_/index.md")
    t.eq("a file entry has a page", pages["Tools/Conf"].rel, "projects/Tools/Conf/index.md")
    t.eq("and is marked as one", pages["Tools/Conf"].file, true)
    t.eq("a name with a slash in its tag is found whole", wprojects.named("A/B: c/what?").name, "what?")
    t.eq("completion keeps what was typed of a label with spaces",
        wiki.complete("c/wh", "Wiki project A/B: c/wh", 22), { "c/what?" })

    -- two projects that would share a page
    vim.fn.mkdir(odd .. "/x/neo", "p")
    vim.fn.mkdir(odd .. "/y/Neo", "p")
    vim.fn.mkdir(odd .. "/z/neo", "p")
    projects.setup({ dirs = {
        { odd .. "/x/neo", single = true, tag = "Same" },
        { odd .. "/y/Neo", single = true, tag = "same" },
        { odd .. "/z/neo", single = true, tag = "Else" },
    } })
    pages = wprojects.pages()
    t.eq("the first keeps the page", pages[1].shadowed_by, nil)
    t.eq("one differing only in case is shadowed", pages[2].shadowed_by, "Same/neo")
    t.eq("another tag is another page", pages[3].shadowed_by, nil)
    local _, several = wprojects.named("neo")
    t.eq("a name several projects have needs its tag",
        several, "several projects are called neo: Same/neo, Else/neo")
    H.clear_notes()
    vim.cmd("Wiki project same/Neo")
    t.ok("a shadowed project's page is refused", H.noted("same/Neo shares its page's name with Same/neo"))
    t.eq("and nothing is opened", vim.api.nvim_buf_get_name(0), "")
    vim.cmd("Wiki project nope")
    t.ok("an unknown project is refused", H.noted("no project called nope"))

    H.reset()
end
