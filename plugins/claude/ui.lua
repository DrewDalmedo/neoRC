-- lua/neo/plugins/claude/ui.lua
-- The two malleable views of a session and their windows:
--
--   claude://<dir>          the transcript: read-only, redrawn from the
--                           session as Claude writes
--   claude-prompt://<dir>   the prompt: editable, and :w sends it
--
-- The transcript follows new text while the cursor is on its last line,
-- as a log does: move up to read and it stays put, G follows again.
local malleable = require("neo.plugins.malleable")
local render = require("neo.plugins.claude.render")

local M = {}

local RENDER_DELAY_MS = 30

local LINKS = {
    ClaudeUser = "Title",
    ClaudeAssistant = "Function",
    ClaudeTool = "Identifier",
    ClaudeAsk = "WarningMsg",
    ClaudeError = "DiagnosticError",
    ClaudeDim = "Comment",
    ClaudeCommand = "String",
    ClaudeAdd = "DiffAdd",
    ClaudeDelete = "DiffDelete",
}

local function define()
    for name, link in pairs(LINKS) do
        vim.api.nvim_set_hl(0, name, { link = link, default = true })
    end
end

function M.setup()
    define()
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("neo.claude.highlight", { clear = true }),
        callback = define,
    })
end

local function claude()
    return require("neo.plugins.claude")
end

local function valid(view)
    return view and vim.api.nvim_buf_is_valid(view.buf)
end

local function tab_win(buf)
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_get_buf(win) == buf then return win end
    end
    return nil
end

-- Drawing -------------------------------------------------------------------

local function winbar(session)
    local parts = { "Claude" }
    if session.model then parts[#parts + 1] = session.model end
    if session.mode and session.mode ~= "default" then parts[#parts + 1] = session.mode end
    parts[#parts + 1] = session:status()
    if session.cost then parts[#parts + 1] = ("$%.2f"):format(session.cost) end
    return " " .. (table.concat(parts, " · "):gsub("%%", "%%%%")) .. " "
end

local function draw(session)
    local view = session.view
    if not valid(view) then return end
    view:when_stable(function()
        local out = render.render(session)
        local old_last = vim.api.nvim_buf_line_count(view.buf)
        view:replace(out.lines, {
            cursor = function(_, old_row)
                if old_row >= old_last then return #out.lines end
            end,
        })
        session.rows, session.heads = out.rows, out.heads
        for _, mark in ipairs(out.marks) do
            pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, mark[1], 0, { line_hl_group = mark[2] })
        end
        local bar = winbar(session)
        for _, win in ipairs(vim.fn.win_findbuf(view.buf)) do
            pcall(vim.api.nvim_set_option_value, "winbar", bar, { scope = "local", win = win })
        end
    end)
end

--- Redraws the transcript soon. Claude streams many small pieces, so they
--- are drawn together.
function M.refresh(session)
    if session.render_queued then return end
    session.render_queued = true
    vim.defer_fn(function()
        session.render_queued = false
        draw(session)
    end, RENDER_DELAY_MS)
end

--- Redraws now.
function M.draw(session)
    draw(session)
end

-- Keys ----------------------------------------------------------------------

local function block_at_cursor(session)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    return session.rows and session.rows[row]
end

local function toggle(session)
    local block = block_at_cursor(session)
    if not block or (block.kind ~= "tool" and block.kind ~= "thinking") then return end
    block.open = not block.open
    draw(session)
end

-- The tool under the cursor when it's waiting, else the first that is.
local function pending_tool(session)
    local block = block_at_cursor(session)
    if block and block.permission and block.permission.state == "pending" then return block end
    return session.pending[1]
end

-- A window for files: not a float, and not one of the plugin's own.
local function edit_win()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.bo[buf].buftype == "" and vim.api.nvim_win_get_config(win).relative == ""
            and not vim.wo[win].winfixbuf then
            return win
        end
    end
    vim.cmd("topleft vnew")
    return vim.api.nvim_get_current_win()
end

local function open_file(session)
    local block = block_at_cursor(session)
    local input = block and block.kind == "tool" and block.input or {}
    local path = input.file_path or input.notebook_path
    if type(path) ~= "string" then
        toggle(session)
        return
    end
    vim.api.nvim_set_current_win(edit_win())
    local ok, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(path))
    if not ok then
        vim.notify("claude: " .. (tostring(err):match("E%d+:.*") or tostring(err)), vim.log.levels.ERROR)
    end
end

local function jump(session, forward)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local target
    for _, head in ipairs(session.heads or {}) do
        if forward and head > row then
            target = head
            break
        elseif not forward and head < row then
            target = head
        end
    end
    if target then vim.api.nvim_win_set_cursor(0, { target, 0 }) end
end

local function transcript_keys(session)
    return {
        { "<Tab>", function() toggle(session) end, desc = "Expand or collapse a tool call or thinking" },
        { "<CR>", function() open_file(session) end, desc = "Open the tool call's file" },
        { "a", function() claude().answer("allow", pending_tool(session)) end, desc = "Allow the tool call" },
        { "A", function() claude().answer("always", pending_tool(session)) end, desc = "Allow, and don't ask again" },
        { "d", function() claude().answer("deny", pending_tool(session)) end, desc = "Deny the tool call" },
        { "i", function() M.show(session) end, desc = "Go to the prompt" },
        { "]]", function() jump(session, true) end, desc = "Next prompt" },
        { "[[", function() jump(session, false) end, desc = "Previous prompt" },
        { "<C-c>", function() claude().interrupt() end, desc = "Interrupt Claude" },
        { "q", function() M.close(session) end, desc = "Close" },
        { "g?", function(view) view:help() end, desc = "Show these keys" },
    }
end

local function prompt_keys(session)
    return {
        { "<CR>", function() vim.cmd("write") end, desc = "Send (as :w does)" },
        { "<C-c>", function() claude().interrupt() end, desc = "Interrupt Claude" },
        { "g?", function(view) view:help() end, desc = "Show these keys" },
    }
    -- (no q: this is a buffer you type in, and q records a macro)
end

-- Views and windows ---------------------------------------------------------

local function markdown(buf)
    -- Markdown's highlighting without its filetype, so nothing meant for
    -- your Markdown files runs here.
    pcall(vim.treesitter.start, buf, "markdown")
end

local function ensure_views(session)
    if not valid(session.view) then
        local view, created = malleable.open({
            name = "claude://" .. session.cwd,
            filetype = "claude",
            keys = transcript_keys(session),
            on_reload = function() draw(session) end,
            on_wipe = function() claude().forget(session) end,
        })
        session.view = view
        if created then markdown(view.buf) end
    end
    if not valid(session.input) then
        local view, created = malleable.open({
            name = "claude-prompt://" .. session.cwd,
            filetype = "claude_prompt",
            editable = true,
            keys = prompt_keys(session),
            on_write = function(v, done)
                local lines = vim.api.nvim_buf_get_lines(v.buf, 0, -1, false)
                local text = vim.trim(table.concat(lines, "\n"))
                if text == "" then
                    vim.notify("claude: write a prompt first", vim.log.levels.WARN)
                    done(false)
                    return
                end
                if not claude().send(text, session) then
                    done(false)
                    return
                end
                done(true)
                v:replace({ "" }, { force = true })
            end,
        })
        session.input = view
        if created then markdown(view.buf) end
    end
end

local function plain(win)
    local wo = vim.wo[win][0]
    wo.number, wo.relativenumber, wo.spell, wo.list = false, false, false, false
    wo.signcolumn, wo.foldcolumn = "no", "0"
    wo.wrap, wo.linebreak = true, true
end

--- Shows the transcript with the prompt under it, and goes to the prompt.
function M.show(session)
    local options = require("neo.plugins.claude.config").get()
    ensure_views(session)

    local win = tab_win(session.view.buf)
    if not win then
        vim.cmd(options.split)
        win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win, session.view.buf)
        plain(win)
        vim.wo[win][0].cursorline = false
    end
    local prompt_win = tab_win(session.input.buf)
    if not prompt_win then
        vim.api.nvim_set_current_win(win)
        vim.cmd(("belowright %dsplit"):format(options.prompt_height))
        prompt_win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(prompt_win, session.input.buf)
        plain(prompt_win)
        vim.wo[prompt_win].winfixheight = true
        pcall(vim.api.nvim_set_option_value, "winbar", " Prompt · :w sends · g? keys ",
            { scope = "local", win = prompt_win })
    end
    draw(session)
    vim.api.nvim_set_current_win(prompt_win)
    local text = table.concat(vim.api.nvim_buf_get_lines(session.input.buf, 0, -1, false), "")
    if vim.trim(text) == "" then vim.cmd("startinsert") end
end

--- Closes the session's windows in this tab page. The buffers stay.
function M.close(session)
    vim.cmd("stopinsert")
    for _, view in ipairs({ session.input, session.view }) do
        local win = valid(view) and tab_win(view.buf)
        while win do
            if not pcall(vim.api.nvim_win_close, win, false) then
                -- (the last window)
                vim.api.nvim_set_current_win(win)
                vim.cmd("enew")
                break
            end
            win = tab_win(view.buf)
        end
    end
end

--- Whether the current window shows one of the session's views.
function M.focused(session)
    local buf = vim.api.nvim_get_current_buf()
    return (valid(session.view) and session.view.buf == buf)
        or (valid(session.input) and session.input.buf == buf)
end

--- Whether this tab page shows the transcript.
function M.visible(session)
    return valid(session.view) and tab_win(session.view.buf) ~= nil
end

--- Adds lines to the end of the prompt, as text still to be sent.
function M.append_prompt(session, lines)
    ensure_views(session)
    local buf = session.input.buf
    local existing = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #existing == 1 and existing[1] == "" then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    else
        vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
    end
end

return M
