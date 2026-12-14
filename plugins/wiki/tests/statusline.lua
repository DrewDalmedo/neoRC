-- lua/neo/plugins/wiki/tests/statusline.lua
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local statusline = require("neo.plugins.picker.statusline")

return function(t)
    local fx = H.fixture()
    H.reset()
    local orig_cwd = vim.fn.getcwd()
    local w = fx.wiki

    t.eq("a project's page", wiki.label(w .. "/projects/Code/alpha/index.md"), "Wiki: alpha/index.md")
    t.eq("a page beside it", wiki.label(w .. "/projects/Code/alpha/design.md"), "Wiki: alpha/design.md")
    t.eq("a page below it", wiki.label(w .. "/projects/Code/alpha/sub/x.md"), "Wiki: alpha/sub/x.md")
    t.eq("the index", wiki.label(w .. "/index.md"), "Wiki: index.md")
    t.eq("a page of your own", wiki.label(w .. "/ideas.md"), "Wiki: ideas.md")
    t.eq("one in a directory of your own", wiki.label(w .. "/sub/page.md"), "Wiki: sub/page.md")
    t.eq("a file beside the tags isn't a project's", wiki.label(w .. "/projects/readme.md"), "Wiki: projects/readme.md")
    t.eq("nor one beside the projects", wiki.label(w .. "/projects/Code/notes.md"), "Wiki: projects/Code/notes.md")
    t.eq("a file outside the wiki", wiki.label(fx.tmp .. "/Code/alpha/main.txt"), nil)
    t.eq("asked again, the same", wiki.label(w .. "/projects/Code/alpha/index.md"), "Wiki: alpha/index.md")

    -- on the statusline itself, whatever the working directory
    H.cd(fx.tmp .. "/Code/alpha")
    vim.cmd("edit main.txt")
    t.eq("a project's file shows as before", statusline.file(), "alpha: main.txt")
    wiki.toggle()
    t.eq("its notes show as the wiki's", statusline.file(), "Wiki: alpha/index.md")
    t.eq("with the cut point in front", statusline.file(1), "%<Wiki: alpha/index.md")
    vim.cmd("Wiki")
    t.eq("the index", statusline.file(), "Wiki: index.md")
    H.cd(fx.tmp .. "/loose")
    t.eq("from another working directory too", statusline.file(), "Wiki: index.md")
    -- the wiki itself as the working directory (tracked as a project, say)
    H.cd(w)
    t.eq("and from inside the wiki", statusline.file(), "Wiki: index.md")

    -- a wiki somewhere else forgets what it called things
    wiki.setup({ dir = fx.tmp .. "/other-wiki" })
    t.eq("a page of the old wiki is a file again", wiki.label(w .. "/index.md"), nil)
    t.eq("a page of the new one is a page", wiki.label(fx.tmp .. "/other-wiki/a.md"), "Wiki: a.md")
    vim.cmd("enew")
    t.eq("an unnamed buffer is left to %f", statusline.file(), "%f")

    H.reset()
    H.cd(orig_cwd)
end
