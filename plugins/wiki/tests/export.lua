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
        { "pandoc", "--from=gfm+hard_line_breaks", "--output=/out/a.html", "--to=html5", "--standalone",
            "--metadata=pagetitle:A: b", "--embed-resources" })
    export.pandoc_version = function() return { 2, 18, 0 } end
    t.eq("an older pandoc's name for it", export.args("html", "o", "T")[7], "--self-contained")
    local templates = vim.fs.normalize(t.root .. "/plugins/wiki/templates")
    t.eq("the wiki's template for Typst", export.template_for("typst"), templates .. "/wiki.typ")
    t.eq("and for the LaTeX engines", { export.template_for("xelatex"), export.template_for("C:/tex/PDFLaTeX.exe") },
        { templates .. "/wiki.tex", templates .. "/wiki.tex" })
    t.eq("none for an engine of another kind", export.template_for("weasyprint"), nil)
    t.ok("both templates are there", H.exists(templates .. "/wiki.typ") and H.exists(templates .. "/wiki.tex"))
    t.eq("for a PDF", export.args("pdf", "/out/a.pdf", "A", "typst", nil, false,
            { header = "Wiki: a.md", date = "2026-12-14" }),
        { "pandoc", "--from=gfm+hard_line_breaks+raw_attribute", "--output=/out/a.pdf", "--pdf-engine=typst",
            "--variable=colorlinks:true", "--template=" .. templates .. "/wiki.typ",
            "--metadata=wiki-header:Wiki: a.md", "--metadata=wiki-date:2026-12-14" })
    t.eq("for the PDF of every page", export.args("pdf", "/out/wiki.pdf", nil, "xelatex", nil, true,
            { header = "Front", date = "2026-12-14", title = "Front", subtitle = "3 pages" }),
        { "pandoc", "--from=gfm+hard_line_breaks+raw_attribute+attributes", "--output=/out/wiki.pdf", "--pdf-engine=xelatex",
            "--variable=colorlinks:true", "--template=" .. templates .. "/wiki.tex",
            "--metadata=wiki-header:Front", "--metadata=wiki-date:2026-12-14", "--metadata=wiki-title:Front",
            "--metadata=wiki-subtitle:3 pages", "--toc", "--toc-depth=3" })
    export.template = "/my/own.typ"
    t.eq("the option's template is used whatever the engine", { export.template_for("typst"), export.template_for("weasyprint") },
        { "/my/own.typ", "/my/own.typ" })
    export.template = nil
    t.eq("an engine without a template gets none", export.args("pdf", "o.pdf", "A", "weasyprint"),
        { "pandoc", "--from=gfm+hard_line_breaks+raw_attribute", "--output=o.pdf", "--pdf-engine=weasyprint", "--variable=colorlinks:true" })

    -- every page as one document
    -- the tree the one document is ordered by
    local web = {
        ["index.md"] = { "[b](b.md) [a](a.md) [b again](b.md) [gone](gone.md) [me](index.md)", "```", "[z](z.md)", "```" },
        ["a.md"] = { "[c](c.md) [up](index.md)" },
        ["b.md"] = { "[c](c.md) [d](sub/d.md) [a](a.md)" },
        ["c.md"] = { "[a](a.md) [e](/sub/e)" },
        ["sub/d.md"] = { "[e](e.md)" },
        ["sub/e.md"] = { "no links" },
        ["y.md"] = { "[z](z.md) [a](a.md)" },
        ["z.md"] = { "[y](y.md)" },
    }
    local nothing = { is_dir = function() return false end, is_file = function() return false end }
    local function shape(tree)
        return vim.tbl_map(function(e) return ("%d %s%s"):format(e.depth, e.rel, e.unlinked and " *" or "") end, tree)
    end
    local all_pages = { "a.md", "b.md", "c.md", "index.md", "sub/d.md", "sub/e.md", "y.md", "z.md" }
    t.eq("pages are ordered by the links from the index: nearest it first, then in link order",
        shape(export.tree(all_pages, function(rel) return web[rel] end, nothing)),
        { "0 index.md", "1 b.md", "2 c.md", "3 sub/e.md", "2 sub/d.md", "1 a.md", "1 y.md *", "2 z.md *" })
    t.eq("without an index, each page that nothing has taken starts a tree",
        shape(export.tree({ "a.md", "c.md", "sub/e.md", "z.md" }, function(rel) return web[rel] end, nothing)),
        { "0 a.md", "1 c.md", "2 sub/e.md", "0 z.md" })
    t.eq("a page that can't be read has no links", shape(export.tree({ "index.md", "q.md" }, function() return nil end, nothing)),
        { "0 index.md", "1 q.md *" })
    t.eq("headings move down with depth, two levels at most", { export.shift(0), export.shift(1), export.shift(2), export.shift(5) },
        { 0, 1, 2, 2 })
    local nested = table.concat(export.combine(
        { { rel = "index.md", depth = 0 }, { rel = "a.md", depth = 1 }, { rel = "deep.md", depth = 4 },
            { rel = "x.md", depth = 1, unlinked = true }, { rel = "y.md", depth = 2, unlinked = true } },
        function(rel)
            return ({ ["index.md"] = { "# Front", "## Part", "[a](a.md)" }, ["a.md"] = { "# A", "###### Six" },
                ["deep.md"] = { "# Deep", "## Under" }, ["x.md"] = { "text" }, ["y.md"] = { "# Y" } })[rel]
        end, nothing), "\n")
    local function nest(piece) return nested:find(piece, 1, true) ~= nil end
    t.ok("the index keeps its heading levels", nest("# Front {#wiki-1}\n## Part {#wiki-1-2}\n[a](#wiki-2)"))
    t.ok("a page under it is a level down, and no heading goes past the sixth",
        nest("\n## A {#wiki-2}\n###### Six {#wiki-2-2}"))
    t.ok("deeper pages stop at the third level", nest("\n### Deep {#wiki-3}\n#### Under {#wiki-3-2}"))
    t.ok("unlinked pages follow one heading of their own",
        nest("# Unlinked pages {#wiki-unlinked}\n\n## x {#wiki-4}\n\ntext") and nest("\n### Y {#wiki-5}")
        and select(2, nested:gsub("Unlinked pages", "")) == 1)
    local book = {
        ["index.md"] = { "# Front", "", "[n](notes.md) [p](notes.md#part-one) [a](projects/Code/alpha/) [gone](gone.md)",
            "[me](#front) [web](https://x.y) ![pic](pic.png)" },
        ["notes.md"] = { "", "# Notes #", "## Part one", "```", "# not a heading", "[i](index.md)", "```",
            "## Part one", "[up](/index.md) [second](#part-one-1) [none](#nothing)" },
        ["projects/Code/alpha/index.md"] = { "no heading here", "[n](../../../notes.md#notes) ![p](img/a%20b.png)" },
    }
    local combined = export.combine({ "index.md", "notes.md", "projects/Code/alpha/index.md" },
        function(rel) return book[rel] end,
        { is_dir = function(p) return p == "projects/Code/alpha" end, is_file = function() return false end })
    local text = table.concat(combined, "\n")
    local function has(piece) return text:find(piece, 1, true) ~= nil end
    t.eq("it starts with the first page's heading", combined[1], "# Front {#wiki-1}")
    t.ok("a page's first heading carries the page's id", has("# Front {#wiki-1}") and has("# Notes {#wiki-2}"))
    t.ok("a page without one gets one from its name", has("# index {#wiki-3}\n\nno heading here"))
    t.ok("other headings get ids of their own", has("## Part one {#wiki-2-2}") and has("## Part one {#wiki-2-3}"))
    t.ok("fenced code is left alone", has("```\n# not a heading\n[i](index.md)\n```"))
    t.ok("links to pages, headings and directories lead into the document",
        has("[n](#wiki-2) [p](#wiki-2-2) [a](#wiki-3) [gone](gone.md)"))
    t.ok("a link within a page, a URL, and a picture",
        has("[me](#wiki-1) [web](https://x.y) ![pic](pic.png)"))
    t.ok("a rooted link, a repeated heading, and a heading that isn't there",
        has("[up](#wiki-1) [second](#wiki-2-3) [none](#wiki-2)"))
    t.ok("a link to a page's own first heading, and a picture counted from the top",
        has("[n](#wiki-2) ![p](projects/Code/alpha/img/a%20b.png)"))
    local breaks = select(2, text:gsub("#pagebreak%(%)", ""))
    t.eq("each page after the first starts a new page", breaks, 2)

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
    wiki.setup({ dir = w, export_dir = fx.tmp .. "/elsewhere", pdf_engine = " tectonic ", pdf_template = fx.tmp .. "/my.tex" })
    t.eq("export_dir is taken", export.export_dir(), fx.tmp .. "/elsewhere")
    t.eq("pdf_engine is taken", export.engine, "tectonic")
    t.eq("pdf_template is taken", export.template, fx.tmp .. "/my.tex")
    H.clear_notes()
    wiki.setup({ dir = w, export_dir = 3 })
    t.ok("an export_dir that isn't text is reported", H.noted("export_dir has to be text"))
    t.eq("and the defaults stand", { export.export_dir(), export.engine, export.template }, { fx.tmp .. "/wiki-export" })

    export.executable, export.pandoc_version = real_executable, real_version

    -- pandoc, for real
    local real_today = export.today
    export.today = function() return "2026-12-14" end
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

            opened = nil
            vim.ui.open = function(path) opened = path end
            H.clear_notes()
            result = wait("pdf all open")
            vim.ui.open = saved_open
            t.eq("every page as a PDF is one document", result and { result.file, #result.done, result.failed },
                { out .. "/wiki.pdf", 3, {} })
            t.eq("which is a PDF", (raw(out .. "/wiki.pdf") or ""):sub(1, 5), "%PDF-")
            t.ok("no PDF is made for each page", not H.exists(out .. "/index.pdf") and not H.exists(out .. "/projects"
                .. "/Code/alpha/index.pdf"))
            t.eq("open opens it", opened, out .. "/wiki.pdf")
            t.ok("it says where it is", H.noted("exported 3 pages to ") and H.noted("wiki.pdf"))
            if vim.fn.executable("pdftotext") == 1 then
                local words = vim.fn.system({ "pdftotext", out .. "/wiki.pdf", "-" })
                local pages = select(2, words:gsub("\f", ""))
                t.ok("every page's text is in it", words:find("Front", 1, true) and words:find("one", 1, true)
                    and words:find("alpha", 1, true))
                t.ok("with a table of contents", words:find("Contents", 1, true))
                t.eq("a title page, the contents, and each page on a page of its own", pages, 5)
                t.ok("the title page and the page tops say what and when",
                    words:find("3 pages", 1, true) and words:find("2026-12-14", 1, true))
                words = vim.fn.system({ "pdftotext", out .. "/notes.pdf", "-" })
                t.ok("one page's PDF is headed by its place in the wiki", words:find("Wiki: notes.md", 1, true))
            else
                io.stdout:write("skip reading the PDF back: pdftotext isn't on PATH\n")
            end
        else
            io.stdout:write("skip the PDF export: typst isn't on PATH, or pandoc is before 3.1.2\n")
        end

        -- the LaTeX template, with whichever of its engines is installed
        local latex
        for _, name in ipairs({ "xelatex", "pdflatex" }) do
            latex = latex or (export.executable(name) and name)
        end
        if latex then
            export.engine = latex
            vim.fn.delete(out .. "/wiki.pdf")
            H.clear_notes()
            result = wait("pdf all")
            export.engine = nil
            t.eq("the document of every page, by " .. latex, result and { #result.done, result.failed }, { 3, {} })
            t.eq("is a PDF too", (raw(out .. "/wiki.pdf") or ""):sub(1, 5), "%PDF-")
            if vim.fn.executable("pdftotext") == 1 then
                local words = vim.fn.system({ "pdftotext", out .. "/wiki.pdf", "-" })
                t.eq("laid out the same: five pages", select(2, words:gsub("\f", "")), 5)
                t.ok("with the same words on them", words:find("Contents", 1, true) and words:find("3 pages", 1, true)
                    and words:find("2026-12-14", 1, true) and words:find("alpha", 1, true))
            end
        else
            io.stdout:write("skip the LaTeX template: neither xelatex nor pdflatex is on PATH\n")
        end

        -- lines one under the other stay so
        H.write(w .. "/lines.md", { "# Lines", "first words", "[one](notes.md)", "[two](index.md)", "", "- [three](notes.md)", "- [four](index.md)" })
        vim.cmd("edit " .. vim.fn.fnameescape(w .. "/lines.md"))
        result = wait("")
        local page = raw(out .. "/lines.html") or ""
        t.ok("a line break in a page is one in the web page",
            page:find('first words<br />\n<a href="notes.html">one</a><br />\n<a href="index.html">two</a>', 1, true))
        local function stacked(words)
            local rows = vim.split(words, "\n", { trimempty = true })
            local at = {}
            for i, row in ipairs(rows) do
                for _, word in ipairs({ "first words", "one", "two", "three", "four" }) do
                    if vim.trim(row):gsub("^[^%w]+", "") == word then at[#at + 1] = word .. "@" .. i end
                end
            end
            return #at == 5 and at or { words }
        end
        for _, engine in ipairs({ "typst", latex or false }) do
            if engine and export.executable(engine) and vim.fn.executable("pdftotext") == 1
                and (engine ~= "typst" or export.pdf_engine() == "typst") then
                export.engine = engine
                result = wait("pdf")
                export.engine = nil
                local words = vim.fn.system({ "pdftotext", "-layout", out .. "/lines.pdf", "-" })
                t.eq("and in the PDF by " .. engine .. ": each link on a line of its own", #stacked(words), 5)
            end
        end
        vim.cmd("bwipeout!")
        vim.fn.delete(w .. "/lines.md")

        -- a failure is reported, with what pandoc said
        export.engine = vim.v.progpath
        H.clear_notes()
        result = wait("pdf")
        export.engine = nil
        t.eq("a failed export is counted", result and { #result.done, #result.failed }, { 0, 1 })
        t.ok("and reported", H.noted("couldn't export notes.md"))
    end

    export.today = real_today
    H.reset()
end
