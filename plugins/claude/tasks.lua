-- lua/neo/plugins/claude/tasks.lua
-- Wiki checkboxes as tasks. :Claude task on an open checkbox in a wiki
-- page sends that item to a new agent, in a worktree of the project the
-- page belongs to (or of the working directory, for a page that is no
-- project's), with the page itself as context. When the agent's first
-- turn ends the box is ticked and a dated line with a one-line summary
-- and the branch's name goes in under it:
--
--   - [x] Make the parser accept trailing commas
--     - 2026-12-14: Added the case to list() and a test (branch claude/make-the-parser)
--
-- The wiki plugin is only read from here: its pages are plain files.
local M = {}

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

--- line as a checkbox item: { indent, marker, state ("open" or "done"),
--- text }, or nil.
function M.parse(line)
    local indent, marker, box, text = line:match("^(%s*)([-*+])%s+%[([ xX])%]%s+(.-)%s*$")
    if not indent then
        indent, marker, box, text = line:match("^(%s*)(%d+[.)])%s+%[([ xX])%]%s+(.-)%s*$")
    end
    if not indent or text == "" then return nil end
    return { indent = indent, marker = marker, state = box == " " and "open" or "done", text = text }
end

--- The project whose wiki pages include `file`: { label, project } or nil.
function M.project_of(file)
    local ok, pages = pcall(function() return require("neo.plugins.wiki.projects").pages() end)
    if not ok then return nil end
    local paths = require("neo.plugins.wiki.paths")
    file = paths.real(file)
    for _, page in ipairs(pages) do
        local dir = paths.real(vim.fs.dirname(page.path)) .. "/"
        if not page.file and not page.shadowed_by and file:sub(1, #dir) == dir then return page end
    end
end

--- What the agent is sent: the task, then the page it came from.
function M.prompt(text, label, lines)
    local out = { text, "" }
    out[#out + 1] = ("This task is a checkbox on the wiki page%s, which follows for context. "
        .. "The other items on it are not yours to do."):format(label and (" of the project " .. label) or "")
    vim.list_extend(out, { "", "```markdown" })
    local max = require("neo.plugins.claude.context").MAX_LINES
    for i, line in ipairs(lines) do
        if i > max then
            out[#out + 1] = ("... (%d more lines not shown)"):format(#lines - max)
            break
        end
        out[#out + 1] = line
    end
    vim.list_extend(out, { "```", "", "When you're done, end with one line that says what you did." })
    return table.concat(out, "\n")
end

--- Starts an agent on the checkbox at `row` of `buf` (default: under the
--- cursor). callback(agent) when it has started.
function M.start(buf, row, callback)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    row = row or vim.api.nvim_win_get_cursor(0)[1]
    local ok, paths = pcall(require, "neo.plugins.wiki.paths")
    if not ok or not paths.is_page(buf) then
        notify("this isn't a wiki page", vim.log.levels.WARN)
        return
    end
    local item = M.parse(vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or "")
    if not item then
        notify("the cursor isn't on a checkbox", vim.log.levels.WARN)
        return
    elseif item.state == "done" then
        notify("that box is ticked already", vim.log.levels.WARN)
        return
    end
    local file = vim.api.nvim_buf_get_name(buf)
    local page = M.project_of(file)
    local root = page and page.project or vim.fn.getcwd()
    if page and vim.fn.isdirectory(root) == 0 then
        notify(("%s isn't on this machine (%s)"):format(page.label, root), vim.log.levels.ERROR)
        return
    end
    require("neo.plugins.claude.board").start_task({
        root = root,
        task = item.text,
        prompt = M.prompt(item.text, page and page.label, vim.api.nvim_buf_get_lines(buf, 0, -1, false)),
        wiki = { file = file, text = item.text, row = row },
    }, function(agent, err)
        if not agent then
            notify("can't start that task: " .. tostring(err), vim.log.levels.ERROR)
            return
        end
        notify(("%s is on it, in %s (:Claude board)"):format(agent.name, agent.branch))
        if callback then callback(agent) end
    end)
end

--- lines with the open checkbox for `wiki` ticked and `note` under it,
--- or nil when the item isn't there any more. The item is looked for at
--- its old row first, then anywhere: the page may have been edited.
function M.tick(lines, wiki, note)
    local at
    local function matches(row)
        local item = lines[row] and M.parse(lines[row])
        return item and item.state == "open" and item.text == wiki.text
    end
    if wiki.row and matches(wiki.row) then
        at = wiki.row
    else
        for row = 1, #lines do
            if matches(row) then
                at = row
                break
            end
        end
    end
    if not at then return nil end
    local out = vim.deepcopy(lines)
    local item = M.parse(out[at])
    out[at] = out[at]:gsub("%[ %]", "[x]", 1)
    table.insert(out, at + 1, ("%s%s- %s"):format(item.indent, (" "):rep(#item.marker + 1), note))
    return out, at
end

local function summary(result, session)
    local text = type(result) == "table" and type(result.result) == "string" and vim.trim(result.result) or ""
    if text == "" then
        -- (no closing text on the result: Claude's last prose, then)
        for i = #session.blocks, 1, -1 do
            if session.blocks[i].kind == "text" then
                text = vim.trim(session.blocks[i].text or "")
                break
            end
        end
    end
    -- (the prompt asks for a closing line that says what was done)
    local last = text:match("([^\n]*)$") or ""
    last = vim.trim(last:gsub("%s+", " "))
    if #last > 160 then last = last:sub(1, 157) .. "..." end
    return last ~= "" and last or "done"
end

--- Called when a turn of an agent that came from a checkbox ends: the
--- first one that ends well ticks the box.
function M.turn_ended(agent, result)
    local wiki = agent.wiki
    if not wiki or wiki.noted or type(result) ~= "table" or result.is_error then return end
    wiki.noted = true
    local note = ("%s: %s (branch %s)"):format(os.date("%Y-%m-%d"), summary(result, agent.session), agent.branch or "?")
    local ok, paths = pcall(require, "neo.plugins.wiki.paths")
    local buf = ok and paths.buffer(wiki.file)
    if buf and vim.api.nvim_buf_is_loaded(buf) then
        local lines = M.tick(vim.api.nvim_buf_get_lines(buf, 0, -1, false), wiki, note)
        if not lines then
            notify(("%s is done, but its checkbox isn't on the page any more"):format(agent.name), vim.log.levels.WARN)
            return
        end
        local clean = not vim.bo[buf].modified
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        -- (a page you were in the middle of editing is left for you to write)
        if clean then
            pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent! write") end)
        end
    else
        local read, lines = pcall(vim.fn.readfile, wiki.file)
        lines = read and M.tick(lines, wiki, note)
        if not lines then
            notify(("%s is done, but its checkbox isn't on the page any more"):format(agent.name), vim.log.levels.WARN)
            return
        end
        if not pcall(vim.fn.writefile, lines, wiki.file) then
            notify("couldn't write " .. wiki.file, vim.log.levels.ERROR)
            return
        end
    end
    require("neo.plugins.claude.registry").touch()
    notify(("%s is done: its box is ticked in the wiki"):format(agent.name))
end

return M
