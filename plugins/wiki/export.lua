-- lua/neo/plugins/wiki/export.lua
-- Pages as web pages and PDFs, made by pandoc (https://pandoc.org).
--
-- :Wiki export [html|pdf] [all] [open]    (the words in any order)
--   html   a web page (the default)        pdf    a PDF
--   all    every page of the wiki, not only the current one: as web
--          pages, one for each; as a PDF, one document of them all
--   open   open the result when it is done (the index, with all)
--
-- The results go to the export directory (the export_dir option; beside
-- the wiki when it isn't set), laid out as the wiki is: sub/page.md
-- becomes sub/page.html there. A page open in a buffer is exported as the
-- buffer has it, saved or not. Nothing in the wiki is changed, and
-- nothing in the export directory is ever deleted: a page renamed since
-- the last export leaves its old file there.
--
-- Links between pages are made to lead to the exported pages:
-- [x](other.md#part) becomes other.html#part, a link from the wiki's top
-- (/other.md) becomes a relative one, and a link to a directory leads to
-- its index. That is done on the text handed to pandoc, by the reading of
-- links the rest of the wiki uses (link.lua); fenced code is left as it
-- is. Other links are untouched. A web page carries its pictures inside
-- it, so it stands alone.
--
-- The PDF of all pages is one document, wiki.pdf, with the pages in the
-- order of a tree made from their links (see M.tree): the index, then
-- each page it links to followed by the pages that one links to, and so
-- on down; pages nothing links to come last. Each starts a page of its
-- own, and the table of contents before them shows the tree. Links
-- between pages become links within the document (see M.combine).
--
-- A line break in a page is a line break in the export, as it is on the
-- screen: lines of links one under the other stay one under the other.
-- (Markdown itself would run them together into one paragraph.)
--
-- A PDF is laid out by a template of the wiki's own: templates/wiki.typ
-- for Typst and templates/wiki.tex for the LaTeX engines, made to look
-- alike. The page's place in the wiki and the day are at the top of each
-- page, its number at the bottom; links are coloured and underlined
-- (Typst would draw them as plain text otherwise), code is on a grey
-- ground, and task lists have drawn boxes. The document of every page
-- has a title page as well. The pdf_template option names a pandoc
-- template of your own instead; it then has to suit the engine in use.
--
-- A PDF needs an engine besides pandoc. The pdf_engine option names one;
-- without it Typst is used when it is installed (pandoc 3.1.2 or later
-- can), and otherwise the first of xelatex, lualatex, pdflatex and
-- tectonic that is. When there is none, the message says what to install.
--
-- pandoc runs in the background, a few pages at a time, and what it did
-- is said when the last one is done.

local link = require("neo.plugins.wiki.link")
local paths = require("neo.plugins.wiki.paths")
local rename = require("neo.plugins.wiki.rename")

local M = {}

local api = vim.api
local uv = vim.uv

-- The export directory and the PDF engine, when the options give them
-- (init.lua sets both).
M.dir = nil
M.engine = nil
-- A pandoc template for PDFs in place of the wiki's own, when the option
-- gives one.
M.template = nil

local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\][^/\\]*$")
-- The wiki's own templates, by engine.
M.TEMPLATES = {
    typst = "wiki.typ",
    xelatex = "wiki.tex",
    lualatex = "wiki.tex",
    pdflatex = "wiki.tex",
    tectonic = "wiki.tex",
    latexmk = "wiki.tex",
}

--- The template PDFs made by engine are laid out with: the option's, or
--- the wiki's own for that engine, or nil for an engine it has none for.
function M.template_for(engine)
    if M.template then
        return M.template
    end
    local name = M.TEMPLATES[vim.fs.basename(engine or ""):lower():gsub("%.exe$", "")]
    return name and paths.normal(vim.fs.joinpath(HERE, "templates", name)) or nil
end

M.EXTENSIONS = { html = "html", pdf = "pdf" }
M.LATEX = { "xelatex", "lualatex", "pdflatex", "tectonic" }
local JOBS = 4

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

--- Whether name can be run. (The tests replace this.)
function M.executable(name)
    return vim.fn.executable(name) == 1
end

local version

--- pandoc's version as { major, minor, patch }, or nil when it can't be
--- run or doesn't say. (The tests replace this.)
function M.pandoc_version()
    if version == nil then
        version = false
        local ok, out = pcall(vim.fn.system, { "pandoc", "--version" })
        if ok and vim.v.shell_error == 0 then
            local a, b, c = tostring(out):match("pandoc[^%d\n]*(%d+)%.(%d+)%.?(%d*)")
            if a then
                version = { tonumber(a), tonumber(b), tonumber(c) or 0 }
            end
        end
    end
    return version or nil
end

local function at_least(v, major, minor, patch)
    if not v then return false end
    local want = { major, minor, patch }
    for i = 1, 3 do
        if (v[i] or 0) ~= want[i] then
            return (v[i] or 0) > want[i]
        end
    end
    return true
end

--- Where exports go: the option, or "wiki-export" beside the wiki.
function M.export_dir()
    if M.dir then
        return M.dir
    end
    return paths.normal(vim.fs.joinpath(vim.fs.dirname(paths.dir), vim.fs.basename(paths.dir) .. "-export"))
end

--- The engine for PDFs, or nil and why there is none.
function M.pdf_engine()
    if M.engine then
        if M.executable(M.engine) then
            return M.engine
        end
        return nil, ("the PDF engine %s (pdf_engine in overrides.lua) isn't installed"):format(M.engine)
    end
    local typst = M.executable("typst")
    if typst and at_least(M.pandoc_version(), 3, 1, 2) then
        return "typst"
    end
    for _, name in ipairs(M.LATEX) do
        if M.executable(name) then
            return name
        end
    end
    if typst then
        return nil, "Typst is installed, but pandoc has to be 3.1.2 or later to use it for PDFs; "
            .. "update pandoc, or install a LaTeX engine such as xelatex"
    end
    return nil, "a PDF needs Typst (https://typst.app) on PATH, with pandoc 3.1.2 or later, "
        .. "or a LaTeX engine such as xelatex"
end

--- The exported file of the page rel, relative to the export directory.
function M.target(rel, ext)
    local out = rel:gsub("%.[mM][dD]$", "")
    return out .. "." .. ext
end

-- The page a link's path on the page at rel leads to, relative to the
-- wiki, or nil when it leads to no page of it. is_dir and is_file answer
-- for paths relative to the wiki.
local function page_for(path, rel, is_dir, is_file)
    if path == "" or path:match("^~") or path:match("^%a:[/\\]") then
        return nil
    end
    local meant = rename.join(rename.dirname(rel), path)
    if not meant then
        return nil
    end
    if meant == "" or path:match("/$") or is_dir(meant) then
        return (meant == "" and "" or meant .. "/") .. paths.INDEX
    end
    if meant:lower():match("%.md$") then
        return meant
    end
    if not vim.fs.basename(meant):find(".", 2, true) and not is_file(meant) then
        return meant .. ".md"
    end
    return nil
end

--- lines of the page rel as pandoc gets them: links to the wiki's pages
--- lead to their exported files, with the extension ext. opts.is_dir and
--- opts.is_file say what is in the wiki (the tests give their own).
function M.rewrite(lines, rel, ext, opts)
    opts = opts or {}
    local function stat_is(kind)
        return function(path)
            local stat = uv.fs_stat(vim.fs.joinpath(paths.dir, path))
            return stat ~= nil and stat.type == kind
        end
    end
    local is_dir = opts.is_dir or stat_is("directory")
    local is_file = opts.is_file or stat_is("file")
    local out, fence = {}, nil
    for row, line in ipairs(lines) do
        local mark = line:match("^%s?%s?%s?(```+)") or line:match("^%s?%s?%s?(~~~+)")
        if fence then
            if mark and mark:sub(1, 1) == fence:sub(1, 1) and #mark >= #fence then
                fence = nil
            end
        elseif mark then
            fence = mark
        else
            local links = link.all(line)
            for i = #links, 1, -1 do
                local l = links[i]
                local parsed = link.parse(l.target)
                local page = not parsed.url and parsed.path and page_for(parsed.path, rel, is_dir, is_file)
                if page then
                    local new = rename.relpath(rename.dirname(rel), M.target(page, ext))
                    local anchor = l.target:match("#.*$") or ""
                    line = line:sub(1, l.target_first - 1) .. link.encode(new) .. anchor
                        .. line:sub(l.target_last + 1)
                end
            end
        end
        out[row] = line
    end
    return out
end

-- lines with, for each, the heading it is (its text and level) or false:
-- fenced code holds no headings. Also returns which lines are in fences.
local function headings_of(lines)
    local heads, fenced, fence = {}, {}, nil
    for row, line in ipairs(lines) do
        local mark = line:match("^%s?%s?%s?(```+)") or line:match("^%s?%s?%s?(~~~+)")
        heads[row] = false
        if fence then
            fenced[row] = true
            if mark and mark:sub(1, 1) == fence:sub(1, 1) and #mark >= #fence then
                fence = nil
            end
        elseif mark then
            fence = mark
            fenced[row] = true
        else
            local text = link.heading(line)
            if text and text ~= "" then
                heads[row] = { text = text, level = #line:match("#+") }
            end
        end
    end
    return heads, fenced
end

-- What starts a new page in a PDF, for Typst and for LaTeX; each engine
-- sees only its own.
local PAGEBREAK = { "```{=typst}", "#pagebreak()", "```", "", "```{=latex}", "\\newpage", "```", "" }

--- Every page in one document, for the PDF of the whole wiki. pages is
--- the list of pages (relative to the wiki) in the order they come, or
--- M.tree's list of them, and read(rel) gives a page's lines. With the
--- tree, a page's headings are moved down by its depth (M.shift), so the
--- contents show which page is under which, and the pages no link leads
--- to follow a heading of their own, "Unlinked pages". Each page starts with a heading that
--- names it (its own first line when that is one, else one made from its
--- title) and every heading is given an id, so that
---   a link to a page leads to where it starts in the document
---   a link to a heading, there or on its own page, leads to the heading
---   a picture's path is counted from the wiki's top, where pandoc runs
--- Links to pages that aren't in the document, and out of the wiki, stay
--- as they are. opts is M.rewrite's.
function M.combine(pages, read, opts)
    opts = opts or {}
    local function stat_is(kind)
        return function(path)
            local stat = uv.fs_stat(vim.fs.joinpath(paths.dir, path))
            return stat ~= nil and stat.type == kind
        end
    end
    local is_dir = opts.is_dir or stat_is("directory")
    local is_file = opts.is_file or stat_is("file")

    -- first, where everything is: each page's id, and its headings' ids
    local docs, by_key = {}, {}
    for i, entry in ipairs(pages) do
        local rel = type(entry) == "table" and entry.rel or entry
        local lines = read(rel) or {}
        local heads, fenced = headings_of(lines)
        local doc = { rel = rel, lines = lines,
            shift = type(entry) == "table" and M.shift(entry.depth) or 0,
            unlinked = type(entry) == "table" and entry.unlinked or false, heads = heads, fenced = fenced, id = "wiki-" .. i, anchors = {}, ids = {} }
        local first
        for row, line in ipairs(lines) do
            if vim.trim(line) ~= "" then
                first = row
                break
            end
        end
        doc.titled = first ~= nil and heads[first] ~= false
        local seen, count = {}, 0
        for row = 1, #lines do
            local head = heads[row]
            if head then
                count = count + 1
                local id = (doc.titled and row == first) and doc.id or (doc.id .. "-" .. count)
                local name = link.anchor(head.text)
                local n = seen[name] or 0
                seen[name] = n + 1
                doc.anchors[n == 0 and name or (name .. "-" .. n)] = id
                doc.ids[row] = id
            end
        end
        docs[i] = doc
        by_key[paths.key(rel)] = doc
    end

    local function inner(doc, target)
        local anchor = target:match("#(.*)$")
        if anchor then
            local parsed = link.parse("#" .. anchor)
            anchor = parsed.anchor and vim.fn.tolower(parsed.anchor)
        end
        return "#" .. (anchor and doc.anchors[anchor] or doc.id)
    end

    local out = {}
    for i, doc in ipairs(docs) do
        if i > 1 then
            vim.list_extend(out, PAGEBREAK)
        end
        if doc.unlinked and not (docs[i - 1] and docs[i - 1].unlinked) then
            vim.list_extend(out, { "# Unlinked pages {#wiki-unlinked}", "" })
        end
        if not doc.titled then
            vim.list_extend(out, { ("%s %s {#%s}"):format(("#"):rep(1 + doc.shift),
                M.title(doc.lines, doc.rel), doc.id), "" })
        end
        local dir = rename.dirname(doc.rel)
        for row, line in ipairs(doc.lines) do
            local head = doc.heads[row]
            if head then
                line = ("%s %s {#%s}"):format(("#"):rep(math.min(6, head.level + doc.shift)), head.text, doc.ids[row])
            elseif not doc.fenced[row] then
                local links = link.all(line)
                for j = #links, 1, -1 do
                    local l = links[j]
                    local parsed = link.parse(l.target)
                    local new
                    if not parsed.url and parsed.path then
                        local path = parsed.path
                        if path == "" then
                            new = l.target:find("#", 1, true) and inner(doc, l.target) or nil
                        else
                            local page = page_for(path, doc.rel, is_dir, is_file)
                            local to = page and by_key[paths.key(page)]
                            if to then
                                new = inner(to, l.target)
                            elseif not page and not path:match("^~") and not path:match("^%a:[/\\]") then
                                -- a picture, or another file: from the wiki's top
                                local meant = rename.join(dir, path)
                                if meant and meant ~= "" then
                                    new = link.encode(meant) .. (l.target:match("#.*$") or "")
                                end
                            end
                        end
                    end
                    if new then
                        line = line:sub(1, l.target_first - 1) .. new .. line:sub(l.target_last + 1)
                    end
                end
            end
            out[#out + 1] = line
        end
        out[#out + 1] = ""
    end
    return out
end

--- A page's title: its first heading, or its file's name.
function M.title(lines, rel)
    for _, line in ipairs(lines) do
        local heading = link.heading(line)
        if heading and heading ~= "" then
            return heading
        end
    end
    return (vim.fs.basename(rel):gsub("%.[mM][dD]$", ""))
end

--- pandoc's arguments for one page, read from its standard input.
--- combined is for the one document of every page. about is what the
--- PDF's template is told: { header, date, title, subtitle }.
function M.args(format, out, title, engine, extra, combined, about)
    local args = { "pandoc", "--from=gfm+hard_line_breaks", "--output=" .. out }
    if format == "pdf" then
        -- raw_attribute for the blocks only one engine reads; attributes
        -- for the ids M.combine gives headings
        args[2] = args[2] .. (combined and "+raw_attribute+attributes" or "+raw_attribute")
        vim.list_extend(args, { "--pdf-engine=" .. engine, "--variable=colorlinks:true" })
        local template = M.template_for(engine)
        if template then
            args[#args + 1] = "--template=" .. template
        end
        for _, name in ipairs({ "header", "date", "title", "subtitle" }) do
            if about and about[name] then
                args[#args + 1] = ("--metadata=wiki-%s:%s"):format(name, about[name])
            end
        end
        if combined then
            vim.list_extend(args, { "--toc", "--toc-depth=3" })
        end
    else
        vim.list_extend(args, { "--to=html5", "--standalone", "--metadata=pagetitle:" .. title })
        -- (--self-contained was the name before pandoc 2.19)
        local v = M.pandoc_version()
        args[#args + 1] = (not v or at_least(v, 2, 19, 0)) and "--embed-resources" or "--self-contained"
    end
    vim.list_extend(args, extra or {})
    return args
end

--- ":Wiki export"'s words: { format, all, open }, or nil and the word that
--- isn't one.
function M.parse(text)
    local opts = { format = "html", all = false, open = false }
    for _, word in ipairs(vim.split(text or "", "%s+", { trimempty = true })) do
        word = word:lower()
        if M.EXTENSIONS[word] then
            opts.format = word
        elseif word == "all" then
            opts.all = true
        elseif word == "open" then
            opts.open = true
        else
            return nil, word
        end
    end
    return opts
end

M.WORDS = { "all", "html", "open", "pdf" }

-- The page rel as it is now: the buffer's lines when it is open, else the
-- file's.
local function read(rel)
    local file = vim.fs.joinpath(paths.dir, rel)
    local buf = paths.buffer(file)
    if buf and api.nvim_buf_is_loaded(buf) then
        return api.nvim_buf_get_lines(buf, 0, -1, false)
    end
    local ok, lines = pcall(vim.fn.readfile, file)
    if not ok then
        return nil
    end
    for i, line in ipairs(lines) do
        lines[i] = line:gsub("\r$", "")
    end
    return lines
end

-- An older pandoc's Typst template names no font, which a newer Typst
-- refuses; naming Typst's own default gets the same page.
local function wants_font(format, engine, err, extra)
    return format == "pdf" and engine == "typst" and not extra and err:find("font fallback list", 1, true)
end

-- Runs pandoc on text (lines), writing out; done(ok, err) when it has
-- finished. job is { format, out, title, engine, cwd, combined }.
local function pandoc(text, job, done, extra)
    local made, err = pcall(vim.fn.mkdir, vim.fs.dirname(job.out), "p")
    if not made then
        return done(false, tostring(err))
    end
    local stderr = {}
    local args = M.args(job.format, job.out, job.title, job.engine, extra, job.combined, job.about)
    local started, id = pcall(vim.fn.jobstart, args, {
        cwd = job.cwd,
        stderr_buffered = true,
        on_stderr = function(_, data) stderr = data or {} end,
        on_exit = function(_, code)
            vim.schedule(function()
                if code == 0 then
                    return done(true)
                end
                local said = vim.trim(table.concat(stderr, "\n"))
                if wants_font(job.format, job.engine, said, extra) then
                    return pandoc(text, job, done, { "--variable=mainfont:Libertinus Serif" })
                end
                done(false, said ~= "" and said or ("pandoc stopped with " .. code))
            end)
        end,
    })
    if not started or id <= 0 then
        return done(false, "couldn't start pandoc")
    end
    vim.fn.chansend(id, text)
    vim.fn.chanclose(id, "stdin")
end

-- Exports the page rel; done(ok, err) when it has finished.
local function run(rel, format, engine, dir, done)
    local lines = read(rel)
    if not lines then
        return done(false, "couldn't read it")
    end
    local text = M.rewrite(lines, rel, M.EXTENSIONS[format])
    -- pictures and the like are found from where the page is
    local cwd = vim.fs.joinpath(paths.dir, rename.dirname(rel))
    if not uv.fs_stat(cwd) then
        cwd = uv.fs_stat(paths.dir) and paths.dir or nil
    end
    pandoc(text, {
        format = format,
        out = vim.fs.joinpath(dir, M.target(rel, M.EXTENSIONS[format])),
        title = M.title(lines, rel),
        engine = engine,
        cwd = cwd,
        about = { header = M.header(rel), date = M.today() },
    }, done)
end

--- The day, as the PDFs show it. (The tests replace this.)
function M.today()
    return os.date("%Y-%m-%d")
end

--- What the top of a PDF's pages says for the page rel: what the
--- statusline says for it.
function M.header(rel)
    return require("neo.plugins.wiki").label(vim.fs.joinpath(paths.dir, rel)) or ("Wiki: " .. rel)
end

--- The pages as a tree, for the one document: which page comes under
--- which, by the links between them. The index is the root. A page's
--- children are the pages it links to, in the order it links to them; a
--- page linked from several places goes where it is nearest the index,
--- and of those under the page that comes first (each page is found
--- level by level, then the tree is read out top to bottom). Pages no
--- link leads to from the index come last, as :Wiki pages lists them,
--- each with what only it leads to under it.
--- Returns the pages in the order the document has them, each
--- { rel, depth, unlinked }: depth 0 for the index, 1 for what it links
--- to, and so on; unlinked pages start again at 1. read and opts are
--- M.combine's.
function M.tree(pages, read, opts)
    opts = opts or {}
    local function stat_is(kind)
        return function(path)
            local stat = uv.fs_stat(vim.fs.joinpath(paths.dir, path))
            return stat ~= nil and stat.type == kind
        end
    end
    local is_dir = opts.is_dir or stat_is("directory")
    local is_file = opts.is_file or stat_is("file")
    local by_key = {}
    for _, rel in ipairs(pages) do
        by_key[paths.key(rel)] = rel
    end
    -- the pages rel links to, in order, each once
    local function links_of(rel)
        local lines = read(rel) or {}
        local _, fenced = headings_of(lines)
        local out, seen = {}, {}
        for row, line in ipairs(lines) do
            if not fenced[row] then
                for _, l in ipairs(link.all(line)) do
                    local parsed = link.parse(l.target)
                    local page = not parsed.url and parsed.path and page_for(parsed.path, rel, is_dir, is_file)
                    local to = page and by_key[paths.key(page)]
                    if to and to ~= rel and not seen[to] then
                        seen[to] = true
                        out[#out + 1] = to
                    end
                end
            end
        end
        return out
    end

    local placed, children = {}, {}
    -- level by level from root, taking the pages nothing has taken yet
    local function grow(root)
        placed[root] = true
        local queue, at = { root }, 1
        while queue[at] do
            local rel = queue[at]
            at = at + 1
            children[rel] = {}
            for _, to in ipairs(links_of(rel)) do
                if not placed[to] then
                    placed[to] = true
                    table.insert(children[rel], to)
                    queue[#queue + 1] = to
                end
            end
        end
    end
    local out = {}
    local function read_out(rel, depth, unlinked)
        out[#out + 1] = { rel = rel, depth = depth, unlinked = unlinked or nil }
        for _, child in ipairs(children[rel] or {}) do
            read_out(child, depth + 1, unlinked)
        end
    end
    local index = by_key[paths.key(paths.INDEX)]
    if index then
        grow(index)
        read_out(index, 0)
    end
    for _, rel in ipairs(pages) do
        if not placed[rel] then
            grow(rel)
            read_out(rel, index and 1 or 0, index and true or nil)
        end
    end
    return out
end

--- How far a page's headings are moved down for its depth in the tree:
--- its title is a first-level heading at the top, a second-level one
--- under the index, and a third-level one below that, however deep.
function M.shift(depth)
    return math.min(depth or 0, 2)
end

M.COMBINED = "wiki.pdf"

local function inside(path, dir)
    local a, b = paths.key(paths.real(path)), paths.key(paths.real(dir))
    return a == b or a:sub(1, #b + 1) == b .. "/"
end

--- :Wiki export. opts is M.parse's, with on_done(result) added by callers
--- that want to know: result is { dir, done = { rel... }, failed =
--- { { rel, err }... } }. Returns true when the export was started.
function M.export(opts)
    opts = opts or {}
    local format = opts.format or "html"
    local function refuse(msg)
        notify(msg, vim.log.levels.WARN)
        return false
    end
    if not paths.dir then
        return false
    end
    local pages
    if opts.all then
        pages = require("neo.plugins.wiki.find").list()
        if #pages == 0 then
            return refuse("the wiki has no pages to export")
        end
    else
        if not paths.is_page(0) then
            return refuse("not a wiki page (:Wiki export all exports every page)")
        end
        pages = { paths.relative(api.nvim_buf_get_name(0)) }
    end
    if not M.executable("pandoc") then
        return refuse("export needs pandoc (https://pandoc.org) on PATH")
    end
    local engine
    if format == "pdf" then
        local why
        engine, why = M.pdf_engine()
        if not engine then
            return refuse(why)
        end
    end
    local dir = M.export_dir()
    if inside(dir, paths.dir) then
        return refuse(("the export directory %s is inside the wiki; set export_dir to somewhere else")
            :format(vim.fn.fnamemodify(dir, ":~")))
    end

    local result = { dir = dir, done = {}, failed = {} }
    local next_page, running = 1, 0
    local function finish()
        table.sort(result.done)
        table.sort(result.failed, function(a, b) return a[1] < b[1] end)
        local shown = vim.fn.fnamemodify(dir, ":~")
        local first = opts.all and (vim.tbl_contains(result.done, paths.INDEX) and paths.INDEX or result.done[1])
            or result.done[1]
        local first_out = first and vim.fs.joinpath(dir, M.target(first, M.EXTENSIONS[format]))
        if result.file then
            first_out = #result.done > 0 and result.file or nil
            shown = vim.fn.fnamemodify(result.file, ":~")
        end
        if #result.failed > 0 then
            local failure = result.failed[1]
            notify(("couldn't export %s%s:\n%s"):format(failure[1],
                #result.failed > 1 and (" and %d more"):format(#result.failed - 1) or "", failure[2]),
                vim.log.levels.ERROR)
        end
        if #result.done == 1 and not opts.all then
            notify("exported to " .. vim.fn.fnamemodify(first_out, ":~"))
        elseif #result.done > 0 then
            notify(("exported %d page%s to %s"):format(#result.done, #result.done == 1 and "" or "s", shown))
        end
        if opts.open and first_out then
            local ok, err = pcall(vim.ui.open, first_out)
            if not ok then
                notify("couldn't open " .. first_out .. ": " .. tostring(err), vim.log.levels.WARN)
            end
        end
        if opts.on_done then
            opts.on_done(result)
        end
    end
    local function pump()
        while running < JOBS and next_page <= #pages do
            local rel = pages[next_page]
            next_page = next_page + 1
            running = running + 1
            run(rel, format, engine, dir, function(ok, err)
                running = running - 1
                if ok then
                    result.done[#result.done + 1] = rel
                else
                    result.failed[#result.failed + 1] = { rel, err }
                end
                if running == 0 and next_page > #pages then
                    finish()
                else
                    pump()
                end
            end)
        end
    end
    if opts.all then
        notify(("exporting %d page%s..."):format(#pages, #pages == 1 and "" or "s"))
    end
    if opts.all and format == "pdf" then
        -- one document of them all
        local tree = M.tree(pages, read)
        pages = vim.tbl_map(function(entry) return entry.rel end, tree)
        result.file = vim.fs.joinpath(dir, M.COMBINED)
        pandoc(M.combine(tree, read), {
            format = format,
            out = result.file,
            engine = engine,
            cwd = paths.dir,
            combined = true,
            about = (function()
                local title = "Wiki"
                for _, rel in ipairs(pages) do
                    if paths.key(rel) == paths.key(paths.INDEX) then
                        title = M.title(read(rel) or {}, "Wiki.md")
                    end
                end
                return {
                    header = title,
                    date = M.today(),
                    title = title,
                    subtitle = ("%d page%s"):format(#pages, #pages == 1 and "" or "s"),
                }
            end)(),
        }, function(ok, err)
            if ok then
                result.done = pages
            else
                result.failed = { { M.COMBINED, err } }
            end
            finish()
        end)
        return true
    end
    pump()
    return true
end

--- Runs ":Wiki export" with its words.
function M.command(text)
    local opts, word = M.parse(text)
    if not opts then
        notify(("export doesn't know '%s'; it takes %s"):format(word, table.concat(M.WORDS, ", ")),
            vim.log.levels.ERROR)
        return false
    end
    return M.export(opts)
end

return M
