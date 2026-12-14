-- lua/neo/plugins/wiki/find.lua
-- Finding pages, in the shared picker (neo.plugins.picker):
--   pages()  every page by its path in the wiki, fuzzy-matched
--   grep()   a search of every page's text, live, as Scope's is
-- A chosen page opens as the project page toggle opens one, so the toggle
-- key goes back to where you were.
--
-- The pages are listed by a walk of the wiki's own, not Scope's file
-- scan: that one skips directories called build, dist, vendor and the
-- like, which here are projects' names.

local picker = require("neo.plugins.picker")
local paths = require("neo.plugins.wiki.paths")
local toggle = require("neo.plugins.wiki.toggle")

local M = {}

local MAX_DEPTH = 12
local MAX_RESULTS = 1000
local MIN_QUERY_CHARS = 2

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

--- Every markdown file in the wiki, as paths relative to it, sorted
--- ignoring case. Directories starting with a dot (.git) are left out.
function M.list()
    local out = {}
    local function walk(dir, rel, depth)
        if depth > MAX_DEPTH then return end
        pcall(function()
            for name, kind in vim.fs.dir(dir) do
                local path = vim.fs.joinpath(dir, name)
                local here = rel == "" and name or (rel .. "/" .. name)
                if kind == "link" then
                    local stat = vim.uv.fs_stat(path)
                    kind = stat and stat.type
                end
                if kind == "directory" then
                    if name:sub(1, 1) ~= "." then
                        walk(path, here, depth + 1)
                    end
                elseif kind == "file" and name:lower():match("%.md$") then
                    out[#out + 1] = here
                end
            end
        end)
    end
    walk(paths.dir, "", 0)
    table.sort(out, function(a, b)
        local la, lb = paths.fold(a), paths.fold(b)
        if la ~= lb then return la < lb end
        return a < b
    end)
    return out
end

-- Opens the page at rel, at line and col when given.
local function open(rel, line, col)
    if toggle.go(vim.fs.joinpath(paths.dir, rel)) and line then
        pcall(vim.api.nvim_win_set_cursor, 0, { line, math.max((col or 1) - 1, 0) })
    end
end

--- :Wiki pages. Returns the picker, or nil when there are no pages.
function M.pages()
    local items = {}
    for i, rel in ipairs(M.list()) do
        items[i] = { display = rel }
    end
    if #items == 0 then
        notify("no pages yet; :Wiki makes the first")
        return nil
    end
    return picker.open({
        title = " Wiki pages ",
        items = items,
        on_select = function(item) open(item.display) end,
    })
end

--- :Wiki grep. Returns the picker, or nil when there is no wiki yet.
function M.grep()
    local grep = require("neo.plugins.scope.grep")
    local cwd = paths.dir
    if not vim.uv.fs_stat(cwd) then
        notify("no pages yet; :Wiki makes the first")
        return nil
    end
    local seen, job, p = {}, nil, nil

    local function stop_job()
        if job then
            job.stop()
            job = nil
        end
    end

    local function add_match(file, lnum, col, text)
        if not p:valid() then return end
        if p:count() >= MAX_RESULTS then
            stop_job()
            return
        end
        file = file:gsub("\\", "/")
        local key = file .. ":" .. lnum .. ":" .. col
        if seen[key] then return end
        seen[key] = true
        p:add_items({ {
            display = ("%s:%d:%d  %s"):format(file, lnum, col, text),
            rel = file, lnum = lnum, col = col,
        } })
    end

    p = picker.open({
        title = " Wiki grep ",
        filter = "none",
        on_select = function(item) open(item.rel, item.lnum, item.col) end,
        on_close = stop_job,
        on_query = function(query)
            stop_job()
            seen = {}
            p:set_items({})
            if #query < MIN_QUERY_CHARS then return end
            job = grep.run(query, {
                cwd = cwd,
                -- for the tools that don't leave .git out themselves
                ignored = function(file) return file:match("^%.git[/\\]") ~= nil end,
            }, add_match)
        end,
    })
    return p
end

return M
