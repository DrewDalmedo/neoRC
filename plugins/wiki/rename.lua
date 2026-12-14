-- lua/neo/plugins/wiki/rename.lua
-- Keeping links right when pages move.
--
-- :Wiki rename [new] renames the current page. new is read like a link's
-- target: relative to the page's directory, / for the wiki's own, and .md
-- added when it has no extension. With none given, it is asked for.
--
-- moved() is for whatever else moves things (Harbor calls it after a
-- save): pages and directories that moved inside the wiki, and a project
-- whose directory was renamed, whose notes then move with it from
-- projects/<tag>/<old name>/ to the new name's.
--
-- Either way, every page's links are then put right, in one pass:
--   a link to something that moved points to where it is now
--   a link in a page that moved still points to what it pointed to
-- A link is rewritten only when it would otherwise lead somewhere else;
-- the rest of the line, the link's text, its #heading and its style (a
-- leading /, a missing .md) stay as they were. Links out of the wiki and
-- links with a scheme are left alone. A page open in a buffer is changed
-- there, and written unless it already had changes of yours; other pages
-- are rewritten on disk, keeping their line endings.
--
-- Nothing is ever deleted, and nothing is renamed onto something that
-- exists.

local link = require("neo.plugins.wiki.link")
local paths = require("neo.plugins.wiki.paths")

local M = {}

local api = vim.api
local uv = vim.uv

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

local function parts_of(path)
    return vim.split(path, "/", { plain = true, trimempty = true })
end

--- The directory of rel, a path relative to the wiki ("" for the wiki's
--- own).
function M.dirname(rel)
    return rel:match("^(.*)/[^/]*$") or ""
end

--- What a link's path means on a page in dir, both relative to the wiki:
--- a leading / starts from the wiki's own directory. nil when it leads out
--- of the wiki.
function M.join(dir, path)
    local out = path:match("^/") and {} or parts_of(dir)
    for _, part in ipairs(parts_of(path)) do
        if part == ".." then
            if #out == 0 then return nil end
            out[#out] = nil
        elseif part ~= "." then
            out[#out + 1] = part
        end
    end
    return table.concat(out, "/")
end

--- The path from dir to to, both relative to the wiki: what a link on a
--- page in dir says to reach to.
function M.relpath(dir, to)
    local a, b = parts_of(dir), parts_of(to)
    local same = 0
    while same < #a and same < #b and paths.key(a[same + 1]) == paths.key(b[same + 1]) do
        same = same + 1
    end
    local out = {}
    for _ = same + 1, #a do out[#out + 1] = ".." end
    for i = same + 1, #b do out[#out + 1] = b[i] end
    return #out > 0 and table.concat(out, "/") or "."
end

-- Where rel is after moves ({ { from, to } }, relative to the wiki), or
-- nil when it didn't move; back = true asks where it was before them.
local function mapped(rel, moves, back)
    for _, move in ipairs(moves) do
        local from, to = move.from, move.to
        if back then from, to = to, from end
        if paths.key(rel) == paths.key(from) then
            return to
        end
        local prefix = from .. "/"
        if #rel > #prefix and paths.key(rel:sub(1, #prefix)) == paths.key(prefix) then
            return to .. "/" .. rel:sub(#prefix + 1)
        end
    end
    return nil
end

-- The target a link on the page now at page (before: was) should have
-- after moves, or nil when it is right as it stands.
local function retarget(target, page, was, moves)
    local parsed = link.parse(target)
    local path = parsed.path
    if parsed.url or not path or path == "" or path:match("^~") or path:match("^%a:[/\\]") then
        return nil
    end
    local rooted = path:match("^/") ~= nil
    local slash = path:match("/$") and "/" or ""
    local meant = M.join(M.dirname(was), path)
    if not meant then return nil end
    local now = mapped(meant, moves)
    local bare = false
    if not now and not vim.fs.basename(meant):find(".", 2, true) then
        -- "page" for page.md
        now = mapped(meant .. ".md", moves)
        bare = now ~= nil
    end
    now = now or meant
    if bare then
        now = now:gsub("%.[mM][dD]$", "")
    end
    -- right already: it still leads where it should
    if M.join(M.dirname(page), path) == now then
        return nil
    end
    local new = rooted and ("/" .. now) or M.relpath(M.dirname(page), now)
    local anchor = target:match("#.*$") or ""
    return link.encode(new .. (new:sub(-1) ~= "/" and slash or "")) .. anchor
end

--- lines of the page now at page (before the moves: was) with their links
--- put right, and whether any changed. All three are relative to the wiki.
function M.rewrite(lines, page, was, moves)
    local out, changed = {}, false
    for row, line in ipairs(lines) do
        local links = link.all(line)
        for i = #links, 1, -1 do
            local l = links[i]
            local new = retarget(l.target, page, was, moves)
            if new then
                line = line:sub(1, l.target_first - 1) .. new .. line:sub(l.target_last + 1)
                changed = true
            end
        end
        out[row] = line
    end
    return out, changed
end

-- Rewrites the page at rel. Returns whether it changed.
local function relink_page(rel, moves)
    local was = mapped(rel, moves, true) or rel
    local file = vim.fs.joinpath(paths.dir, rel)
    local buf = paths.buffer(file)
    if buf and api.nvim_buf_is_loaded(buf) then
        local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
        local new, changed = M.rewrite(lines, rel, was, moves)
        if not changed or not vim.bo[buf].modifiable then
            return false
        end
        local was_modified = vim.bo[buf].modified
        for row, line in ipairs(new) do
            if line ~= lines[row] then
                api.nvim_buf_set_lines(buf, row - 1, row, false, { line })
            end
        end
        if not was_modified then
            pcall(api.nvim_buf_call, buf, function() vim.cmd("silent write") end)
        end
        return true
    end
    local f = io.open(file, "rb")
    if not f then return false end
    local text = f:read("*a")
    f:close()
    -- (a line keeps its \r, so the file keeps its line endings)
    local new, changed = M.rewrite(vim.split(text, "\n", { plain = true }), rel, was, moves)
    if not changed then
        return false
    end
    local tmp = ("%s.%d.tmp"):format(file, uv.os_getpid())
    f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(table.concat(new, "\n"))
    f:close()
    if not ok or not uv.fs_rename(tmp, file) then
        os.remove(tmp)
        return false
    end
    return true
end

--- Puts every page's links right after moves ({ { from, to } }, paths
--- relative to the wiki, already carried out). Returns how many pages
--- changed.
function M.relink(moves)
    local count = 0
    for _, rel in ipairs(require("neo.plugins.wiki.find").list()) do
        if relink_page(rel, moves) then
            count = count + 1
        end
    end
    return count
end

-- Gives buf the name new, without the old name staying behind as a
-- buffer of its own, and reads it back when it has no changes (or the
-- next :w would say the file exists).
local function rename_buffer(buf, new)
    local old = api.nvim_buf_get_name(buf)
    if not pcall(api.nvim_buf_set_name, buf, new) then
        return
    end
    for _, other in ipairs(api.nvim_list_bufs()) do
        if other ~= buf and api.nvim_buf_get_name(other) == old and not api.nvim_buf_is_loaded(other) then
            pcall(api.nvim_buf_delete, other, { force = true })
        end
    end
    if api.nvim_buf_is_loaded(buf) and not vim.bo[buf].modified then
        pcall(api.nvim_buf_call, buf, function() vim.cmd("silent keepalt edit") end)
    end
end

-- The buffers of files at or under old (absolute) take their names under
-- new.
local function rename_buffers(old, new)
    old = paths.normal(old)
    for _, buf in ipairs(api.nvim_list_bufs()) do
        local name = api.nvim_buf_get_name(buf)
        if name ~= "" and vim.bo[buf].buftype == "" then
            name = paths.normal(name)
            if paths.key(name) == paths.key(old) then
                rename_buffer(buf, new)
            elseif #name > #old and paths.key(name:sub(1, #old + 1)) == paths.key(old .. "/") then
                rename_buffer(buf, new .. name:sub(#old + 1))
            end
        end
    end
end

local function said(count)
    if count == 0 then
        return "no links to update"
    end
    return ("updated the links in %d page%s"):format(count, count == 1 and "" or "s")
end

--- Renames the current page to new (see the top of this file). Returns
--- the new path relative to the wiki, or nil after saying why not.
function M.rename(new)
    local buf = api.nvim_get_current_buf()
    local old_rel = paths.is_page(buf) and paths.relative(api.nvim_buf_get_name(buf))
    if not old_rel then
        notify("not a wiki page", vim.log.levels.WARN)
        return nil
    end
    if paths.key(old_rel) == paths.key(paths.INDEX) then
        notify("the index keeps its name", vim.log.levels.WARN)
        return nil
    end
    new = vim.trim(new or "")
    if new == "" then
        notify("a page needs a name", vim.log.levels.WARN)
        return nil
    end
    local new_rel = M.join(M.dirname(old_rel), (new:gsub("\\", "/")))
    if not new_rel or new_rel == "" or new:match("[/\\]$") then
        notify("that isn't a page in the wiki: " .. new, vim.log.levels.WARN)
        return nil
    end
    if not vim.fs.basename(new_rel):find(".", 2, true) then
        new_rel = new_rel .. ".md"
    end
    if new_rel == old_rel then
        notify("that is its name already")
        return nil
    end
    local old_file = vim.fs.joinpath(paths.dir, old_rel)
    local new_file = vim.fs.joinpath(paths.dir, new_rel)
    -- (a change of case only is the same file where case doesn't count)
    local taken = uv.fs_lstat(new_file)
    local old_stat = uv.fs_stat(old_file)
    if taken and not (old_stat and paths.fold(new_rel) == paths.fold(old_rel)
            and taken.ino == old_stat.ino and taken.dev == old_stat.dev) then
        notify(new_rel .. " already exists", vim.log.levels.WARN)
        return nil
    end
    if vim.bo[buf].modified or not old_stat then
        local ok, err = pcall(vim.cmd, "silent write")
        if not ok then
            notify("the page couldn't be saved first: " .. tostring(err):gsub("^.-(E%d+:)", "%1"),
                vim.log.levels.ERROR)
            return nil
        end
    end
    local made, err = pcall(vim.fn.mkdir, vim.fs.dirname(new_file), "p")
    local ok
    if made then
        ok, err = uv.fs_rename(old_file, new_file)
    end
    if not ok then
        notify(("couldn't rename %s: %s"):format(old_rel, tostring(err)), vim.log.levels.ERROR)
        return nil
    end
    rename_buffers(old_file, new_file)
    local count = M.relink({ { from = old_rel, to = new_rel } })
    pcall(vim.cmd, "redrawstatus!")
    notify(("renamed %s to %s; %s"):format(old_rel, new_rel, said(count)))
    return new_rel
end

--- :Wiki rename [new]: M.rename, asking for the name when none is given.
function M.rename_prompt(new)
    if new and vim.trim(new) ~= "" then
        return M.rename(new)
    end
    if not paths.is_page(0) then
        notify("not a wiki page", vim.log.levels.WARN)
        return nil
    end
    local current = vim.fs.basename(paths.relative(api.nvim_buf_get_name(0)))
    vim.ui.input({ prompt = "Rename the page to: ", default = current }, function(name)
        if name and vim.trim(name) ~= "" then
            M.rename(name)
        end
    end)
end

-- A project's directory moved from from to to: its notes move to the
-- name it has now. Returns the move, relative to the wiki, or nil.
local function follow_project(from, to)
    local projects = require("neo.plugins.projects")
    local stat = uv.fs_stat(to)
    if not stat or stat.type ~= "directory" then return nil end
    local old_tag = projects.scan_tag(vim.fs.dirname(from))
    local item = projects.find(to, true)
    if not old_tag or not item then return nil end
    local base = vim.fs.joinpath(paths.dir, paths.PROJECTS)
    local function place(tag, name)
        tag = paths.spelled(base, paths.slug(tag))
        name = paths.spelled(vim.fs.joinpath(base, tag), paths.slug(name))
        return paths.PROJECTS .. "/" .. tag .. "/" .. name
    end
    local old_rel = place(old_tag, vim.fs.basename(from))
    local old_dir = vim.fs.joinpath(paths.dir, old_rel)
    if not uv.fs_stat(old_dir) then return nil end
    local new_rel = place(item.tag, item.name)
    if paths.fold(new_rel) == paths.fold(old_rel) then return nil end
    local new_dir = vim.fs.joinpath(paths.dir, new_rel)
    if uv.fs_lstat(new_dir) then
        notify(("the notes of %s stay in %s: %s has notes already")
            :format(vim.fs.basename(from), old_rel, item.name), vim.log.levels.WARN)
        return nil
    end
    local ok, err = pcall(vim.fn.mkdir, vim.fs.dirname(new_dir), "p")
    if ok then
        ok, err = uv.fs_rename(old_dir, new_dir)
    end
    if not ok then
        notify(("couldn't move the notes of %s: %s"):format(vim.fs.basename(from), tostring(err)),
            vim.log.levels.WARN)
        return nil
    end
    rename_buffers(old_dir, new_dir)
    notify(("the notes of %s are now %s's"):format(vim.fs.basename(from), item.name))
    return { from = old_rel, to = new_rel }
end

--- Files or directories moved, each { from, to } (absolute paths, the
--- moves already carried out): links follow what moved inside the wiki,
--- and a renamed project's notes follow it. Does nothing before setup().
--- Returns how many pages' links changed.
function M.moved(list)
    if not paths.dir or not uv.fs_stat(paths.dir) then
        return 0
    end
    local moves = {}
    for _, m in ipairs(list) do
        local from, to = paths.relative(m.from), paths.relative(m.to)
        if from and to then
            moves[#moves + 1] = { from = from, to = to }
        elseif not from and not to then
            moves[#moves + 1] = follow_project(m.from, m.to)
        end
    end
    if #moves == 0 then
        return 0
    end
    local count = M.relink(moves)
    if count > 0 then
        notify(said(count))
    end
    pcall(vim.cmd, "redrawstatus!")
    return count
end

return M
