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
--   :[range]Claude add [source]   put context in the prompt: the file
--                      or the lines, or a named source (see context.lua)
--   :Claude context    pick a source, or a prompt file, from a list
--   :Claude prompt [name]   put a prompt file in the prompt
--   :Claude allow | always | deny    answer the waiting tool call
--   :Claude agents     every agent, with its state; pick one to open it
--   :Claude board      the dispatch board: a line per agent, edited to
--                      start, steer and stop them
--   :Claude fix        build, send the errors, build again, until it's clean
--   :Claude anchor     offer the files this conversation edited as anchors
--   :Claude task       send the wiki checkbox under the cursor to a new agent
--   :Claude sessions   pick up an earlier conversation of this directory
--   :Claude take       an agent's work against your branch, hunk by hunk
--   :Claude finish     merge, cherry-pick, keep or discard an agent's work
--   :Claude rewind     put an agent's files back to an earlier turn
--   :Claude queue      every waiting tool call, across agents
--   :Claude changes    the last turn's changed hunks, in quickfix
--   :[range]Claude review [ref|file]   ask for findings as diagnostics
--   :Claude findings [clear]   reopen the findings, or remove them
local client = require("neo.plugins.claude.client")
local config = require("neo.plugins.claude.config")
local context = require("neo.plugins.claude.context")
local prompts = require("neo.plugins.claude.prompts")
local results = require("neo.plugins.claude.results")
local registry = require("neo.plugins.claude.registry")
local ui = require("neo.plugins.claude.ui")

local M = {}

local MODES = { "default", "acceptEdits", "plan", "auto", "dontAsk", "bypassPermissions" }

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

local function cwd()
    return vim.fs.normalize(vim.fn.getcwd())
end

--- The session of the working directory, made the first time.
function M.session()
    return registry.main(cwd()).session
end

--- The session the current buffer belongs to, when it is an agent's
--- transcript or prompt; else the working directory's.
function M.current_session()
    local buf = vim.api.nvim_get_current_buf()
    for _, agent in ipairs(registry.list()) do
        local session = agent.session
        if session and ((session.view and session.view.buf == buf) or (session.input and session.input.buf == buf)) then
            return session
        end
    end
    return M.session()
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

-- callback, when given, is called once the process has gone.
local function stop(session, callback)
    local proc = session.proc
    session.proc = nil
    session.out = nil
    if proc then
        proc.stop(callback)
    elseif callback then
        vim.schedule(callback)
    end
end

--- Stops an agent's Claude Code and calls back once it has exited. The
--- agent stays listed: its next prompt starts it again.
function M.stop_agent(agent, callback)
    local was_busy = agent.session.busy
    stop(agent.session, function()
        if was_busy then
            agent.session:exited(0, {})
            ui.refresh(agent.session)
        end
        registry.touch()
        callback()
    end)
end

local function start(session)
    if session.proc and session.proc.running then return true end
    local options = config.get()
    if vim.fn.executable(options.cmd[1]) ~= 1 then
        notify(("%s isn't installed, or isn't on PATH"):format(options.cmd[1]), vim.log.levels.ERROR)
        return false
    end
    local mcp_file, allowed
    if options.tools then
        local mcp = require("neo.plugins.claude.mcp")
        mcp_file = mcp.config_file(session.agent.id, { root = session.cwd, main = session.agent.repo })
        allowed = mcp_file and mcp.allowed() or nil
    end
    local proc, err
    proc, err = client.start({
        argv = client.argv(options, {
            mcp = mcp_file,
            allowed = allowed,
            resume = session.id,
            at = session.id and session.resume_at or nil,
            continue = session.continue,
            mode = session.mode,
            budget = session.agent.worktree and options.budget or nil,
        }),
        cwd = session.cwd,
        env = session.agent.worktree and vim.fn.has("win32") == 1 and client.long_path_env() or nil,
        on_message = function(msg)
            -- (a process that :Claude new replaced may still be talking)
            if session.proc ~= proc then return end
            local waiting = #session.pending
            session:handle(msg)
            if msg.type == "user" or msg.type == "result" then reload_buffers() end
            if msg.type == "result" then
                if not ui.visible(session) then session.unread = true end
                -- A board agent's changes wait until asked for: several
                -- agents finishing would each take over the quickfix list.
                if session.agent.main then
                    local count = results.set_changes(session)
                    if count > 0 then
                        session:notice(("%d change%s in quickfix (:Claude changes)"):format(count, count == 1 and "" or "s"))
                    end
                else
                    -- An agent in a worktree commits its turn there.
                    if session.agent.worktree then require("neo.plugins.claude.take").turn_ended(session.agent) end
                    -- One that came from a wiki checkbox ticks it.
                    if session.agent.wiki then require("neo.plugins.claude.tasks").turn_ended(session.agent, msg) end
                end
                if not session.agent.main and #session.changes > 0 then
                    local count = #results.change_items(session.changes)
                    session:notice(("%d change%s (:Claude changes from here lists them)"):format(count, count == 1 and "" or "s"))
                end
            end
            if #session.pending > waiting and not ui.visible(session) then
                local tool = session.pending[#session.pending]
                notify(tool.name .. " needs permission (:Claude to answer)", vim.log.levels.WARN)
            end
            ui.refresh(session)
            registry.touch()
            if msg.type == "result" and session.after_turn then
                local after = session.after_turn
                session.after_turn = nil
                after(msg)
            end
        end,
        on_exit = function(code, stderr)
            if session.proc ~= proc then return end
            session.proc = nil
            session.out = nil
            session:exited(code, stderr)
            session.failed = code ~= 0 or nil
            if session.after_turn then
                local after = session.after_turn
                session.after_turn = nil
                after(nil)
            end
            ui.refresh(session)
            registry.touch()
        end,
    })
    if not proc then
        notify(err, vim.log.levels.ERROR)
        return false
    end
    session.proc = proc
    session.failed = nil
    session.continue = nil
    session.resume_at = nil
    session.out = proc.send
    return true
end

--- Sends a prompt, starting Claude Code if it isn't running. Returns
--- whether it was sent.
function M.send(text, session)
    session = session or M.session()
    if not start(session) then return false end
    if config.get().anchors and #session.blocks == 0 then
        local lines = context.get("anchors", context.capture({ root = session.cwd }))
        if lines then text = "The project's anchored files:\n" .. table.concat(lines, "\n") .. "\n" .. text end
    end
    session:prompt(text)
    ui.refresh(session)
    registry.touch()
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
    if how == "reason" then
        vim.ui.input({ prompt = "Deny " .. tool.name .. " because: " }, function(reason)
            -- (cancelling leaves it waiting)
            if reason == nil then return end
            session:answer(tool, "deny", vim.trim(reason) ~= "" and reason or nil)
            ui.refresh(session)
            registry.touch()
        end)
        return
    end
    session:answer(tool, how)
    ui.refresh(session)
    registry.touch()
end

--- Sends text (default: the prompt's own) from where the earlier prompt
--- `block` was sent, as a new conversation that has everything before it
--- and nothing after. The original stays on disk under its own id.
function M.fork(block, text, session)
    session = session or M.session()
    if not block or block.kind ~= "user" then return false end
    if session:status() ~= "idle" then
        notify("Claude is working: interrupt it first (<C-c>)", vim.log.levels.WARN)
        return false
    end
    text = text or block.text
    stop(session)
    if block.first or not session.id then
        -- (nothing came before it)
        session:reset()
    else
        session:truncate(block)
        session.resume_at = block.at
    end
    session.fork = nil
    return M.send(text, session)
end

--- Asks for a review as findings. opts: see results.target.
function M.review(opts)
    local session = M.session()
    if session.reviewing then
        notify("a review is already running")
        return
    end
    session.reviewing = true
    session:notice("Reviewing " .. results.target(opts):gsub(" %(run .*$", "") .. " ...")
    ui.refresh(session)
    results.review(session.cwd, opts, function(findings, result)
        session.reviewing = nil
        if not findings then
            session:notice(result, true)
            notify(result, vim.log.levels.ERROR)
        else
            local count = results.set_findings(session.cwd, findings)
            local cost = type(result.total_cost_usd) == "number" and ("  $%.2f"):format(result.total_cost_usd) or ""
            local summary = ("Review: %d finding%s%s"):format(count, count == 1 and "" or "s", cost)
            session:notice(summary)
            notify(summary)
            if count > 0 then results.show_findings() end
        end
        ui.refresh(session)
    end)
end

--- Allows a waiting tool call with `input` in place of what Claude asked
--- to run it with.
function M.answer_with(tool, input, session)
    session = session or M.session()
    local done = session:answer(tool, "allow", input)
    if done then tool.changed = true end
    ui.refresh(session)
    registry.touch()
    return done
end

--- Starts a fresh conversation. opts.continue: pick up the directory's
--- most recent one instead (its earlier messages aren't shown).
function M.new(opts)
    local session = M.session()
    stop(session)
    session:reset()
    registry.touch()
    if opts and opts.continue then
        session.continue = true
        session:notice("Continuing this directory's last conversation.")
    end
    ui.show(session)
end

--- The files `session`'s conversation edited that aren't anchored yet,
--- most-edited first: { path (absolute), stored, count }. A worktree
--- agent's files are your own copies of them.
function M.anchor_items(session)
    local ok, store = pcall(require, "neo.plugins.anchor.store")
    if not ok then return {} end
    local root = store.root()
    local slots = store.get(root)
    local taken = {}
    for _, slot in ipairs(slots) do taken[slot] = true end
    local agent, items = session.agent, {}
    for path, count in pairs(session.edited or {}) do
        path = vim.fs.normalize(path)
        if agent.worktree and agent.repo then
            local prefix = vim.fs.normalize(agent.worktree) .. "/"
            if path:sub(1, #prefix) == prefix then path = vim.fs.joinpath(agent.repo, path:sub(#prefix + 1)) end
        end
        if vim.fn.filereadable(path) == 1 then
            local stored = store.to_stored(store.real(path), root)
            if not taken[stored] then items[#items + 1] = { path = path, stored = stored, count = count } end
        end
    end
    table.sort(items, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.stored < b.stored
    end)
    return items
end

--- Offers the files this conversation edited most as Anchor slots.
function M.offer_anchors(session)
    session = session or M.current_session()
    local ok, store = pcall(require, "neo.plugins.anchor.store")
    if not ok then
        notify("the Anchor plugin isn't there", vim.log.levels.ERROR)
        return
    end
    local items = M.anchor_items(session)
    if #items == 0 then
        notify("this conversation has edited no files that aren't anchored already")
        return
    end
    for _, item in ipairs(items) do
        item.display = ("%2d edit%s  %s"):format(item.count, item.count == 1 and " " or "s", item.stored)
    end
    require("neo.plugins.picker").open({
        title = " Anchor a file Claude edited ",
        items = items,
        on_select = function(item)
            local root = store.root()
            local slots = store.get(root)
            local at = #slots + 1
            for i, slot in ipairs(slots) do
                if slot == "" then
                    at = i
                    break
                end
            end
            slots[at] = item.stored
            local saved, err = store.set(root, slots)
            if not saved then
                notify("couldn't save the list: " .. tostring(err), vim.log.levels.ERROR)
                return
            end
            pcall(vim.cmd, "redrawstatus!")
            notify(("%s is in slot %d"):format(item.stored, at))
        end,
    })
end

--- Picks up the conversation `id` in the working directory's session.
function M.resume(id)
    local session = M.session()
    stop(session)
    session:reset()
    session.id = id
    registry.touch()
    session:notice("Your next prompt picks up the conversation " .. id:sub(1, 8) .. ". Its earlier messages aren't shown.")
    ui.show(session)
end

--- Lists the working directory's earlier conversations to pick one up.
function M.sessions()
    local sessions = require("neo.plugins.claude.sessions")
    local root = M.session().cwd
    local list = sessions.list(root)
    if #list == 0 then
        notify("no earlier conversations found for " .. vim.fn.fnamemodify(root, ":~"))
        return
    end
    local items = {}
    for _, entry in ipairs(list) do
        items[#items + 1] = { display = ("%4s  %s"):format(sessions.ago(entry.time), entry.prompt:sub(1, 120)), id = entry.id }
    end
    require("neo.plugins.picker").open({
        title = " Earlier conversations ",
        items = items,
        on_select = function(item) M.resume(item.id) end,
    })
end

--- Called when the transcript's buffer is wiped.
function M.forget(session)
    stop(session)
    local agent = session.agent
    if agent and registry.get(agent.id) == agent then
        -- (it stays in the saved list, to pick up later)
        registry.remove(agent.id, true)
    end
end

--- Makes an agent of an earlier Neovim one of this one's, to pick up
--- where it left off. entry: as registry.list() gives it.
function M.adopt(entry)
    if not entry.saved then return entry end
    local agent = registry.get(entry.id) or registry.add({
        id = entry.id, dir = entry.dir, name = entry.name, task = entry.task,
        worktree = entry.worktree, branch = entry.branch, repo = entry.repo, wiki = entry.wiki,
        mode = entry.worktree and config.get().board_mode or nil,
        session_id = entry.session_id, main = entry.id == entry.dir,
    })
    if entry.session_id and #agent.session.blocks == 0 then
        agent.session:notice("Your next prompt picks up where this agent left off. Its earlier messages aren't shown.")
    end
    return agent
end

--- Shows an agent's transcript and prompt. entry: an agent, or one from
--- an earlier Neovim, which is picked up where it left off.
function M.open_agent(entry)
    local agent = M.adopt(entry)
    ui.show(agent.session)
    return agent
end

--- Stops an agent and takes it off the list. Its files stay.
function M.drop_agent(entry)
    local agent = not entry.saved and entry or nil
    if agent then
        stop(agent.session)
        for _, view in ipairs({ agent.session.view, agent.session.input }) do
            if view and vim.api.nvim_buf_is_valid(view.buf) then
                pcall(vim.api.nvim_buf_delete, view.buf, { force = true })
            end
        end
    end
    registry.remove(entry.id)
end

local function short(path)
    return vim.fn.fnamemodify(path, ":~")
end

--- The agents picker's items.
function M.agent_items()
    local list = registry.list()
    local width = 0
    for _, agent in ipairs(list) do
        width = math.max(width, vim.fn.strdisplaywidth(agent.name or ""))
    end
    local items = {}
    for _, agent in ipairs(list) do
        local state = agent.saved and "stopped" or registry.state(agent)
        local name = agent.name or vim.fs.basename(agent.dir)
        items[#items + 1] = {
            display = ("%-9s  %s%s  %s%s"):format(state, name, (" "):rep(width - vim.fn.strdisplaywidth(name)),
                short(agent.worktree or agent.dir), agent.task and ("  " .. agent.task) or ""),
            agent = agent,
        }
    end
    return items
end

--- Lists every agent with its state. <CR> opens one; <C-x> forgets one
--- that isn't running.
function M.agents()
    local items = M.agent_items()
    if #items == 0 then
        notify("there are no agents yet: send a prompt to start one")
        return
    end
    require("neo.plugins.picker").open({
        title = " Claude agents ",
        items = items,
        footer = " <CR> open · <C-x> forget ",
        on_select = function(item) M.open_agent(item.agent) end,
        keys = {
            ["<C-x>"] = function(p)
                local item = p:selection()
                if not item then return end
                local agent = item.agent
                if not agent.saved and agent.session.proc then
                    notify("that agent is running: stop it first", vim.log.levels.WARN)
                    return
                end
                p:close()
                registry.remove(agent.id)
                vim.schedule(M.agents)
            end,
        },
    })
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

local function into_prompt(session, lines)
    ui.append_prompt(session, lines)
    ui.show(session)
    vim.cmd("stopinsert")
    vim.cmd("normal! G")
end

--- Puts context in the prompt. opts.source names one of context.lua's;
--- without it, it is the file, or the lines first..last, or in a Harbor
--- listing the files there. opts.ctx: where to read from, when that
--- isn't the current buffer.
function M.add(opts)
    opts = opts or {}
    local session = M.session()
    local ctx = opts.ctx or context.capture({ root = session.cwd, first = opts.first, last = opts.last })
    local lines, why = context.get(opts.source or context.default(ctx), ctx)
    if not lines then
        notify(why or "nothing to add", vim.log.levels.WARN)
        return false
    end
    into_prompt(session, lines)
    return true
end

--- Puts a prompt file in the prompt.
function M.prompt(name)
    local session = M.session()
    local lines, why = prompts.get(session.cwd, name)
    if not lines then
        notify(why, vim.log.levels.WARN)
        return false
    end
    into_prompt(session, lines)
    return true
end

-- The buffer context is about when the prompt has the focus: the window
-- you came from, else the first that isn't the plugin's own.
local function context_buf(session)
    local function other(win)
        if not win or win == 0 or not vim.api.nvim_win_is_valid(win) then return nil end
        if vim.api.nvim_win_get_config(win).relative ~= "" then return nil end
        local buf = vim.api.nvim_win_get_buf(win)
        if (session.view and buf == session.view.buf) or (session.input and buf == session.input.buf) then
            return nil
        end
        return buf
    end
    local buf = other(vim.api.nvim_get_current_win()) or other(vim.fn.win_getid(vim.fn.winnr("#")))
    if buf then return buf end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        buf = other(win)
        if buf then return buf end
    end
    return vim.api.nvim_get_current_buf()
end

--- The picker's items: every context source, then every prompt file.
function M.context_items(session)
    local items = {}
    for _, name in ipairs(context.order) do
        items[#items + 1] = { display = ("%-12s %s"):format(name, context.sources[name].desc), source = name }
    end
    for _, item in ipairs(prompts.list(session.cwd)) do
        items[#items + 1] = {
            display = ("%-12s %s"):format("prompt", item.name .. (item.scope == "project" and "  (project)" or "")),
            prompt = item.name,
        }
    end
    return items
end

--- Lists the context sources and the prompt files, and puts the one you
--- pick in the prompt. From the prompt it reads the window you came from,
--- with that buffer's last Visual selection as the selection.
function M.pick_context(opts)
    local session = M.session()
    local buf = context_buf(session)
    local first, last = opts and opts.first, opts and opts.last
    if not first then
        local a, b = vim.api.nvim_buf_get_mark(buf, "<")[1], vim.api.nvim_buf_get_mark(buf, ">")[1]
        if a > 0 and b >= a then first, last = a, b end
    end
    local ctx = context.capture({ buf = buf, root = session.cwd, first = first, last = last })
    local harbor_row
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        harbor_row = harbor_row or vim.api.nvim_win_get_cursor(win)[1]
    end
    if not ctx.first and context.default(ctx) == "harbor" and harbor_row then
        ctx.first, ctx.last = harbor_row, harbor_row
    end
    require("neo.plugins.picker").open({
        title = " Claude: add to the prompt ",
        items = M.context_items(session),
        on_select = function(item)
            if item.prompt then
                M.prompt(item.prompt)
            else
                M.add({ source = item.source, ctx = ctx })
            end
        end,
    })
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
    add = function(args, cmd)
        local first, last
        if cmd.range > 0 then first, last = cmd.line1, cmd.line2 end
        M.add({ source = args[1], first = first, last = last })
    end,
    context = function(_, cmd)
        if cmd.range > 0 then
            M.pick_context({ first = cmd.line1, last = cmd.line2 })
        else
            M.pick_context()
        end
    end,
    prompt = function(args)
        if args[1] then M.prompt(args[1]) else M.pick_context() end
    end,
    allow = function() M.answer("allow") end,
    always = function() M.answer("always") end,
    deny = function() M.answer("deny") end,
    agents = function() M.agents() end,
    board = function() require("neo.plugins.claude.board").open() end,
    fix = function(args)
        local loop = require("neo.plugins.claude.loop")
        local session = M.session()
        if args[1] == "stop" then
            loop.stop(session)
        elseif args[1] and not tonumber(args[1]) then
            notify("fix takes a number of rounds, or stop", vim.log.levels.ERROR)
        else
            ui.show(session)
            loop.fix(session, tonumber(args[1]))
        end
    end,
    sessions = function() M.sessions() end,
    task = function() require("neo.plugins.claude.tasks").start() end,
    anchor = function() M.offer_anchors() end,
    take = function() require("neo.plugins.claude.take").open(M.current_session().agent) end,
    finish = function() require("neo.plugins.claude.take").finish(M.current_session().agent) end,
    rewind = function()
        local agent = M.current_session().agent
        if not agent.worktree then
            notify("that agent works in your own directory: there are no checkpoints to rewind to")
            return
        end
        require("neo.plugins.claude.take").pick_rewind(agent)
    end,
    queue = function() require("neo.plugins.claude.queue").open() end,
    changes = function()
        local session = M.current_session()
        if not session.agent.main then results.set_changes(session) end
        results.show_changes(session)
    end,
    review = function(args, cmd)
        local name = vim.api.nvim_buf_get_name(0)
        if cmd.range > 0 and name ~= "" and vim.bo.buftype == "" then
            M.review({ path = context.relative(cwd(), name), first = cmd.line1, last = cmd.line2 })
        elseif args[1] and vim.fn.filereadable(args[1]) == 1 then
            M.review({ path = context.relative(cwd(), vim.fn.fnamemodify(args[1], ":p")) })
        else
            M.review({ ref = args[1] })
        end
    end,
    findings = function(args)
        if args[1] == "clear" then
            results.clear_findings()
        elseif args[1] then
            notify("no such command: findings " .. args[1], vim.log.levels.ERROR)
        else
            results.show_findings()
        end
    end,
}

local function complete(lead, line)
    local words = vim.split(line, "%s+")
    local list = {}
    if #words <= 2 then
        list = vim.tbl_keys(COMMANDS)
    elseif words[2] == "mode" and #words == 3 then
        list = MODES
    elseif words[2] == "findings" and #words == 3 then
        list = { "clear" }
    elseif words[2] == "fix" and #words == 3 then
        list = { "stop" }
    elseif words[2] == "add" and #words == 3 then
        list = context.order
    elseif words[2] == "prompt" and #words == 3 then
        list = vim.tbl_map(function(item) return item.name end, prompts.list(cwd()))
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
    registry.reset()
    ui.setup()
    results.setup()
    require("neo.plugins.claude.queue").setup()
    require("neo.plugins.claude.board").setup()
    -- "2 need you" on every window's statusline, and each project's
    -- agent's state in the Projects picker.
    local has_statusline, statusline = pcall(require, "neo.plugins.picker.statusline")
    if has_statusline and statusline.set_noter then
        statusline.set_noter(function()
            local n = registry.count("needs you")
            return n > 0 and (n == 1 and "1 needs you" or (n .. " need you")) or nil
        end)
    end
    local has_projects, projects = pcall(require, "neo.plugins.projects")
    if has_projects and projects.set_marker then
        projects.set_marker(function(path)
            local agent = registry.get(vim.fs.normalize(path))
            local state = agent and registry.state(agent)
            return state and state ~= "idle" and ("[" .. state .. "]") or nil
        end)
    end
    vim.api.nvim_create_autocmd("User", {
        group = vim.api.nvim_create_augroup("neo.claude", { clear = true }),
        pattern = "ClaudeAgents",
        callback = function() vim.cmd("redrawstatus!") end,
    })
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
