-- lua/neo/plugins/wiki/nav.lua
-- Getting around pages: following the link under the cursor, going back,
-- stepping from link to link, and turning words into links. attach() gives
-- a page its keys (see init.lua for the list).
--
-- A link's target is a file: relative to the page it is on, or to the
-- wiki directory when it starts with /. One with no extension gets .md
-- unless a file of exactly that name exists, and a directory means its
-- index.md. "#heading" after it (or alone) goes to that heading. A target
-- with a scheme (https://...) opens outside Neovim, through vim.ui.open.
--
-- A page that doesn't exist opens as an empty buffer; its directories are
-- made when it is first written (init.lua), so a link that was only tried
-- leaves nothing behind.
--
-- Each window remembers where <CR> was pressed, in w:wiki_back, and <BS>
-- returns there, one step at a time.

local link = require("neo.plugins.wiki.link")
local list = require("neo.plugins.wiki.list")
local paths = require("neo.plugins.wiki.paths")

local M = {}

local api = vim.api
local uv = vim.uv

local function notify(msg, level)
    vim.notify("wiki: " .. msg, level or vim.log.levels.INFO)
end

local function vim_error(err)
    err = tostring(err)
    return err:match("E%d+:.*") or err
end

--- The file a link's path means on the page at from (both absolute):
--- see the top of this file.
function M.resolve(path, from)
    local file
    if path:match("^/") then
        file = vim.fs.joinpath(paths.dir, (path:gsub("^/+", "")))
    elseif path:match("^~") or path:match("^%a:[/\\]") then
        file = path
    else
        file = vim.fs.joinpath(vim.fs.dirname(from), path)
    end
    file = vim.fs.normalize(file, { expand_env = false })
    local stat = uv.fs_stat(file)
    if stat and stat.type == "directory" then
        return vim.fs.joinpath(file, paths.INDEX)
    end
    if not stat and not vim.fs.basename(file):find(".", 2, true) then
        return file .. ".md"
    end
    return file
end

--- Opens file in the current window. Returns true, or false after
--- saying why not.
function M.open(file)
    -- (:edit of the file already shown would refuse to drop its changes)
    if vim.fn.bufnr(file) == api.nvim_get_current_buf() then
        return true
    end
    local ok, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(file))
    if not ok then
        notify(vim_error(err), vim.log.levels.ERROR)
    end
    return ok
end

--- Puts the cursor on the heading whose anchor is anchor. Returns
--- whether there is one. A repeated heading's later ones are "name-1",
--- "name-2", as GitHub numbers them.
function M.goto_anchor(anchor)
    anchor = vim.fn.tolower(anchor)
    local seen = {}
    for row, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
        local text = link.heading(line)
        if text then
            local name = link.anchor(text)
            local n = seen[name] or 0
            seen[name] = n + 1
            if (n == 0 and name or name .. "-" .. n) == anchor then
                api.nvim_win_set_cursor(0, { row, 0 })
                return true
            end
        end
    end
    return false
end

local function push_back()
    local stack = vim.w.wiki_back or {}
    local pos = api.nvim_win_get_cursor(0)
    stack[#stack + 1] = { api.nvim_get_current_buf(), pos[1], pos[2] }
    vim.w.wiki_back = stack
end

-- The word under the cursor as { first, last } byte indexes (from 1) of
-- line, or nil when the cursor isn't on one.
local function word_at(line, col)
    local from = 0
    while true do
        local found = vim.fn.matchstrpos(line, [[\k\+]], from)
        local first, last = found[2], found[3]
        if first < 0 then return nil end
        if col >= first and col < last then
            return { first + 1, last }
        end
        if first > col then return nil end
        from = last
    end
end

-- Replaces line's bytes first..last with a link to a page named after
-- them, leaving the cursor on it.
local function wrap(row, line, first, last)
    local text = line:sub(first, last)
    if vim.trim(text) == "" then return false end
    local made = link.make(text, paths.slug(vim.trim(text)) .. ".md")
    api.nvim_buf_set_text(0, row - 1, first - 1, row - 1, last, { made })
    api.nvim_win_set_cursor(0, { row, first })
    return true
end

--- <CR>: follows the link under the cursor; on a word that isn't in one,
--- makes it a link to a page of that name.
function M.follow()
    local row, col = unpack(api.nvim_win_get_cursor(0))
    local line = api.nvim_get_current_line()
    local found = link.at(line, col)
    if not found then
        local word = word_at(line, col)
        if not word then
            notify("no link or word under the cursor")
            return false
        end
        return wrap(row, line, word[1], word[2])
    end
    local target = link.parse(found.target)
    if target.url then
        local ok, err = pcall(vim.ui.open, target.url)
        if not ok then
            notify(("couldn't open %s: %s"):format(target.url, tostring(err)), vim.log.levels.ERROR)
        end
        return ok
    end
    if target.path == "" then
        if not target.anchor or target.anchor == "" then
            notify("the link has no target")
            return false
        end
        push_back()
        if not M.goto_anchor(target.anchor) then
            notify("no heading #" .. target.anchor, vim.log.levels.WARN)
        end
        return true
    end
    local file = M.resolve(target.path, api.nvim_buf_get_name(0))
    push_back()
    if not M.open(file) then
        local stack = vim.w.wiki_back
        stack[#stack] = nil
        vim.w.wiki_back = stack
        return false
    end
    if target.anchor and target.anchor ~= "" and not M.goto_anchor(target.anchor) then
        notify("no heading #" .. target.anchor, vim.log.levels.WARN)
    end
    return true
end

--- <CR> in Visual mode: makes the selection, within one line, a link.
function M.wrap_selection()
    local mode = vim.fn.mode()
    local a, b = vim.fn.getpos("v"), vim.fn.getpos(".")
    vim.cmd([[execute "normal! \<Esc>"]])
    if a[2] ~= b[2] then
        notify("a link's text has to be on one line", vim.log.levels.WARN)
        return false
    end
    local row = a[2]
    local line = api.nvim_buf_get_lines(0, row - 1, row, false)[1]
    local first, last = math.min(a[3], b[3]), math.max(a[3], b[3])
    if mode == "V" then
        first = #line:match("^%s*") + 1
        last = #line:gsub("%s+$", "")
    else
        -- through the end of the last character, which may be several bytes
        last = math.min(last + #vim.fn.strcharpart(line:sub(last), 0, 1) - 1, #line)
    end
    if last < first then return false end
    return wrap(row, line, first, last)
end

--- <BS>: back to where the last <CR> in this window was pressed.
function M.back()
    local stack = vim.w.wiki_back or {}
    while #stack > 0 do
        local buf, row, col = unpack(stack[#stack])
        stack[#stack] = nil
        if api.nvim_buf_is_valid(buf) then
            vim.w.wiki_back = stack
            local ok, err = pcall(api.nvim_win_set_buf, 0, buf)
            if not ok then
                notify(vim_error(err), vim.log.levels.ERROR)
                return false
            end
            pcall(api.nvim_win_set_cursor, 0, { row, col })
            return true
        end
    end
    vim.w.wiki_back = stack
    notify("no page to go back to")
    return false
end

--- <Tab> and <S-Tab>: the cursor onto the next link (step 1) or the
--- previous one (step -1), around the end of the page.
function M.step(step)
    local row, col = unpack(api.nvim_win_get_cursor(0))
    local lines = api.nvim_buf_get_lines(0, 0, -1, false)
    local count = #lines
    for offset = 0, count do
        local r = (row - 1 + step * offset) % count + 1
        local links = link.all(lines[r])
        local from, to, by = 1, #links, 1
        if step < 0 then from, to, by = #links, 1, -1 end
        for i = from, to, by do
            -- (on the cursor's own line, only links wholly past it or
            -- before it: not the one it is on)
            local here = offset == 0
            if not here or (step > 0 and links[i].first - 1 > col)
                or (step < 0 and links[i].last - 1 < col) then
                -- onto the text's first byte, which is first counted from 0
                api.nvim_win_set_cursor(0, { r, links[i].first })
                return true
            end
        end
    end
    notify("no links on this page")
    return false
end

--- <C-Space>: toggles the checkboxes of lines first to last (default:
--- the cursor's line), as one change.
function M.toggle_boxes(first, last)
    first = first or api.nvim_win_get_cursor(0)[1]
    last = last or first
    if first > last then first, last = last, first end
    local lines = api.nvim_buf_get_lines(0, first - 1, last, false)
    local new, changed = list.toggle(lines)
    if not changed then
        if first == last then notify("not a list item") end
        return false
    end
    local pos = api.nvim_win_get_cursor(0)
    api.nvim_buf_set_lines(0, first - 1, last, false, new)
    pcall(api.nvim_win_set_cursor, 0, pos)
    return true
end

--- <C-Space> in Visual mode: the selected lines' checkboxes.
function M.toggle_selected_boxes()
    local first, last = vim.fn.line("v"), vim.fn.line(".")
    vim.cmd([[execute "normal! \<Esc>"]])
    return M.toggle_boxes(first, last)
end

--- Gives buf, a page, its keys.
function M.attach(buf)
    local function map(mode, lhs, fn, desc)
        vim.keymap.set(mode, lhs, fn, { buffer = buf, desc = "Wiki: " .. desc })
    end
    map("n", "<CR>", M.follow, "Follow or Make a Link")
    map("x", "<CR>", M.wrap_selection, "Make the Selection a Link")
    map("n", "<BS>", M.back, "Go Back")
    map("n", "<Tab>", function() M.step(1) end, "Next Link")
    map("n", "<S-Tab>", function() M.step(-1) end, "Previous Link")
    map("n", "<C-Space>", function() M.toggle_boxes() end, "Toggle the Checkbox")
    map("x", "<C-Space>", M.toggle_selected_boxes, "Toggle the Checkboxes")
end

return M
