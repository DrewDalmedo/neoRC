-- lua/neo/plugins/claude/review.lua
-- Changing what Claude is about to do before it does it.
--
--   a waiting Edit or Write   opens as a diff pair in a tab page of its
--                             own: the file as it is on the left, and on
--                             the right what it would become, which you
--                             can edit. :w allows the call with your
--                             version of the text.
--   a waiting plan            opens as a buffer holding the plan. :w
--                             approves the plan as you left it.
--   M.editor                  the same kind of buffer for anything else
--                             that wants text back (the `ask` tool).
--
-- Closing without :w leaves the call waiting, to allow or deny as usual.
local malleable = require("neo.plugins.malleable")

local M = {}

local function claude()
    return require("neo.plugins.claude")
end

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

local function is_pending(tool)
    return tool and tool.permission and tool.permission.state == "pending"
end

--- Whether a tool call can be opened to change: a waiting Edit, Write, or
--- plan.
function M.can(tool)
    if not is_pending(tool) then return false end
    local input = tool.permission.input or {}
    if tool.name == "Edit" then
        return type(input.file_path) == "string" and type(input.old_string) == "string"
            and type(input.new_string) == "string"
    elseif tool.name == "Write" then
        return type(input.file_path) == "string" and type(input.content) == "string"
    elseif tool.name == "ExitPlanMode" then
        return type(input.plan) == "string"
    end
    return false
end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- Text as lines, and whether it ended in a newline.
local function split(text)
    local eol = text:sub(-1) == "\n"
    if eol then text = text:sub(1, -2) end
    return vim.split(text, "\n", { plain = true }), eol
end

local function join(lines, eol)
    return table.concat(lines, "\n") .. (eol and "\n" or "")
end

-- Where needle is in text, when it's there exactly once.
local function find_once(text, needle)
    if needle == "" then return nil end
    local first, last = text:find(needle, 1, true)
    if not first or text:find(needle, first + 1, true) then return nil end
    return first, last
end

--- What a waiting Edit or Write proposes: { path, old, new, whole,
--- build(lines) }, with old and new as lines and build giving the input
--- to allow it with for your version of new.
---
--- An Edit is shown as the whole file when its text is found there
--- exactly once, and sent back as one replacement of the whole file, so
--- you can change any line. Otherwise only the two strings are shown.
function M.proposal(tool)
    local input = tool.permission.input
    local path = input.file_path
    local text = read(path)
    if tool.name == "Write" then
        local new, eol = split(input.content)
        return {
            path = path,
            old = text and split(text) or {},
            new = new,
            whole = true,
            build = function(lines)
                return vim.tbl_extend("force", input, { content = join(lines, eol) })
            end,
        }
    end
    local first, last = nil, nil
    if text and not input.replace_all then first, last = find_once(text, input.old_string) end
    if first then
        local after = text:sub(1, first - 1) .. input.new_string .. text:sub(last + 1)
        local new, eol = split(after)
        return {
            path = path,
            old = split(text),
            new = new,
            whole = true,
            build = function(lines)
                local edited = join(lines, eol)
                if edited == after then return input end
                if edited == text then return nil, "that's the file as it is now: deny the edit instead" end
                return vim.tbl_extend("force", input, { old_string = text, new_string = edited, replace_all = false })
            end,
        }
    end
    local new, eol = split(input.new_string)
    return {
        path = path,
        old = split(input.old_string),
        new = new,
        whole = false,
        build = function(lines)
            local edited = join(lines, eol)
            if edited == input.old_string then return nil, "that's the text as it is now: deny the edit instead" end
            return vim.tbl_extend("force", input, { new_string = edited })
        end,
    }
end

local function set_lines(view, lines)
    view:replace(lines, { force = true })
    vim.bo[view.buf].modified = false
    -- (so the first u doesn't empty the buffer)
    local levels = vim.bo[view.buf].undolevels
    vim.bo[view.buf].undolevels = -1
    vim.api.nvim_buf_set_lines(view.buf, 0, 0, false, {})
    vim.bo[view.buf].undolevels = levels
    vim.bo[view.buf].modified = false
end

local function filetype_of(path, buf)
    local ok, ft = pcall(vim.filetype.match, { filename = path, buf = buf })
    return ok and ft or nil
end

local function close_tab(tab)
    if tab and vim.api.nvim_tabpage_is_valid(tab) and #vim.api.nvim_list_tabpages() > 1 then
        pcall(vim.cmd, "tabclose " .. vim.api.nvim_tabpage_get_number(tab))
    end
end

local function wipe(buf)
    vim.schedule(function()
        if buf and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end)
end

local function bar(win, text)
    vim.wo[win][0].winbar = " " .. text:gsub("%%", "%%%%") .. " "
end

--- Opens a waiting Edit or Write as a diff pair you can change.
function M.open_edit(session, tool)
    local proposal = M.proposal(tool)
    local short = require("neo.plugins.claude.render").relative(session, proposal.path)
    local name = "claude-edit://" .. tostring(tool.id)

    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    local old_win = vim.api.nvim_get_current_win()
    local old_buf = vim.api.nvim_get_current_buf()
    vim.bo[old_buf].buftype, vim.bo[old_buf].bufhidden, vim.bo[old_buf].swapfile = "nofile", "wipe", false
    vim.api.nvim_buf_set_lines(old_buf, 0, -1, false, proposal.old)
    vim.bo[old_buf].modifiable = false
    pcall(vim.api.nvim_buf_set_name, old_buf, "claude-old://" .. tostring(tool.id))
    bar(old_win, proposal.whole and (short .. " as it is") or ("the text in " .. short .. " to replace"))

    local view
    view = malleable.open({
        name = name,
        editable = true,
        keys = { { "g?", function(v) v:help() end, desc = "Show these keys" } },
        on_write = function(v, done)
            if not is_pending(tool) then
                notify("that tool call isn't waiting any more", vim.log.levels.WARN)
                done(false)
                return
            end
            local input, why = proposal.build(vim.api.nvim_buf_get_lines(v.buf, 0, -1, false))
            if not input then
                notify(why, vim.log.levels.WARN)
                done(false)
                return
            end
            claude().answer_with(tool, input, session)
            done(true)
            close_tab(tab)
            wipe(v.buf)
        end,
    })
    vim.cmd("rightbelow vsplit")
    local new_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(new_win, view.buf)
    set_lines(view, proposal.new)
    bar(new_win, ("Claude's %s · edit it · :w allows your version · :q leaves it waiting"):format(
        tool.name == "Write" and "new text" or "edit"))
    local ft = filetype_of(proposal.path, view.buf)
    if ft then
        vim.bo[old_buf].filetype, vim.bo[view.buf].filetype = ft, ft
    end
    for _, win in ipairs({ old_win, new_win }) do
        vim.api.nvim_win_call(win, function() vim.cmd("diffthis") end)
    end
    -- (start on the first change)
    pcall(vim.cmd, "normal! gg]c")
    return view
end

--- Opens text to change and send back. opts: name (the buffer's), lines,
--- title (shown above it), filetype, where ("tab", or "split" for a
--- window along the bottom that doesn't take the focus), on_submit(text),
--- on_cancel() for when it's closed unsent.
function M.editor(opts)
    local sent = false
    local tab
    local view
    view = malleable.open({
        name = opts.name,
        editable = true,
        keys = { { "g?", function(v) v:help() end, desc = "Show these keys" } },
        on_wipe = function()
            if not sent and opts.on_cancel then opts.on_cancel() end
        end,
        on_write = function(v, done)
            local text = table.concat(vim.api.nvim_buf_get_lines(v.buf, 0, -1, false), "\n")
            local ok, why = opts.on_submit(text)
            if ok == false then
                if why then notify(why, vim.log.levels.WARN) end
                done(false)
                return
            end
            sent = true
            done(true)
            if tab then
                close_tab(tab)
            else
                for _, win in ipairs(vim.fn.win_findbuf(v.buf)) do pcall(vim.api.nvim_win_close, win, true) end
            end
            wipe(v.buf)
        end,
    })
    local win
    if opts.where == "split" then
        local back = vim.api.nvim_get_current_win()
        vim.cmd(("botright %dsplit"):format(math.max(4, math.min(#opts.lines + 2, 14))))
        win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win, view.buf)
        vim.wo[win].winfixheight = true
        if vim.api.nvim_win_is_valid(back) then vim.api.nvim_set_current_win(back) end
    else
        vim.cmd("tabnew")
        tab = vim.api.nvim_get_current_tabpage()
        win = vim.api.nvim_get_current_win()
        local scratch = vim.api.nvim_get_current_buf()
        vim.api.nvim_win_set_buf(win, view.buf)
        pcall(vim.api.nvim_buf_delete, scratch, { force = true })
    end
    set_lines(view, opts.lines)
    vim.wo[win][0].wrap, vim.wo[win][0].linebreak = true, true
    bar(win, opts.title)
    if opts.filetype == "markdown" then
        pcall(vim.treesitter.start, view.buf, "markdown")
    elseif opts.filetype then
        vim.bo[view.buf].filetype = opts.filetype
    end
    return view, win
end

--- Opens a waiting plan to rewrite. :w approves it as it then reads.
function M.open_plan(session, tool)
    local input = tool.permission.input
    return M.editor({
        name = "claude-plan://" .. tostring(tool.id),
        lines = vim.split(input.plan, "\n", { plain = true }),
        title = "Claude's plan · edit it · :w approves your version · :q leaves it waiting",
        filetype = "markdown",
        on_submit = function(text)
            if not is_pending(tool) then return false, "that plan isn't waiting any more" end
            if vim.trim(text) == "" then return false, "an empty plan can't be approved: deny it instead" end
            claude().answer_with(tool, vim.tbl_extend("force", input, { plan = text }), session)
        end,
    })
end

--- Opens a waiting tool call to change, whichever kind it is.
function M.open(session, tool)
    if not M.can(tool) then return false end
    if tool.name == "ExitPlanMode" then
        M.open_plan(session, tool)
    else
        M.open_edit(session, tool)
    end
    return true
end

return M
