-- lua/neo/plugins/wiki/tests/windows.lua
-- Windows' paths, on whatever system the tests run on: paths.windows makes
-- the wiki read them as Windows does. None of these files exist, so only
-- the paths as written are compared, which is what has to hold when a
-- real path can't be had.
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local index = require("neo.plugins.wiki.index")
local paths = require("neo.plugins.wiki.paths")

return function(t)
    H.fixture()
    H.reset()
    local saved_windows, saved_dir = paths.windows, paths.dir
    paths.windows = true
    -- as setup() leaves it from stdpath("data"): / throughout
    paths.dir = "C:/Users/Drew/AppData/Local/nvim-data/neo/wiki"

    local B = [[C:\Users\Drew\AppData\Local\nvim-data\neo\wiki]]
    t.eq("normal turns the separators", paths.normal(B .. [[\a\b.md]]), paths.dir .. "/a/b.md")
    t.eq("a buffer's name, as Windows writes it", paths.relative(B .. [[\index.md]]), "index.md")
    t.eq("a page in directories", paths.relative(B .. [[\projects\Code\alpha\index.md]]),
        "projects/Code/alpha/index.md")
    t.eq("another case of the drive letter", paths.relative([[c:\Users\Drew\AppData\Local\nvim-data\neo\wiki\a.md]]), "a.md")
    t.eq("another case of the directories", paths.relative([[C:\USERS\drew\appdata\LOCAL\nvim-data\NEO\Wiki\Sub\A.md]]),
        "Sub/A.md")
    t.eq("mixed separators", paths.relative([[C:\Users\Drew/AppData/Local\nvim-data/neo\wiki/a.md]]), "a.md")
    t.eq("doubled separators and dots", paths.relative(B .. [[\\sub\.\..\a.md]]), "a.md")
    t.eq("a file beside the wiki", paths.relative([[C:\Users\Drew\AppData\Local\nvim-data\neo\anchor.json]]), nil)
    t.eq("a directory that only starts the same", paths.relative(B .. [[2\a.md]]), nil)
    t.eq("another drive", paths.relative([[D:\Users\Drew\AppData\Local\nvim-data\neo\wiki\a.md]]), nil)
    t.eq("the directory itself", paths.relative(B), nil)

    -- a wiki directory written the other way round in overrides.lua
    paths.dir = [[c:\users\drew\Notes\Wiki\]]
    t.eq("a directory given with backslashes and a trailing one",
        paths.relative([[C:\Users\Drew\Notes\wiki\a.md]]), "a.md")
    paths.dir = "C:/Users/Drew/AppData/Local/nvim-data/neo/wiki"

    t.ok("same: separators and case", paths.same(B .. [[\A.md]], "c:/users/drew/appdata/local/nvim-data/neo/wiki/a.md"))
    t.ok("same: not another file", not paths.same(B .. [[\a.md]], B .. [[\b.md]]))

    -- what follows from it: the statusline's name, and which page is the index
    t.eq("label of a project's page", wiki.label(B .. [[\projects\Code\alpha\index.md]]), "Wiki: alpha/index.md")
    t.eq("label of a page beside it", wiki.label(B .. [[\projects\Code\alpha\design.md]]), "Wiki: alpha/design.md")
    t.eq("label of the index", wiki.label(B .. [[\index.md]]), "Wiki: index.md")
    t.eq("label of a page of your own", wiki.label(B .. [[\sub\page.md]]), "Wiki: sub/page.md")
    t.eq("label with the projects directory in another case",
        wiki.label([[C:\Users\Drew\AppData\Local\nvim-data\neo\wiki\Projects\Code\alpha\index.md]]), "Wiki: alpha/index.md")
    t.eq("no label outside the wiki", wiki.label([[C:\Users\Drew\Projects\neo\init.lua]]), nil)

    -- (buffers can't be given such names here: off Windows, Neovim takes
    -- "C:\\..." for a file in the working directory)
    t.eq("the index, whatever its case", paths.key(paths.relative(B .. [[\Index.md]])), paths.key(paths.INDEX))

    paths.windows, paths.dir = saved_windows, saved_dir
    vim.cmd("silent! %bwipeout!")
    H.reset()

    -- a buffer is found by its file's name as written, brackets and all
    local fx = H.fixture()
    vim.cmd("edit " .. vim.fn.fnameescape(fx.wiki .. "/notes [old] (1).md"))
    t.eq("a name with brackets finds its buffer",
        paths.buffer(fx.wiki .. "/notes [old] (1).md"), vim.api.nvim_get_current_buf())
    t.eq("through . and .. too", paths.buffer(fx.wiki .. "/sub/../notes [old] (1).md"),
        vim.api.nvim_get_current_buf())
    t.eq("no buffer for a page not open", paths.buffer(fx.wiki .. "/other.md"), nil)
    t.ok("it isn't the index", not index.is_index(0))

    -- :Wiki check, on this system's own paths
    vim.cmd("Wiki")
    local report = table.concat(wiki.check(), "\n")
    t.ok("check names the directory", report:find("dir          " .. fx.wiki, 1, true))
    t.ok("check says the buffer is a page", report:find("a page       true", 1, true))
    t.ok("check says it has its keys", report:find("has <CR>     true", 1, true))
    t.ok("check gives the label", report:find("label        Wiki: index.md", 1, true))
    H.reset()
end
