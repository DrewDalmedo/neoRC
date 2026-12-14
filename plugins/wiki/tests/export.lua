-- lua/neo/plugins/wiki/tests/export.lua
-- pandoc itself is used when it is installed (and Typst, for the PDF);
-- the rest is checked without them.
local H = require("neo.plugins.wiki.tests.helpers")
local wiki = require("neo.plugins.wiki")
local export = require("neo.plugins.wiki.export")

local function raw(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

return function(t)
    local real_executable, real_version = export.executable, export.pandoc_version
    local fx = H.fixture()
    H.reset()
    local w = fx.wiki

    -- the command's words
    t.eq("no words: this page, as a web page", export.parse(""), { format = "html", all = false, open = false })
    t.eq("every word, in any order", export.parse("open ALL pdf"), { format = "pdf", all = true, open = true })
    t.eq("a word it doesn't know", { export.parse("pdf docx") }, { nil, "docx" })
    t.eq("completion of the first word", wiki.complete("", "Wiki export ", 12), { "all", "html", "open", "pdf" })
    t.eq("completion leaves out words already there", wiki.complete("", "Wiki export pdf ", 16), { "all", "html", "open" })
    t.eq("completion by what is typed", wiki.complete("o", "Wiki export all o", 17), { "open" })
    H.clear_notes()
    t.eq("an unknown word is refused", wiki.command("export docx"), false)
    t.ok("and named", H.noted("export doesn't know 'docx'"))

    -- where a page's export goes
    t.eq("target", export.target("sub/page.md", "html"), "sub/page.html")
    t.eq("target of .MD", export.target("Page.MD", "pdf"), "Page.pdf")
    t.eq("the export directory is beside the wiki", export.export_dir(), fx.tmp .. "/wiki-export")

    -- links, as pandoc gets them
    local dirs = { sub = true, ["projects/Code/alpha"] = true }
    local files = { LICENSE = true }
    local function one(line, rel, ext)
        return export.rewrite({ line }, rel or "index.md", ext or "html", {
            is_dir = function(p) return dirs[p] == true end,
            is_file = function(p) return files[p] == true end,
        })[1]
    end
    t.eq("a link to a page", one("see [n](notes.md) ok"), "see [n](notes.html) ok")
    t.eq("its heading is kept", one("[n](notes.md#Some-Part)"), "[n](notes.html#Some-Part)")
    t.eq("a link without .md", one("[n](notes)"), "[n](notes.html)")
    t.eq("a file without an extension is no page", one("[l](LICENSE)"), "[l](LICENSE)")
    t.eq("a link from the top becomes relative", one("[i](/index.md)", "sub/deep/x.md"), "[i](../../index.html)")
    t.eq("a link up", one("[n](../notes.md)", "sub/x.md"), "[n](../notes.html)")
    t.eq("a link to a directory leads to its index", one("[s](sub/)"), "[s](sub/index.html)")
    t.eq("with or without the slash", one("[s](sub)"), "[s](sub/index.html)")
    t.eq("the wiki's top", one("[top](/)", "sub/x.md"), "[top](../index.html)")
    t.eq("spaces stay encoded", one("[n](my%20notes.md)"), "[n](my%20notes.html)")
    t.eq("angle brackets give way to an encoded target", one("[n](<my notes.md>)"), "[n](my%20notes.html)")
    t.eq("a title is kept", one('[n](notes.md "T")'), '[n](notes.html "T")')
    t.eq("every link on a line", one("[a](a.md) [u](https://x.y/z.md) [b](b.md#c)"),
        "[a](a.html) [u](https://x.y/z.md) [b](b.html#c)")
    t.eq("for a PDF, .pdf", one("[n](notes.md)", "index.md", "pdf"), "[n](notes.pdf)")
    for _, line in ipairs({ "[u](https://example.com/notes.md)", "[h](#part)", "[e]()", "[x](~/notes.md)",
        "[d](C:/notes.md)", "[out](../notes.md)", "![p](pic.png)", "[t](data.txt)", "notes.md" }) do
        t.eq("left alone: " .. line, one(line), line)
    end
    t.eq("fenced code is left alone",
        export.rewrite({ "[a](a.md)", "```md", "[b](b.md)", "```", "[c](c.md)", "~~~~", "[d](d.md)", "~~~", "~~~~", "[e](e.md)" },
            "index.md", "html", { is_dir = function() return false end, is_file = function() return false end }),
        { "[a](a.html)", "```md", "[b](b.md)", "```", "[c](c.html)", "~~~~", "[d](d.md)", "~~~", "~~~~", "[e](e.html)" })

    -- titles
    t.eq("the title is the first heading", export.title({ "", "text", "## Part one ##", "# Later" }, "a/b.md"), "Part one")
    t.eq("or the file's name", export.title({ "text" }, "a/my page.md"), "my page")

    -- the PDF engine
    local have = {}
    export.executable = function(name) return have[name] == true end
    export.pandoc_version = function() return { 3, 1, 2 } end
    local function engine()
        local name, why = export.pdf_engine()
        return name or why
    end
    have = { typst = true, xelatex = true }
    t.eq("Typst before LaTeX", engine(), "typst")
    have = { pdflatex = true, lualatex = true }
    t.eq("without Typst, the first LaTeX engine", engine(), "lualatex")
    have = { tectonic = true }
    t.eq("tectonic counts", engine(), "tectonic")
    have = {}
    t.ok("with none, it says what to install", engine():find("Typst (https://typst.app)", 1, true))
    export.pandoc_version = function() return { 3, 1, 1 } end
    have = { typst = true, xelatex = true }
    t.eq("an older pandoc can't use Typst", engine(), "xelatex")
    have = { typst = true }
    t.ok("and says so when Typst is all there is", engine():find("3.1.2 or later", 1, true))
    export.pandoc_version = function() return { 3, 1, 2 } end
    export.engine = "weasyprint"
    have = { typst = true, weasyprint = true }
    t.eq("the option wins", engine(), "weasyprint")
    have = { typst = true }
    t.ok("an option that isn't installed is said, not replaced", engine():find("weasyprint", 1, true))
    export.engine = nil

    -- pandoc's arguments
    t.eq("for a web page", export.args("html", "/out/a.html", "A: b", nil),
        { "pandoc", "--from=gfm", "--output=/out/a.html", "--to=html5", "--standalone",
            "--metadata=pagetitle:A: b", "--embed-resources" })
    export.pandoc_version = function() return { 2, 18, 0 } end
    t.eq("an older pandoc's name for it", export.args("html", "o", "T")[7], "--self-contained")
    t.eq("for a PDF", export.args("pdf", "/out/a.pdf", "A", "typst"),
        { "pandoc", "--from=gfm", "--output=/out/a.pdf", "--pdf-engine=typst" })

    -- what stops an export before pandoc is run
    H.write(w .. "/index.md", { "# Front", "[n](notes.md) [a](projects/Code/alpha/)" })
    H.write(w .. "/notes.md", { "# Notes", "", "- [ ] one", "- [x] two", "", "[up](/index.md#front)" })
    H.write(w .. "/projects/Code/alpha/index.md", { "# alpha", "[n](../../../notes.md)" })
    vim.cmd("edit " .. vim.fn.fnameescape(fx.tmp .. "/Code/alpha/main.txt"))
    have = { pandoc = true }
    H.clear_notes()
    t.eq("outside a page there is nothing to export", wiki.command("export"), false)
    t.ok("and it says how to export them all", H.noted(":Wiki export all"))
    vim.cmd("edit " .. vim.fn.fnameescape(w .. "/notes.md"))
    have = {}
    H.clear_notes()
    t.eq("without pandoc", wiki.command("export"), false)
    t.ok("it says what is needed", H.noted("export needs pandoc"))
    have = { pandoc = true }
    H.clear_notes()
    t.eq("a PDF without an engine", wiki.command("export pdf"), false)
    t.ok("says what to install", H.noted("https://typst.app"))
    export.dir = w .. "/out"
    H.clear_notes()
    t.eq("an export directory inside the wiki is refused", wiki.command("export"), false)
    t.ok("and it says why", H.noted("inside the wiki"))
    export.dir = nil
    t.ok("nothing was made by any of that", not H.exists(fx.tmp .. "/wiki-export"))

    -- the options
    wiki.setup({ dir = w, export_dir = fx.tmp .. "/elsewhere", pdf_engine = " tectonic " })
    t.eq("export_dir is taken", export.export_dir(), fx.tmp .. "/elsewhere")
    t.eq("pdf_engine is taken", export.engine, "tectonic")
    H.clear_notes()
    wiki.setup({ dir = w, export_dir = 3 })
    t.ok("an export_dir that isn't text is reported", H.noted("export_dir has to be text"))
    t.eq("and the default stands", { export.export_dir(), export.engine }, { fx.tmp .. "/wiki-export" })

    export.executable, export.pandoc_version = real_executable, real_version

    -- pandoc, for real
    if not export.executable("pandoc") then
        io.stdout:write("skip the exports themselves: pandoc isn't on PATH\n")
    else
        local out = fx.tmp .. "/wiki-export"
        local function wait(words, extra)
            local result
            local opts = vim.tbl_extend("force", assert(export.parse(words)), extra or {})
            opts.on_done = function(r) result = r end
            if not export.export(opts) then return nil end
            vim.wait(60000, function() return result ~= nil end, 20)
            return result
        end

        vim.cmd("edit " .. vim.fn.fnameescape(w .. "/notes.md"))
        vim.api.nvim_buf_set_lines(0, -1, -1, false, { "", "unsaved words" })
        H.clear_notes()
        local result = wait("")
        t.eq("one page is exported", result and { result.done, result.failed }, { { "notes.md" }, {} })
        local html = raw(out .. "/notes.html") or ""
        t.ok("as a whole web page with its title", html:find("<title>Notes</title>", 1, true))
        t.ok("its link leads to the exported index", html:find('href="index.html#front"', 1, true))
        t.ok("its checkboxes are boxes", html:find('type="checkbox"', 1, true))
        t.ok("the buffer is exported as it stands", html:find("unsaved words", 1, true))
        t.eq("and is left unsaved", { vim.bo.modified, #vim.fn.readfile(w .. "/notes.md") }, { true, 6 })
        t.ok("it says where the page went", H.noted("exported to ") and H.noted("notes.html"))
        vim.cmd("silent undo")

        local opened
        local saved_open = vim.ui.open
        vim.ui.open = function(path) opened = path end
        H.clear_notes()
        result = wait("all open")
        vim.ui.open = saved_open
        t.eq("every page is exported", result and { result.done, result.failed },
            { { "index.md", "notes.md", "projects/Code/alpha/index.md" }, {} })
        t.ok("laid out as the wiki is", H.exists(out .. "/projects/Code/alpha/index.html"))
        t.ok("links down follow", (raw(out .. "/index.html") or ""):find('href="projects/Code/alpha/index.html"', 1, true))
        t.ok("links up follow", (raw(out .. "/projects/Code/alpha/index.html") or ""):find('href="../../../notes.html"', 1, true))
        t.ok("it says how many", H.noted("exported 3 pages to "))
        t.eq("open opens the index", opened, out .. "/index.html")
        t.eq("the wiki holds what it held", require("neo.plugins.wiki.find").list(),
            { "index.md", "notes.md", "projects/Code/alpha/index.md" })

        if export.executable("typst") and export.pdf_engine() == "typst" then
            H.clear_notes()
            result = wait("pdf")
            t.eq("a PDF by Typst", result and { result.done, result.failed }, { { "notes.md" }, {} })
            t.eq("is a PDF", (raw(out .. "/notes.pdf") or ""):sub(1, 5), "%PDF-")
        else
            io.stdout:write("skip the PDF export: typst isn't on PATH, or pandoc is before 3.1.2\n")
        end

        -- a failure is reported, with what pandoc said
        export.engine = vim.v.progpath
        H.clear_notes()
        result = wait("pdf")
        export.engine = nil
        t.eq("a failed export is counted", result and { #result.done, #result.failed }, { 0, 1 })
        t.ok("and reported", H.noted("couldn't export notes.md"))
    end

    H.reset()
end
