-- lua/neo/plugins/claude/ui.lua
-- The two malleable views of a session and their windows:
--
--   claude://<dir>          the transcript: read-only, redrawn from the
--                           session as Claude writes
--   claude-prompt://<dir>   the prompt: editable, and :w sends it
--
-- Each window's statusline is the plugin's own: the session's state under
-- the transcript, and what to do under the prompt.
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

local STATUSLINE = "%{%v:lua.require'neo.plugins.claude.ui'.bar()%}"

-- buffer -> { session, kind }, for the statusline.
local bars = {}

local function blend(fg, bg, amount)
    local function channel(shift)
        local a, b = math.floor(fg / shift) % 256, math.floor(bg / shift) % 256
        return math.floor(a * amount + b * (1 - amount) + 0.5) * shift
    end
    return channel(65536) + channel(256) + channel(1)
end

-- Some colorschemes (Neovim's own) give DiffAdd a background and DiffDelete
-- only a colour, so a diff's two halves don't match. A side without a
-- background gets one, tinted with its own colour.
local function diff_group(name, link)
    local hl = vim.api.nvim_get_hl(0, { name = link, link = false })
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    if hl.bg or not hl.fg or not normal.bg then
        vim.api.nvim_set_hl(0, name, { link = link, default = true })
    else
        vim.api.nvim_set_hl(0, name, { fg = normal.fg, bg = blend(hl.fg, normal.bg, 0.3), default = true })
    end
end

local function define()
    for name, link in pairs(LINKS) do
        if name == "ClaudeAdd" or name == "ClaudeDelete" then
            diff_group(name, link)
        else
            vim.api.nvim_set_hl(0, name, { link = link, default = true })
        end
    end
end

function M.setup()
    define()
    local group = vim.api.nvim_create_augroup("neo.claude.ui", { clear = true })
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = define,
    })
    -- A window that goes on to show another buffer gets your statusline
    -- and filler characters back.
    vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        callback = function(ev)
            local win = vim.api.nvim_get_current_win()
            if vim.w[win].claude_window and not bars[ev.buf] then
                vim.w[win].claude_window = nil
                vim.wo[win].statusline = ""
                vim.wo[win].fillchars = ""
                vim.wo[win].winfixheight = false
            end
        end,
    })
end

--- The statusline of a window showing one of the views: the session's
--- state under the transcript, and what to do under the prompt.
function M.bar()
    local win = vim.g.statusline_winid or vim.api.nvim_get_current_win()
    local bar = bars[vim.api.nvim_win_get_buf(win)]
    if not bar then return "%f" end
    if bar.kind == "prompt" then
        if bar.session.fork then
            return " From an earlier prompt%< · <C-c> cancels%=%l,%c "
        end
        return " Prompt · :w sends · g? keys%=%l,%c "
    end
    local session = bar.session
    local parts = { "Claude" }
    if session.model then parts[#parts + 1] = session.model end
    if session.mode and session.mode ~= "default" then parts[#parts + 1] = session.mode end
    parts[#parts + 1] = session:status()
    if session.cost then parts[#parts + 1] = ("$%.2f"):format(session.cost) end
    return " " .. (table.concat(parts, " · "):gsub("%%", "%%%%")) .. "%=%P "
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
            if mark[3] then
                pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, mark[1], mark[3],
                    { end_col = mark[4], hl_group = mark[2] })
            else
                -- Both, so the colour fills the row and wins over the
                -- syntax's on the text.
                local length = #out.lines[mark[1] + 1]
                pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, mark[1], 0,
                    { end_col = length, hl_group = mark[2], line_hl_group = mark[2] })
            end
        end
        vim.cmd("redrawstatus!")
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
    -- A waiting edit or plan opens to be changed first.
    if block and require("neo.plugins.claude.review").open(session, block) then return end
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

-- The prompt under the cursor: on its heading or anywhere in its text.
local function prompt_at_cursor(session)
    local block = block_at_cursor(session)
    return block and block.kind == "user" and block or nil
end

local function later_blocks(session, block)
    for i, other in ipairs(session.blocks) do
        if other == block then return #session.blocks - i end
    end
    return 0
end

-- Sends an earlier prompt again, from where it was first sent.
local function resend(session)
    local block = prompt_at_cursor(session)
    if not block then
        vim.notify("claude: put the cursor on one of your prompts", vim.log.levels.WARN)
        return
    end
    if later_blocks(session, block) == 0 then
        claude().fork(block, nil, session)
        return
    end
    malleable.confirm({
        title = " Send again ",
        lines = {
            "Send this prompt again from where it was?",
            "What came after it leaves this transcript.",
        },
        on_yes = function() claude().fork(block, nil, session) end,
    })
end

-- Puts an earlier prompt in the prompt buffer to change: sending it goes
-- on from where that prompt was first sent.
local function edit_again(session)
    local block = prompt_at_cursor(session)
    if not block then
        vim.notify("claude: put the cursor on one of your prompts", vim.log.levels.WARN)
        return
    end
    session.fork = block
    M.show(session)
    session.input:replace(vim.split(block.text, "\n"), { force = true })
    vim.bo[session.input.buf].modified = true
    vim.cmd("stopinsert")
    vim.cmd("redrawstatus!")
end

local function cancel_or_interrupt(session)
    if session.fork then
        session.fork = nil
        vim.notify("claude: the prompt will be sent as a new one")
        vim.cmd("redrawstatus!")
    else
        claude().interrupt(session)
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
        { "<CR>", function() open_file(session) end, desc = "Open the tool call's file, or a waiting edit or plan to change it first" },
        { "a", function() claude().answer("allow", pending_tool(session), session) end, desc = "Allow the tool call" },
        { "A", function() claude().answer("always", pending_tool(session), session) end, desc = "Allow, and don't ask again" },
        { "d", function() claude().answer("deny", pending_tool(session), session) end, desc = "Deny the tool call" },
        { "D", function() claude().answer("reason", pending_tool(session), session) end, desc = "Deny, and say why" },
        { "i", function() M.show(session) end, desc = "Go to the prompt" },
        { "r", function() resend(session) end, desc = "Send the prompt under the cursor again, from where it was" },
        { "e", function() edit_again(session) end, desc = "Edit the prompt under the cursor and send it from where it was" },
        { "<C-a>", function() claude().pick_context() end, desc = "Add context or a prompt file" },
        { "]]", function() jump(session, true) end, desc = "Next prompt" },
        { "[[", function() jump(session, false) end, desc = "Previous prompt" },
        { "<C-c>", function() claude().interrupt(session) end, desc = "Interrupt Claude" },
        { "q", function() M.close(session) end, desc = "Close" },
        { "g?", function(view) view:help() end, desc = "Show these keys" },
    }
end

local function prompt_keys(session)
    return {
        { "<CR>", function() vim.cmd("write") end, desc = "Send (as :w does)" },
        { "<C-a>", function() claude().pick_context() end, mode = { "n", "i" }, desc = "Add context or a prompt file" },
        { "<C-c>", function() cancel_or_interrupt(session) end, desc = "Interrupt Claude, or cancel sending from an earlier prompt" },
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
            on_wipe = function(v)
                bars[v.buf] = nil
                claude().forget(session)
            end,
        })
        session.view = view
        bars[view.buf] = { session = session, kind = "transcript" }
        if created then markdown(view.buf) end
    end
    if not valid(session.input) then
        local view, created = malleable.open({
            name = "claude-prompt://" .. session.cwd,
            filetype = "claude_prompt",
            editable = true,
            keys = prompt_keys(session),
            on_wipe = function(v) bars[v.buf] = nil end,
            on_write = function(v, done)
                local lines = vim.api.nvim_buf_get_lines(v.buf, 0, -1, false)
                local text = vim.trim(table.concat(lines, "\n"))
                if text == "" then
                    vim.notify("claude: write a prompt first", vim.log.levels.WARN)
                    done(false)
                    return
                end
                local sent
                if session.fork then
                    sent = claude().fork(session.fork, text, session)
                else
                    sent = claude().send(text, session)
                end
                if not sent then
                    done(false)
                    return
                end
                done(true)
                v:replace({ "" }, { force = true })
            end,
        })
        session.input = view
        bars[view.buf] = { session = session, kind = "prompt" }
        if created then markdown(view.buf) end
    end
end

local function plain(win)
    local wo = vim.wo[win][0]
    wo.number, wo.relativenumber, wo.spell, wo.list = false, false, false, false
    wo.signcolumn, wo.foldcolumn = "no", "0"
    -- (on the prompt's empty line it would read as one more bar)
    wo.cursorline = false
    -- (wrapped lines keep their indent, so a tool call's output stays
    -- under it)
    wo.wrap, wo.linebreak, wo.breakindent = true, true, true
    -- No ~ under the text, and the plugin's own line in place of the
    -- buffer's name. Both are undone when the window shows something else.
    vim.w[win].claude_window = true
    vim.wo[win].fillchars = (vim.o.fillchars ~= "" and (vim.o.fillchars .. ",") or "") .. "eob: "
    vim.wo[win].statusline = STATUSLINE
end

--- Shows the transcript with the prompt under it, and goes to the prompt.
function M.show(session)
    local options = require("neo.plugins.claude.config").get()
    ensure_views(session)

    -- Another agent's windows in this tab page are taken over, so there
    -- is one transcript and one prompt on screen, not a pair per agent.
    for _, other in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local bar = bars[vim.api.nvim_win_get_buf(other)]
        if bar and bar.session ~= session then
            vim.api.nvim_win_set_buf(other, bar.kind == "prompt" and session.input.buf or session.view.buf)
        end
    end
    if session.unread then
        session.unread = nil
        require("neo.plugins.claude.registry").touch()
    end

    local win = tab_win(session.view.buf)
    if not win then
        vim.cmd(options.split)
        win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win, session.view.buf)
        plain(win)
    end
    local prompt_win = tab_win(session.input.buf)
    if not prompt_win then
        vim.api.nvim_set_current_win(win)
        vim.cmd(("belowright %dsplit"):format(options.prompt_height))
        prompt_win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(prompt_win, session.input.buf)
        plain(prompt_win)
        vim.wo[prompt_win].winfixheight = true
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
