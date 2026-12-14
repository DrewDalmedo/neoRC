-- lua/neo/plugins/wiki/init.lua
-- Wiki: notes in plain markdown files, linked the way VimWiki links them,
-- with a page for every project the projects plugin lists.
--
-- The wiki is a directory of .md files. Its links are ordinary markdown,
-- [text](page.md), so the pages read and render anywhere, and nothing is
-- kept beside them. It lives in stdpath("data")/neo/wiki unless dir says
-- otherwise (below): next to anchor.json and projects.json, but unlike
-- them it can't be rebuilt, so it wants backing up.
--
-- :Wiki {command} (<Tab> completes; :Wiki alone is :Wiki index)
--   index             open index.md, the front page (made on first use)
--   project           the project page toggle (below)
--   project {name}    open that project's page; {name} is tag/name as the
--                     project picker shows them, or the name alone
--   projects          bring the index's list of projects up to date,
--                     putting it in at the cursor when the index has none
--   pages             find a page by its name, in the picker
--   grep              search every page's text, in the picker
--   rename [new]      rename the current page, and put right the links
--                     to it and in it (see rename.lua)
--   export [words]    the current page as a web page, or with the words
--                     pdf, all and open, a PDF, every page, and opened
--                     afterwards (see export.lua; pandoc does the work)
--   dir               say where the wiki is
--   check             say what the wiki makes of the current buffer
-- keybinds/wiki.lua maps <leader>ww (index), <leader>wf (pages),
-- <leader>wg (grep) and, for the toggle, <leader>wp and <C-'> (the latter
-- in Insert, Visual and Terminal mode too, which a leader key can't
-- reach).
--
-- The index is yours to write, but for a list of every project, each
-- linked to its page, that is kept up to date by itself between two
-- comment lines (see index.lua).
--
-- The project page toggle: from anywhere, the key shows the notes of the
-- project the window's working directory belongs to, and from there the
-- same key goes back to exactly where you were (see toggle.lua). A
-- project's page is projects/<tag>/<name>/index.md, by its tag and name
-- and nothing else (see projects.lua), in a directory of its own so the
-- pages you link from it stay with it.
--
-- Keys in a page (a markdown file inside the wiki; other markdown files
-- are left alone):
--   <CR>       follow the link under the cursor, making the page if it
--              doesn't exist; on a word that isn't a link, make it one.
--              In Visual mode, make the selection a link
--   <BS>       back to where <CR> was pressed
--   <Tab>      the next link          <S-Tab>   the previous one
--   <C-Space>  toggle the checkbox of the list item on the cursor's line,
--              or of every selected one (see list.lua)
-- How a link's target is read is at the top of nav.lua.
--
-- The statusline names a page by its place in the wiki, not by its path:
-- "Wiki: neo/index.md" for a page of the project neo (and
-- "Wiki: neo/design.md" for one beside it), "Wiki: index.md" and
-- "Wiki: sub/page.md" for the others.
--
-- The options, later ones winning: the default, the wiki section of
-- overrides.lua (a gitignored, per-machine file, as projects and lc use),
-- then setup(opts).
--   dir   the wiki directory, read like a projects dirs entry: "Notes" is
--         ~/Notes, and "~/...", "/..." and drive paths are used as written
--   export_dir   where :Wiki export puts its results, read the same way;
--                beside the wiki, as wiki-export, when it isn't set
--   pdf_engine   the program pandoc makes PDFs with ("typst", "xelatex",
--                ...); the first one found, Typst before the others, when
--                it isn't set
--   pdf_template   a pandoc template for PDFs in place of the wiki's own
--                  (templates/wiki.typ and wiki.tex), read like dir
--
-- The tests: nvim -l path/to/plugins/wiki/test.lua

local index = require("neo.plugins.wiki.index")
local nav = require("neo.plugins.wiki.nav")
local paths = require("neo.plugins.wiki.paths")
local toggle = require("neo.plugins.wiki.toggle")
local wprojects = require("neo.plugins.wiki.projects")

local M = {}

local uv = vim.uv

-- Where the wiki is when no option says.
M.default_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "neo", "wiki")

-- What a new index.md holds. The comments mark the list of projects,
-- which is everything between them.
M.INDEX_TEMPLATE = {
    "# Wiki",
    "",
    "## Projects",
    "",
    "<!-- wiki:projects -->",
    "<!-- /wiki:projects -->",
}

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

-- The wiki section of overrides.lua, or {} when the file or the section
-- is absent. A broken file is reported, as projects does, not ignored.
local function overrides()
    local ok, cfg = pcall(require, "neo.overrides")
    if not ok then
        if not tostring(cfg):find("not found", 1, true) then
            notify("failed to load overrides.lua:\n" .. tostring(cfg), vim.log.levels.ERROR)
        end
        return {}
    end
    if type(cfg) ~= "table" or type(cfg.wiki) ~= "table" then
        return {}
    end
    return cfg.wiki
end

--- The wiki directory.
function M.dir()
    return paths.dir
end

-- Makes the wiki directory and its index.md when they aren't there.
-- Returns the index's path, or nil after saying what went wrong.
local function ensure_index()
    local index = paths.index()
    if uv.fs_stat(index) then
        return index
    end
    local ok, err = pcall(function()
        vim.fn.mkdir(paths.dir, "p")
        assert(vim.fn.writefile(M.INDEX_TEMPLATE, index) == 0, "couldn't write " .. index)
    end)
    if not ok then
        notify(("couldn't make the wiki in %s: %s"):format(paths.dir, tostring(err)), vim.log.levels.ERROR)
        return nil
    end
    return index
end

--- :Wiki index. Opens the front page, from wherever you are; the toggle
--- key comes back from it. Returns true, or false.
function M.index()
    local file = ensure_index()
    if not file or not toggle.go(file) then
        return false
    end
    -- (reading it refreshed the list; this is for one already open)
    index.refresh(0)
    return true
end

-- Where the toggle goes from outside the wiki: the page of the window's
-- project and its title, or the index when the working directory isn't a
-- project (or its page is another project's).
local function current_page()
    local dir = vim.fn.getcwd()
    local page = wprojects.at(dir)
    if page and not page.shadowed_by then
        return page.path, page.name
    end
    if page then
        notify(("%s shares its page's name with %s, which has it; here is the index")
            :format(page.label, page.shadowed_by), vim.log.levels.WARN)
    else
        notify(("%s isn't a project; here is the index"):format(vim.fn.fnamemodify(dir, ":~")))
    end
    return ensure_index()
end

--- :Wiki project. With no name, the toggle: to the notes of the project
--- you're in, or back from them. With one, that project's page.
function M.project(name)
    if not name or vim.trim(name) == "" then
        local went = toggle.toggle(current_page)
        if went and index.is_index(0) then
            index.refresh(0)
        end
        return went
    end
    local page, err = wprojects.named(name)
    if not page then
        notify(err, vim.log.levels.WARN)
        return false
    end
    if page.shadowed_by then
        notify(("%s shares its page's name with %s, which has it")
            :format(page.label, page.shadowed_by), vim.log.levels.WARN)
        return false
    end
    return toggle.go(page.path, page.name)
end

--- The toggle, for a key.
function M.toggle()
    return M.project()
end

--- What the statusline shows for the file at path (absolute): "Wiki: "
--- and its place in the wiki, a project's page by the project's directory
--- there and what follows it; nil for a file that isn't in the wiki. The
--- statusline asks on every redraw, and is answered afresh each time: a
--- remembered answer could be a wrong one, kept.
function M.label(path)
    local rel = paths.relative(path)
    if not rel then
        return nil
    end
    local in_project = rel:match("^[^/]+/[^/]+/(.+/.+)$")
    if in_project and paths.key(rel:match("^[^/]+")) == paths.key(paths.PROJECTS) then
        return "Wiki: " .. in_project
    end
    return "Wiki: " .. rel
end

--- :Wiki check. What the wiki makes of the current buffer, for when a
--- page isn't treated as one: the directory, the buffer's name, both in
--- their real form, and what follows from them.
function M.check()
    local name = vim.api.nvim_buf_get_name(0)
    local statusline = vim.go.statusline
    local lines = {
        "dir          " .. tostring(paths.dir),
        "dir, real    " .. tostring(paths.dir and paths.root()),
        "buffer       " .. name,
        "buffer, real " .. (name ~= "" and paths.real(name) or ""),
        "in the wiki  " .. tostring(name ~= "" and paths.relative(name) or nil),
        "a page       " .. tostring(paths.is_page(0)),
        "has <CR>     " .. tostring(vim.fn.maparg("<CR>", "n", false, true).buffer == 1),
        "label        " .. tostring(name ~= "" and M.label(name) or nil),
        "statusline   " .. (statusline:find("picker.statusline", 1, true) and "neo's" or "not neo's: " .. statusline),
        "shown        " .. require("neo.plugins.picker.statusline").file(),
        "nvim         " .. tostring(vim.version()),
    }
    notify("\n" .. table.concat(lines, "\n"))
    return lines
end

--- :Wiki projects. Opens the index when you aren't in it, and brings
--- its list of projects up to date; an index with no list gets one under
--- the cursor's line.
function M.projects()
    if not index.is_index(0) and not M.index() then
        return false
    end
    local ok = index.insert()
    if ok then
        notify("the project list is up to date")
    end
    return ok
end

--- :Wiki pages
function M.pages()
    return require("neo.plugins.wiki.find").pages()
end

--- :Wiki grep
function M.grep()
    return require("neo.plugins.wiki.find").grep()
end

--- :Wiki rename [new]
function M.rename(new)
    return require("neo.plugins.wiki.rename").rename_prompt(new)
end

--- :Wiki export [html|pdf] [all] [open]
function M.export(words)
    return require("neo.plugins.wiki.export").command(words)
end

--- :Wiki dir
function M.where()
    notify(vim.fn.fnamemodify(paths.dir, ":~"))
    return paths.dir
end

local SUBCOMMANDS = { "check", "dir", "export", "grep", "index", "pages", "project", "projects", "rename" }

--- Runs :Wiki with its arguments (a string).
function M.command(args)
    local sub, rest = (args or ""):match("^%s*(%S*)%s*(.-)%s*$")
    if sub == "" or sub == "index" then
        return M.index()
    elseif sub == "project" then
        return M.project(rest)
    elseif sub == "projects" then
        return M.projects()
    elseif sub == "pages" then
        return M.pages()
    elseif sub == "grep" then
        return M.grep()
    elseif sub == "rename" then
        return M.rename(rest)
    elseif sub == "export" then
        return M.export(rest)
    elseif sub == "dir" then
        return M.where()
    elseif sub == "check" then
        return M.check()
    end
    notify(("unknown command '%s'; the commands are %s"):format(sub, table.concat(SUBCOMMANDS, ", ")),
        vim.log.levels.ERROR)
    return nil
end

--- Completes :Wiki: the command, then a project for :Wiki project.
function M.complete(lead, line, pos)
    local typed = line:sub(1, pos):gsub("^%s*%S+%s+", "", 1)
    local sub, rest = typed:match("^(%S+)%s+(.*)$")
    if not sub then
        return vim.tbl_filter(function(s) return vim.startswith(s, lead) end, SUBCOMMANDS)
    end
    if sub == "export" then
        local used = vim.split(rest, "%s+", { trimempty = true })
        return vim.tbl_filter(function(word)
            return vim.startswith(word, lead) and not vim.tbl_contains(used, word)
        end, require("neo.plugins.wiki.export").WORDS)
    end
    if sub ~= "project" then
        return {}
    end
    -- A label can hold spaces, and completion replaces only the last word.
    local keep = #rest - #lead
    local out = {}
    for _, label in ipairs(wprojects.labels()) do
        if vim.startswith(label, rest) then
            out[#out + 1] = label:sub(keep + 1)
        end
    end
    return out
end

-- A page read or about to be made: give it its keys, and the index its
-- list of projects.
local function on_page(ev)
    if paths.is_page(ev.buf) then
        nav.attach(ev.buf)
        if ev.event == "BufReadPost" and index.is_index(ev.buf) then
            index.refresh(ev.buf)
        end
    end
end

-- A page about to be written: make the directories it is in, and bring
-- the index's list up to date in what is written.
local function before_write(ev)
    if paths.is_page(ev.buf) then
        pcall(vim.fn.mkdir, vim.fs.dirname(vim.api.nvim_buf_get_name(ev.buf)), "p")
        if index.is_index(ev.buf) then
            index.refresh(ev.buf, { write = false })
        end
    end
end

-- The option name from setup's opts or overrides.lua, when it is a path
-- or a name: a string with something in it. Anything else is reported.
local function text_option(opts, over, name)
    local value = opts[name]
    if value == nil then value = over[name] end
    if value == nil then return nil end
    if type(value) ~= "string" or vim.trim(value) == "" then
        notify(name .. " has to be text; using the default", vim.log.levels.ERROR)
        return nil
    end
    return vim.trim(value)
end

--- opts.dir, opts.export_dir, opts.pdf_engine, opts.pdf_template (see the top of this file).
function M.setup(opts)
    opts = opts or {}
    local over = overrides()
    local dir = opts.dir or over.dir
    if dir ~= nil and (type(dir) ~= "string" or vim.trim(dir) == "") then
        notify("dir has to be a path; using the default", vim.log.levels.ERROR)
        dir = nil
    end
    paths.dir = dir and require("neo.plugins.projects").resolve(vim.trim(dir))
        or vim.fs.normalize(M.default_dir)

    local export = require("neo.plugins.wiki.export")
    local export_dir = text_option(opts, over, "export_dir")
    export.dir = export_dir and require("neo.plugins.projects").resolve(export_dir) or nil
    export.engine = text_option(opts, over, "pdf_engine")
    local template = text_option(opts, over, "pdf_template")
    export.template = template and require("neo.plugins.projects").resolve(template) or nil

    if not M.labelling then
        M.labelling = true
        require("neo.plugins.picker.statusline").add_labeler(function(path) return M.label(path) end)
    end

    local group = vim.api.nvim_create_augroup("neo.wiki", { clear = true })
    vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
        group = group,
        pattern = "*.md",
        callback = on_page,
    })
    vim.api.nvim_create_autocmd("BufWritePre", {
        group = group,
        pattern = "*.md",
        callback = before_write,
    })
    vim.api.nvim_create_user_command("Wiki", function(o) M.command(o.args) end, {
        nargs = "*",
        complete = M.complete,
        desc = "Wiki: index, project, projects, pages, grep, rename, export, dir, or check",
    })
end

return M
