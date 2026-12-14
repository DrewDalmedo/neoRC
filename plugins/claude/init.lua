-- lua/neo/plugins/claude/init.lua
-- An experimental Claude Code client made of ordinary buffers. :Claude or
-- <leader>k opens a transcript with a prompt under it; write a prompt and
-- save it (:w) to send it. g? in either lists the keys.
--
-- Claude Code runs headless (client.lua), one process per working
-- directory, started by the first prompt. session.lua turns what it says
-- into blocks, render.lua turns blocks into lines, and ui.lua shows them
-- in two malleable views. Tool calls that need permission wait in the
-- transcript for a (allow), A (always allow) or d (deny).
--
--   :Claude            open, or close from inside it
--   :Claude new        start a fresh conversation
--   :Claude continue   pick up the directory's most recent conversation
--   :Claude stop       interrupt the turn that's running
--   :Claude mode plan  change the permission mode
--   :[range]Claude add put the file, or the lines, in the prompt
--   :Claude allow | always | deny    answer the waiting tool call
local client = require("neo.plugins.claude.client")
local config = require("neo.plugins.claude.config")
local Session = require("neo.plugins.claude.session")
local ui = require("neo.plugins.claude.ui")

local M = {}

local MODES = { "default", "acceptEdits", "plan", "auto", "dontAsk", "bypassPermissions" }

local sessions = {}

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

local function cwd()
    return vim.fs.normalize(vim.fn.getcwd())
end

--- The session of the working directory, made the first time.
function M.session()
    local dir = cwd()
    local session = sessions[dir]
    if not session then
        session = Session.new({ cwd = dir })
        sessions[dir] = session
    end
    return session
end

-- Picks up files Claude just rewrote, as Keel does after git. Buffers with
-- unsaved edits are left for Neovim's usual warning.
local function reload_buffers()
    vim.schedule(function()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == ""
                and not vim.bo[buf].modified and vim.api.nvim_buf_get_name(buf) ~= "" then
                pcall(vim.cmd, "silent! checktime " .. buf)
            end
        end
    end)
end

local function stop(session)
    local proc = session.proc
    session.proc = nil
    session.out = nil
    if proc then proc.stop() end
end

local function start(session)
    if session.proc and session.proc.running then return true end
    local options = config.get()
    if vim.fn.executable(options.cmd[1]) ~= 1 then
        notify(("%s isn't installed, or isn't on PATH"):format(options.cmd[1]), vim.log.levels.ERROR)
        return false
    end
    local proc, err
    proc, err = client.start({
        argv = client.argv(options, {
            resume = session.id,
            continue = session.continue,
            mode = session.mode,
        }),
        cwd = session.cwd,
        on_message = function(msg)
            -- (a process that :Claude new replaced may still be talking)
            if session.proc ~= proc then return end
            local waiting = #session.pending
            session:handle(msg)
            if msg.type == "user" or msg.type == "result" then reload_buffers() end
            if #session.pending > waiting and not ui.visible(session) then
                local tool = session.pending[#session.pending]
                notify(tool.name .. " needs permission (:Claude to answer)", vim.log.levels.WARN)
            end
            ui.refresh(session)
        end,
        on_exit = function(code, stderr)
            if session.proc ~= proc then return end
            session.proc = nil
            session.out = nil
            session:exited(code, stderr)
            ui.refresh(session)
        end,
    })
    if not proc then
        notify(err, vim.log.levels.ERROR)
        return false
    end
    session.proc = proc
    session.continue = nil
    session.out = proc.send
    return true
end

--- Sends a prompt, starting Claude Code if it isn't running. Returns
--- whether it was sent.
function M.send(text, session)
    session = session or M.session()
    if not start(session) then return false end
    session:prompt(text)
    ui.refresh(session)
    return true
end

--- Interrupts the turn that's running.
function M.interrupt(session)
    session = session or M.session()
    if not session:interrupt() then
        notify("nothing is running")
    end
end

local function ask_questions(session, tool)
    local input = tool.permission.input or {}
    local answers, index = {}, 0
    local function next_question()
        index = index + 1
        local question = input.questions[index]
        if not question then
            session:answer(tool, "allow", vim.tbl_extend("force", input, { answers = answers }))
            ui.refresh(session)
            return
        end
        vim.ui.select(question.options or {}, {
            prompt = question.question,
            format_item = function(option)
                return option.description and (option.label .. ": " .. option.description) or option.label
            end,
        }, function(choice)
            -- (cancelling leaves the question waiting)
            if not choice then return end
            answers[question.question] = choice.label
            next_question()
        end)
    end
    next_question()
end

--- Answers a waiting tool call: how is "allow", "always", or "deny". tool
--- defaults to the first one waiting.
function M.answer(how, tool, session)
    session = session or M.session()
    tool = tool or session.pending[1]
    if not tool then
        notify("nothing is waiting for permission")
        return
    end
    -- Claude asking you something arrives as a tool call too: allowing it
    -- means answering it.
    local input = tool.permission.input
    if how ~= "deny" and type(input) == "table" and type(input.questions) == "table" then
        ask_questions(session, tool)
        return
    end
    session:answer(tool, how)
    ui.refresh(session)
end

--- Starts a fresh conversation. opts.continue: pick up the directory's
--- most recent one instead (its earlier messages aren't shown).
function M.new(opts)
    local session = M.session()
    stop(session)
    session:reset()
    if opts and opts.continue then
        session.continue = true
        session:notice("Continuing this directory's last conversation.")
    end
    ui.show(session)
end

--- Called when the transcript's buffer is wiped.
function M.forget(session)
    stop(session)
    if sessions[session.cwd] == session then sessions[session.cwd] = nil end
end

function M.set_mode(mode)
    local session = M.session()
    if not mode or mode == "" then
        notify("permission mode: " .. (session.mode or "default"))
        return
    end
    if session.proc and session.proc.running then
        session:set_mode(mode)
    else
        session.mode = mode
    end
    ui.refresh(session)
end

--- Puts a reference to the current file in the prompt, with lines
--- first..last and their text when a range is given.
function M.add(first, last)
    local name = vim.api.nvim_buf_get_name(0)
    if name == "" or vim.bo.buftype ~= "" then
        notify("this buffer isn't a file", vim.log.levels.WARN)
        return
    end
    local session = M.session()
    local path = require("neo.plugins.claude.render").relative(session, name)
    local lines
    if first then
        lines = { ("`%s` lines %d-%d:"):format(path, first, last), "", "```" .. vim.bo.filetype }
        vim.list_extend(lines, vim.api.nvim_buf_get_lines(0, first - 1, last, false))
        vim.list_extend(lines, { "```", "" })
    else
        lines = { ("`%s`"):format(path), "" }
    end
    ui.append_prompt(session, lines)
    ui.show(session)
    vim.cmd("stopinsert")
    vim.cmd("normal! G")
end

--- Opens the working directory's session, or closes it from inside it.
function M.toggle()
    local session = M.session()
    if ui.focused(session) then
        ui.close(session)
    else
        ui.show(session)
    end
end

local COMMANDS = {
    open = function() ui.show(M.session()) end,
    toggle = function() M.toggle() end,
    new = function() M.new() end,
    continue = function() M.new({ continue = true }) end,
    stop = function() M.interrupt() end,
    mode = function(args) M.set_mode(args[1]) end,
    add = function(_, cmd)
        if cmd.range > 0 then M.add(cmd.line1, cmd.line2) else M.add() end
    end,
    allow = function() M.answer("allow") end,
    always = function() M.answer("always") end,
    deny = function() M.answer("deny") end,
}

local function complete(lead, line)
    local words = vim.split(line, "%s+")
    local list = {}
    if #words <= 2 then
        list = vim.tbl_keys(COMMANDS)
    elseif words[2] == "mode" and #words == 3 then
        list = MODES
    end
    local out = {}
    for _, item in ipairs(list) do
        if item:sub(1, #lead) == lead then out[#out + 1] = item end
    end
    table.sort(out)
    return out
end

function M.setup(opts)
    local ok, err = pcall(config.setup, opts)
    if not ok then notify(tostring(err):gsub("^claude: ", ""), vim.log.levels.ERROR) end
    ui.setup()
    vim.api.nvim_create_user_command("Claude", function(cmd)
        local name = cmd.fargs[1] or "toggle"
        local run = COMMANDS[name]
        if not run then
            notify("no such command: " .. name, vim.log.levels.ERROR)
            return
        end
        run(vim.list_slice(cmd.fargs, 2), cmd)
    end, {
        nargs = "*",
        range = true,
        complete = complete,
        desc = "Claude Code",
    })
end

return M
