-- lua/neo/plugins/claude/board.lua
-- The dispatch board: claude://board, a buffer with one agent per line
-- that you edit to give out work.
--
--   [working]    fix-parser  Make the parser accept trailing commas
--   [needs you]  docs-keel   Update Keel's docs for the new log keys
--   Add a :Claude cost command
--
-- :w reads the buffer as a plan, the way Harbor reads a listing:
--
--   a new line            starts an agent on that task, in a new worktree
--                         of the working directory's repository
--   a changed task        is sent to that agent as a follow-up
--   a deleted line        stops that agent (its worktree stays)
--
-- and shows what it will do before doing it. A new line is the task, or
-- "name: task" to choose the agent's name. The state in front of each
-- line is drawn, not text, so it can't be edited.
--
-- render, parse, and plan are plain functions over lines; apply does the
-- work.
local malleable = require("neo.plugins.malleable")
local registry = require("neo.plugins.claude.registry")
local worktree = require("neo.plugins.claude.worktree")

local M = {}

local GAP = "  "
local STATE_HL = {
    ["needs you"] = "ClaudeAsk",
    working = "ClaudeAssistant",
    done = "ClaudeUser",
    failed = "ClaudeError",
    idle = "ClaudeDim",
    stopped = "ClaudeDim",
}

local view

local function claude()
    return require("neo.plugins.claude")
end

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

--- The agents the board lists: the ones with a task.
function M.agents()
    local list = {}
    for _, agent in ipairs(registry.list()) do
        if agent.task and not agent.main then list[#list + 1] = agent end
    end
    return list
end

local function one_line(text)
    return (tostring(text or ""):gsub("%s*\n%s*", " "))
end

--- The board's lines for agents ({ name, task }), names in a column.
function M.render(agents)
    local width = 0
    for _, agent in ipairs(agents) do
        width = math.max(width, #agent.name)
    end
    local lines = {}
    for i, agent in ipairs(agents) do
        lines[i] = agent.name .. (" "):rep(width - #agent.name) .. GAP .. one_line(agent.task)
    end
    if #lines == 0 then lines[1] = "" end
    return lines
end

--- A line as { name, task }: an agent's line when it starts with one of
--- names and a gap, else a new task, with a name when written "name: task".
function M.parse_line(line, names)
    local text = vim.trim(line)
    if text == "" then return nil end
    local name, rest = text:match("^(%S+)%s%s+(.*)$")
    if not name then name = text:match("^(%S+)$") end
    if name and names[name] then
        return { name = name, task = vim.trim(rest or ""), known = true }
    end
    local chosen, task = text:match("^([%w][%w._-]*):%s+(.+)$")
    if chosen then
        return { name = worktree.slug(chosen), task = vim.trim(task), new = true }
    end
    return { task = text, new = true }
end

-- A name for a task: its first words, short, and not one that's taken.
local function name_for(task, taken)
    local words = {}
    for word in task:lower():gmatch("[%w]+") do
        words[#words + 1] = word
        if #words == 3 then break end
    end
    local base = (worktree.slug(table.concat(words, "-")) or "task"):sub(1, 24):gsub("%-+$", "")
    local name, n = base, 1
    while taken[name] do
        n = n + 1
        name = base .. "-" .. n
    end
    return name
end

--- What saving `lines` means for `agents` ({ name, task }). Returns the
--- actions, in order, and a list of errors that stop the save:
---
---   { kind = "send", name, text }    a changed task
---   { kind = "start", name, task }   a new line
---   { kind = "stop", name }          a deleted line
function M.plan(agents, lines)
    local names, tasks = {}, {}
    for _, agent in ipairs(agents) do
        names[agent.name], tasks[agent.name] = true, one_line(agent.task)
    end
    local actions, errors, seen = {}, {}, {}
    local taken = vim.deepcopy(names)
    local starts = {}
    for row, line in ipairs(lines) do
        local entry = M.parse_line(line, names)
        if entry and entry.known then
            if seen[entry.name] then
                errors[#errors + 1] = ("line %d: %s is on the board twice"):format(row, entry.name)
            elseif entry.task == "" then
                errors[#errors + 1] = ("line %d: %s has no task (delete the line to stop it)"):format(row, entry.name)
            elseif entry.task ~= tasks[entry.name] then
                actions[#actions + 1] = { kind = "send", name = entry.name, text = entry.task }
            end
            seen[entry.name] = true
        elseif entry then
            if entry.name and taken[entry.name] then
                errors[#errors + 1] = ("line %d: there is already an agent called %s"):format(row, entry.name)
            else
                local name = entry.name or name_for(entry.task, taken)
                taken[name] = true
                starts[#starts + 1] = { kind = "start", name = name, task = entry.task }
            end
        end
    end
    vim.list_extend(actions, starts)
    for _, agent in ipairs(agents) do
        if not seen[agent.name] then actions[#actions + 1] = { kind = "stop", name = agent.name } end
    end
    return actions, errors
end

--- An action as a line of the confirmation.
function M.describe(action)
    if action.kind == "start" then
        return ("start  %s: %s"):format(action.name, action.task)
    elseif action.kind == "send" then
        return ("send   %s: %s"):format(action.name, action.text)
    end
    return ("stop   %s (its worktree and branch stay)"):format(action.name)
end

-- Drawing -------------------------------------------------------------------

local function valid()
    return view and vim.api.nvim_buf_is_valid(view.buf)
end

local function by_name()
    local map = {}
    for _, agent in ipairs(M.agents()) do map[agent.name] = agent end
    return map
end

--- What the board's agents have cost so far in this Neovim, in dollars.
function M.total()
    local total = 0
    for _, agent in ipairs(M.agents()) do
        if not agent.saved and agent.session.cost then total = total + agent.session.cost end
    end
    return total
end

-- The state in front of each agent's line, as virtual text.
local function mark()
    if not valid() then return end
    local agents = by_name()
    local names = {}
    for name in pairs(agents) do names[name] = true end
    vim.api.nvim_buf_clear_namespace(view.buf, view.ns, 0, -1)
    local total, last = M.total(), vim.api.nvim_buf_line_count(view.buf) - 1
    if total > 0 then
        pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, last, 0,
            { virt_lines = { { { ("%sTotal $%.2f"):format((" "):rep(13), total), "ClaudeDim" } } } })
    end
    for row, line in ipairs(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)) do
        local entry = M.parse_line(line, names)
        local label, group = "", "ClaudeDim"
        if entry and entry.known then
            local agent = agents[entry.name]
            local state = agent.saved and "stopped" or registry.state(agent)
            label, group = "[" .. state .. "]", STATE_HL[state] or "ClaudeDim"
            local cost = not agent.saved and agent.session.cost
            if cost then
                pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, row - 1, 0,
                    { virt_text = { { ("$%.2f"):format(cost), "ClaudeDim" } }, virt_text_pos = "eol" })
            end
            pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, row - 1, 0, { end_col = #entry.name, hl_group = "ClaudeUser" })
        elseif entry then
            label = "[new]"
        end
        pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, row - 1, 0, {
            virt_text = { { label .. (" "):rep(13 - #label), group } },
            virt_text_pos = "inline",
            right_gravity = false,
        })
    end
end

-- Redraws: the lines too when you have no unsaved edits, else only the
-- states, so nothing you typed is touched.
local function draw(force)
    if not valid() then return end
    if force or not vim.bo[view.buf].modified then
        view:when_stable(function()
            view:replace(M.render(M.agents()), { force = force })
            vim.bo[view.buf].modified = false
            mark()
        end)
    else
        mark()
    end
end

-- Apply ---------------------------------------------------------------------

local function running()
    local n = 0
    for _, agent in ipairs(registry.list()) do
        if not agent.saved and agent.session.busy then n = n + 1 end
    end
    return n
end

local function start(action, repo, done)
    worktree.create(repo.root, action.name, function(made, err)
        if not made then
            notify(("can't start %s: %s"):format(action.name, err), vim.log.levels.ERROR)
            done()
            return
        end
        local options = require("neo.plugins.claude.config").get()
        local agent = registry.add({
            id = "board:" .. made.path,
            name = action.name,
            dir = made.path,
            worktree = made.path,
            branch = made.branch,
            repo = repo.root,
            task = action.task,
            mode = options.board_mode,
            wiki = action.wiki,
        })
        claude().send(action.prompt or action.task, agent.session)
        done(agent)
    end)
end

--- Starts one agent on `opts.task` in a new worktree of the repository
--- `opts.root` is in, without the board being open. opts.prompt is what
--- it is sent when that is more than the task; opts.wiki is kept on the
--- agent. callback(agent) or callback(nil, why).
function M.start_task(opts, callback)
    local repo = require("neo.plugins.keel.git").find(opts.root)
    if not repo then
        callback(nil, vim.fn.fnamemodify(opts.root, ":~") .. " isn't in a Git repository")
        return
    end
    local options = require("neo.plugins.claude.config").get()
    if running() + 1 > options.max_agents then
        callback(nil, ("that would have more than %d agents working at once (the max_agents option)"):format(options.max_agents))
        return
    end
    local taken = {}
    for _, agent in ipairs(registry.list()) do taken[agent.name] = true end
    local action = { kind = "start", name = name_for(opts.task, taken), task = opts.task, prompt = opts.prompt, wiki = opts.wiki }
    start(action, repo, function(agent)
        if agent then callback(agent) else callback(nil, "the worktree couldn't be made") end
    end)
end

--- Carries out a plan's actions, then calls done().
function M.apply(actions, done)
    local agents = by_name()
    local repo
    local index = 0
    local function step()
        index = index + 1
        local action = actions[index]
        if not action then
            registry.touch()
            done()
            return
        end
        local agent = agents[action.name]
        if action.kind == "send" then
            if agent.saved then agent = claude().adopt(agent) end
            agent.task = action.text
            claude().send(action.text, agent.session)
            step()
        elseif action.kind == "stop" then
            claude().drop_agent(agent)
            step()
        else
            repo = repo or require("neo.plugins.keel.git").find(vim.fn.getcwd())
            start(action, repo, step)
        end
    end
    step()
end

local function save(v, done)
    local agents = M.agents()
    local actions, errors = M.plan(agents, vim.api.nvim_buf_get_lines(v.buf, 0, -1, false))
    if #errors > 0 then
        notify(table.concat(errors, "\n"), vim.log.levels.ERROR)
        done(false)
        return
    end
    if #actions == 0 then
        done(true)
        draw(true)
        return
    end
    local starts = 0
    for _, action in ipairs(actions) do
        if action.kind == "start" then starts = starts + 1 end
    end
    if starts > 0 then
        local options = require("neo.plugins.claude.config").get()
        if not require("neo.plugins.keel.git").find(vim.fn.getcwd()) then
            notify("the working directory isn't a Git repository, so a new agent would have no worktree of its own. "
                .. "Use :Claude there instead", vim.log.levels.ERROR)
            done(false)
            return
        end
        if running() + starts > options.max_agents then
            notify(("that would have more than %d agents working at once (the max_agents option)"):format(options.max_agents),
                vim.log.levels.ERROR)
            done(false)
            return
        end
    end
    -- (scheduled: focus returns to the view when :w ends)
    vim.schedule(function()
        malleable.confirm({
            title = " Board ",
            lines = vim.tbl_map(M.describe, actions),
            on_yes = function()
                M.apply(actions, function()
                    done(true)
                    draw(true)
                end)
            end,
            on_no = function() done(false) end,
        })
    end)
end

-- Keys ----------------------------------------------------------------------

local function agent_at_cursor()
    local agents = by_name()
    local names = {}
    for name in pairs(agents) do names[name] = true end
    local entry = M.parse_line(vim.api.nvim_get_current_line(), names)
    return entry and entry.known and agents[entry.name] or nil
end

local function open_transcript()
    local agent = agent_at_cursor()
    if not agent then
        notify("no agent on this line yet: :w starts one")
        return
    end
    claude().open_agent(agent)
end

local function open_worktree()
    local agent = agent_at_cursor()
    if not agent or not agent.worktree then return end
    if vim.fn.isdirectory(agent.worktree) ~= 1 then
        notify(agent.worktree .. " is gone", vim.log.levels.WARN)
        return
    end
    vim.cmd("tabnew")
    vim.cmd("tcd " .. vim.fn.fnameescape(agent.worktree))
    require("neo.plugins.keel").open()
end

local function keys()
    return {
        { "<CR>", open_transcript, desc = "Open the agent's transcript" },
        { "gw", open_worktree, desc = "Open the agent's worktree in Keel, in a new tab page" },
        { "gt", function()
            local agent = agent_at_cursor()
            if agent then require("neo.plugins.claude.take").open(claude().adopt(agent)) end
        end, desc = "Take the agent's work: its hunks against your branch" },
        { "gf", function()
            local agent = agent_at_cursor()
            if agent then require("neo.plugins.claude.take").finish(claude().adopt(agent)) end
        end, desc = "Finish the agent: merge, cherry-pick, keep, or discard" },
        { "gR", function() draw(true) end, desc = "Redraw, dropping unsaved edits" },
        { "g?", function(v) v:help() end, desc = "Show these keys" },
    }
end

--- Opens the board in the current window.
function M.open()
    if not valid() then
        view = malleable.open({
            name = "claude://board",
            filetype = "claude_board",
            editable = true,
            keys = keys(),
            on_write = save,
            on_reload = function() mark() end,
            on_wipe = function() view = nil end,
        })
    end
    vim.api.nvim_win_set_buf(0, view.buf)
    vim.wo[0][0].number, vim.wo[0][0].relativenumber, vim.wo[0][0].wrap = false, false, false
    draw()
end

function M.setup()
    vim.api.nvim_create_autocmd("User", {
        group = vim.api.nvim_create_augroup("neo.claude.board", { clear = true }),
        pattern = "ClaudeAgents",
        callback = function() draw() end,
    })
    -- The states follow the lines as you edit them.
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        group = "neo.claude.board",
        pattern = "claude://board",
        callback = mark,
    })
end

return M
