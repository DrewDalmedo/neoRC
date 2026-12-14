-- lua/neo/plugins/wiki/tests/paths.lua
local H = require("neo.plugins.wiki.tests.helpers")
local paths = require("neo.plugins.wiki.paths")

return function(t)
    -- names every platform accepts (strings only: such files are never made)
    t.eq("slug keeps an ordinary name", paths.slug("neo"), "neo")
    t.eq("slug keeps spaces and unicode", paths.slug("My Notes é"), "My Notes é")
    t.eq("slug replaces what Windows forbids", paths.slug('a<b>c:d"e/f\\g|h?i*j'), "a_b_c_d_e_f_g_h_i_j")
    t.eq("slug replaces control characters", paths.slug("a\tb\1c"), "a_b_c")
    t.eq("slug drops trailing dots and spaces", paths.slug("name. . "), "name")
    t.eq("slug of nothing", paths.slug(""), "_")
    t.eq("slug of dots", paths.slug(".."), "_")
    t.eq("slug keeps a leading dot", paths.slug(".config"), ".config")
    t.eq("slug marks a device name", paths.slug("CON"), "CON_")
    t.eq("slug marks a device name in any case", paths.slug("nul"), "nul_")
    t.eq("slug marks a device name with an extension", paths.slug("com1.txt"), "com1_.txt")
    t.eq("slug leaves a longer name alone", paths.slug("console"), "console")
    t.eq("slug takes a number", paths.slug(42), "42")

    local fx = H.fixture()
    t.eq("setup sets the directory", paths.dir, fx.wiki)
    t.eq("the index is in it", paths.index(), fx.wiki .. "/index.md")

    -- the real form of a path that isn't all there yet
    t.eq("real of a directory that exists", paths.real(fx.tmp .. "/loose"), fx.tmp .. "/loose")
    t.eq("real of a file not made yet", paths.real(fx.tmp .. "/loose/a/b.md"), fx.tmp .. "/loose/a/b.md")
    t.eq("real collapses ..", paths.real(fx.tmp .. "/loose/../Code"), fx.tmp .. "/Code")
    local link_ok = vim.uv.fs_symlink(fx.tmp .. "/loose", fx.tmp .. "/link", { dir = true })
    if link_ok then
        t.eq("real resolves a link above a missing file",
            paths.real(fx.tmp .. "/link/new/page.md"), fx.tmp .. "/loose/new/page.md")
    else
        print("skip real resolves a link (fs_symlink unavailable)")
    end

    -- what is inside the wiki (which doesn't exist yet)
    t.eq("relative of a page", paths.relative(fx.wiki .. "/a/b.md"), "a/b.md")
    t.eq("relative of the directory itself", paths.relative(fx.wiki), nil)
    t.eq("relative of a file elsewhere", paths.relative(fx.tmp .. "/loose/x.md"), nil)
    t.eq("relative of a sibling with the same start", paths.relative(fx.wiki .. "2/x.md"), nil)
    t.eq("relative through ..", paths.relative(fx.wiki .. "/a/../../loose/x.md"), nil)
    if vim.fn.has("win32") == 1 then
        t.eq("relative ignores case on Windows", paths.relative(fx.wiki:upper() .. "/A.md"), "A.md")
        t.eq("relative takes backslashes", paths.relative((fx.wiki .. "/a/b.md"):gsub("/", "\\")), "a/b.md")
    end

    H.reset()
    vim.cmd("edit " .. vim.fn.fnameescape(fx.wiki .. "/page.md"))
    t.ok("a new file in the wiki is a page", paths.is_page(0))
    vim.cmd("edit " .. vim.fn.fnameescape(fx.tmp .. "/loose/x.md"))
    t.ok("a markdown file elsewhere isn't", not paths.is_page(0))
    vim.cmd("enew")
    t.ok("an unnamed buffer isn't", not paths.is_page(0))
    vim.bo.buftype = "nofile"
    vim.api.nvim_buf_set_name(0, fx.wiki .. "/scratch.md")
    t.ok("a scratch buffer named like a page isn't", not paths.is_page(0))

    -- a directory already there under another case keeps its spelling
    vim.fn.mkdir(fx.wiki .. "/projects/code", "p")
    t.eq("spelled finds the other case", paths.spelled(fx.wiki .. "/projects", "Code"), "code")
    t.eq("spelled keeps an exact match", paths.spelled(fx.wiki .. "/projects", "code"), "code")
    t.eq("spelled keeps a new name", paths.spelled(fx.wiki .. "/projects", "Other"), "Other")
    t.eq("spelled in a missing directory", paths.spelled(fx.wiki .. "/nowhere", "Code"), "Code")
    H.reset()
end
