-- lua/neo/plugins/wiki/index.lua
-- The list of projects in the wiki's index.md. The index is yours; two
-- comment lines mark the one part that is kept for you:
--
--   <!-- wiki:projects -->
--   - Code
--     - [alpha](projects/Code/alpha/index.md)
--   - Pinned
--     - [Gamma](projects/Pinned/Gamma/index.md)
--   <!-- /wiki:projects -->
--
-- Everything between them is replaced; nothing outside them is touched.
-- Without the comments there is no list (:Wiki projects puts them in), and
-- with only one of them, or more than one of either, nothing is changed
-- and you're told.
--
-- What is listed: every project the picker lists, and every
-- projects/<tag>/<name>/ in the wiki that has an index.md, so notes stay
-- listed when their project is untracked, deleted, or only on another
-- machine. A link to a page not written yet is fine: following it makes
-- the page. The order is by tag, then name, ignoring case, whatever order
-- the picker has them in, so two machines write the same list.
--
-- The list is brought up to date when the index is read, when :Wiki opens
-- it, and before it is written. A buffer that had no changes of yours is
-- written straight away, so a refresh never leaves it modified; one that
-- had them keeps them, with the new list, for your next :w.

local link = require("neo.plugins.wiki.link")
local paths = require("neo.plugins.wiki.paths")
local wprojects = require("neo.plugins.wiki.projects")

local M = {}

local api = vim.api

M.START = "<!-- wiki:projects -->"
M.FINISH = "<!-- /wiki:projects -->"

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

-- The names of dir's subdirectories.
local function subdirs(dir)
    local out = {}
    pcall(function()
        for name, kind in vim.fs.dir(dir) do
            if kind == "link" then
                local stat = vim.uv.fs_stat(vim.fs.joinpath(dir, name))
                kind = stat and stat.type
            end
            if kind == "directory" then
                out[#out + 1] = name
            end
        end
    end)
    return out
end

--- What the list holds: { tag, name, rel } for each page, sorted, and the
--- pages left out because another project has their name (see
--- projects.lua). pages is wprojects.pages(), given by the tests.
function M.entries(pages)
    pages = pages or wprojects.pages()
    local out, seen, shadowed = {}, {}, {}
    local function add(tag, name, rel)
        local key = paths.fold(rel)
        if not seen[key] then
            seen[key] = true
            out[#out + 1] = { tag = tag, name = name, rel = rel }
        end
    end
    for _, page in ipairs(pages) do
        if page.shadowed_by then
            shadowed[#shadowed + 1] = page
        else
            add(page.tag, page.name, page.rel)
        end
    end
    -- pages in the wiki whose project isn't one of this machine's
    local base = vim.fs.joinpath(paths.dir, paths.PROJECTS)
    for _, tag in ipairs(subdirs(base)) do
        for _, name in ipairs(subdirs(vim.fs.joinpath(base, tag))) do
            local rel = table.concat({ paths.PROJECTS, tag, name, paths.INDEX }, "/")
            if vim.uv.fs_stat(vim.fs.joinpath(paths.dir, rel)) then
                add(tag, name, rel)
            end
        end
    end
    -- by the directories, which are what two machines share
    local function parts(entry)
        local tag, name = entry.rel:match("^[^/]+/([^/]+)/([^/]+)/")
        return paths.fold(tag), paths.fold(name)
    end
    table.sort(out, function(a, b)
        local at, an = parts(a)
        local bt, bn = parts(b)
        if at ~= bt then return at < bt end
        if an ~= bn then return an < bn end
        return a.rel < b.rel
    end)
    return out, shadowed
end

--- The list's lines for entries (as M.entries gives them): each tag once,
--- its pages under it.
function M.block(entries)
    local out, group = {}, nil
    for _, entry in ipairs(entries) do
        local dir = paths.fold(entry.rel:match("^[^/]+/([^/]+)/"))
        if dir ~= group then
            group = dir
            out[#out + 1] = "- " .. entry.tag
        end
        out[#out + 1] = "  - " .. link.make(entry.name, entry.rel)
    end
    return out
end

--- Where the list is in lines: the rows of the two comments, or nil and
--- why not ("none" for no comments at all, else a sentence).
function M.find(lines)
    local starts, finishes = {}, {}
    for row, line in ipairs(lines) do
        local text = vim.trim(line)
        if text == M.START then
            starts[#starts + 1] = row
        elseif text == M.FINISH then
            finishes[#finishes + 1] = row
        end
    end
    if #starts == 0 and #finishes == 0 then
        return nil, "none"
    end
    if #starts ~= 1 or #finishes ~= 1 or starts[1] > finishes[1] then
        return nil, ("the project list needs one %s line and one %s line after it")
            :format(M.START, M.FINISH)
    end
    return { starts[1], finishes[1] }
end

--- lines with the list between its comments replaced by block. Returns
--- the new lines and whether they differ, or nil and why not (as M.find).
function M.render(lines, block)
    local at, why = M.find(lines)
    if not at then
        return nil, why
    end
    local out = {}
    for row = 1, at[1] do out[#out + 1] = lines[row] end
    for _, line in ipairs(block) do out[#out + 1] = line end
    for row = at[2], #lines do out[#out + 1] = lines[row] end
    return out, not vim.deep_equal(out, lines)
end

--- Whether buf is the wiki's index.md.
function M.is_index(buf)
    if not paths.is_page(buf) then
        return false
    end
    return paths.key(paths.relative(api.nvim_buf_get_name(buf))) == paths.key(paths.INDEX)
end

-- Shadowed projects already complained about, so each is only once.
local told = {}

local function tell_shadowed(shadowed)
    for _, page in ipairs(shadowed) do
        local key = page.label .. "\n" .. page.shadowed_by
        if not told[key] then
            told[key] = true
            notify(("%s isn't listed: its page would have the same name as %s's")
                :format(page.label, page.shadowed_by), vim.log.levels.WARN)
        end
    end
end

--- Brings the list in buf (the index) up to date. opts.write = false
--- leaves writing to whoever asked (a :w already under way); otherwise a
--- buffer that had no changes is written. Returns true when the list
--- changed, false when it didn't, or nil and why when it couldn't be
--- found (nothing is said about an index with no comments at all).
function M.refresh(buf, opts)
    opts = opts or {}
    buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
    if not vim.bo[buf].modifiable or vim.bo[buf].readonly then
        return false
    end
    local entries, shadowed = M.entries()
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    local at, why = M.find(lines)
    if not at then
        if why ~= "none" then
            notify(why, vim.log.levels.WARN)
        end
        return nil, why
    end
    tell_shadowed(shadowed)
    local block = M.block(entries)
    if vim.deep_equal(block, vim.list_slice(lines, at[1] + 1, at[2] - 1)) then
        return false
    end
    local was_modified = vim.bo[buf].modified
    api.nvim_buf_set_lines(buf, at[1], at[2] - 1, false, block)
    if not was_modified and opts.write ~= false then
        local ok = pcall(api.nvim_buf_call, buf, function()
            vim.cmd("silent noautocmd write")
        end)
        if not ok then
            -- not ours to leave modified: the list is rebuilt on the next read
            vim.bo[buf].modified = false
        end
    end
    return true
end

--- :Wiki projects, in the index: brings the list up to date, putting its
--- comments in under the cursor's line when the index has none.
function M.insert()
    local lines = api.nvim_buf_get_lines(0, 0, -1, false)
    local at, why = M.find(lines)
    if not at and why == "none" then
        local row = api.nvim_win_get_cursor(0)[1]
        api.nvim_buf_set_lines(0, row, row, false, { M.START, M.FINISH })
    end
    local changed, err = M.refresh(0, { write = false })
    if changed == nil then
        return false, err
    end
    return true
end

return M
