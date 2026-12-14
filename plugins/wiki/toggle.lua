-- lua/neo/plugins/wiki/toggle.lua
-- The project page toggle: one key from wherever you are to the notes of
-- the project you're in, and the same key back.
--
-- Going: from any buffer that isn't a page, the current window shows the
-- page of the project its working directory belongs to (:lcd and :tcd
-- count), and remembers the buffer it showed and the view of it, in
-- w:wiki_return. A page that doesn't exist yet opens holding its title,
-- unmodified, so leaving it untouched makes no file. A working directory
-- that isn't a project gets the wiki's index instead, and is told so: the
-- key always lands somewhere to write.
--
-- Coming back: from any page (the one it opened, or one reached from it
-- through links), the page is written if it changed, and the window shows
-- what it showed before, as it showed it. A write that fails stays on the
-- page. In a window that remembers nothing (the page was opened some
-- other way) the key goes to the alternate buffer.
--
-- Each window has its own place to return to, and it goes when the window
-- does.

local nav = require("neo.plugins.wiki.nav")
local paths = require("neo.plugins.wiki.paths")

local M = {}

local api = vim.api

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

local function vim_error(err)
    err = tostring(err)
    return err:match("E%d+:.*") or err
end

-- Whether file is in a loaded buffer already, where Neovim keeps the
-- cursor's place itself.
local function loaded(file)
    local buf = paths.buffer(file)
    return buf ~= nil and api.nvim_buf_is_loaded(buf)
end

--- Shows file (a page) in the current window, remembering what the
--- window showed unless that was a page too. A page not written yet
--- starts out holding title (unmodified); one opened afresh goes to
--- where the cursor last was in it. Returns true, or false.
function M.go(file, title)
    local buf = api.nvim_get_current_buf()
    local from = not paths.is_page(buf) and { buf = buf, view = vim.fn.winsaveview() } or nil
    local was_loaded = loaded(file)
    if not nav.open(file) then
        return false
    end
    if from then
        vim.w.wiki_return = from
        vim.w.wiki_back = nil
    end
    if was_loaded then
        return true
    end
    if vim.uv.fs_stat(file) then
        local mark = api.nvim_buf_get_mark(0, '"')
        if mark[1] > 0 and mark[1] <= api.nvim_buf_line_count(0) then
            pcall(api.nvim_win_set_cursor, 0, mark)
        end
    elseif title and api.nvim_buf_line_count(0) == 1 and api.nvim_get_current_line() == "" then
        api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. title, "" })
        vim.bo.modified = false
        api.nvim_win_set_cursor(0, { 2, 0 })
    end
    return true
end

--- From a page, back to what this window showed before the toggle (see
--- the top of this file). Returns true, or false.
function M.back()
    if vim.bo.modified then
        local ok, err = pcall(vim.cmd, "silent update")
        if not ok then
            notify("staying here, the page couldn't be saved: " .. vim_error(err), vim.log.levels.ERROR)
            return false
        end
    end
    local from = vim.w.wiki_return
    vim.w.wiki_return = nil
    if from then
        if not api.nvim_buf_is_valid(from.buf) then
            notify("the buffer you came from is gone")
            return false
        end
        local ok, err = pcall(api.nvim_win_set_buf, 0, from.buf)
        if not ok then
            notify(vim_error(err), vim.log.levels.ERROR)
            return false
        end
        vim.fn.winrestview(from.view)
        vim.w.wiki_back = nil
        return true
    end
    local alt = vim.fn.bufnr("#")
    if alt > 0 and alt ~= api.nvim_get_current_buf() and api.nvim_buf_is_valid(alt) then
        local ok, err = pcall(api.nvim_win_set_buf, 0, alt)
        if not ok then
            notify(vim_error(err), vim.log.levels.ERROR)
        end
        return ok
    end
    notify("nowhere to go back to")
    return false
end

--- The toggle. page() gives where it goes from outside the wiki: a file
--- and the title a new one starts with.
function M.toggle(page)
    if paths.is_page(0) then
        return M.back()
    end
    local file, title = page()
    if not file then
        return false
    end
    return M.go(file, title)
end

return M
