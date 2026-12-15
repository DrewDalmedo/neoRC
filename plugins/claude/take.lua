-- lua/neo/plugins/claude/take.lua
-- Taking an agent's work out of its worktree.
--
--   checkpoints   at the end of each turn an agent in a worktree commits
--                 what it changed there, so its work is a list of commits
--                 and :Claude rewind can put the files back to any of them
--   the take view its branch against yours, as files and hunks: take a
--                 hunk into your working tree, skip it, or take them all
--   finishing     squash-merge it, cherry-pick it, keep the branch, or
--                 discard it; then the worktree goes
--
-- Everything is git through Keel's git module, and the hunks are Keel's
-- own parsed diffs and patches.
local keel_git = require("neo.plugins.keel.git")
local malleable = require("neo.plugins.malleable")
local parse = require("neo.plugins.keel.parse")
local patch = require("neo.plugins.keel.patch")
local registry = require("neo.plugins.claude.registry")
local worktree = require("neo.plugins.claude.worktree")
-- (git with long paths allowed: see worktree.lua)
local git = worktree.git

local M = {}

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

local function detail(result)
    local text = vim.trim(result.stderr or "")
    if text == "" then text = vim.trim(result.stdout or "") end
    return text
end

local function first_line(text)
    return (vim.trim(tostring(text or "")):match("^[^\n]*") or ""):sub(1, 60)
end

-- Checkpoints ---------------------------------------------------------------

--- Commits whatever the agent's worktree has uncommitted, as one
--- checkpoint named after `prompt`. callback(sha) with the commit the
--- worktree is at afterwards, or callback(nil, error). Nothing to commit
--- isn't an error: the sha is the one it was already at.
function M.checkpoint(agent, prompt, callback)
    callback = callback or function() end
    local dir = agent.worktree
    if not dir or vim.fn.isdirectory(dir) ~= 1 then
        callback(nil, "the agent has no worktree")
        return
    end
    local function head()
        git.run(dir, { "rev-parse", "HEAD" }, {}, function(result)
            if result.code ~= 0 then callback(nil, detail(result)) else callback(vim.trim(result.stdout)) end
        end)
    end
    git.mutate(dir, { "add", "-A" }, {}, function(added)
        if added.code ~= 0 then
            callback(nil, detail(added))
            return
        end
        git.run(dir, { "diff", "--cached", "--quiet" }, {}, function(staged)
            if staged.code == 0 then
                head()
                return
            end
            -- (hooks are for your commits, not an agent's checkpoints)
            git.mutate(dir, { "commit", "--no-verify", "-q", "-m", "claude: " .. first_line(prompt) }, {}, function(done)
                if done.code ~= 0 then
                    callback(nil, detail(done))
                    return
                end
                head()
            end)
        end)
    end)
end

--- Records a checkpoint for the turn that just ended.
function M.turn_ended(agent)
    local session = agent.session
    local prompt
    for i = #session.blocks, 1, -1 do
        if session.blocks[i].kind == "user" then
            prompt = session.blocks[i].text
            break
        end
    end
    M.checkpoint(agent, prompt or agent.task, function(sha, err)
        if not sha then
            session:notice("No checkpoint: " .. tostring(err), true)
            return
        end
        agent.checkpoints = agent.checkpoints or {}
        local last = agent.checkpoints[#agent.checkpoints]
        if not last or last.sha ~= sha then
            agent.checkpoints[#agent.checkpoints + 1] = { sha = sha, prompt = first_line(prompt or agent.task) }
        end
    end)
end

--- The commits on the agent's branch that yours doesn't have, newest
--- first: { sha, subject }. callback(list) or callback(nil, error).
function M.commits(agent, callback)
    git.run(agent.repo, { "log", "--format=%H%x09%s", "HEAD.." .. agent.branch }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
            return
        end
        local list = {}
        for line in result.stdout:gmatch("[^\n]+") do
            local sha, subject = line:match("^(%x+)\t(.*)$")
            if sha then list[#list + 1] = { sha = sha, subject = subject } end
        end
        callback(list)
    end)
end

--- Puts the agent's worktree back to commit sha, dropping what came
--- after and anything uncommitted. callback(true) or callback(nil, error).
function M.rewind(agent, sha, callback)
    git.mutate(agent.worktree, { "reset", "--hard", "-q", sha }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
        else
            keel_git.reload_buffers()
            callback(true)
        end
    end)
end

--- Lists the agent's checkpoints to rewind its files to.
function M.pick_rewind(agent)
    if agent.session.busy then
        notify("the agent is working: interrupt it first", vim.log.levels.WARN)
        return
    end
    M.commits(agent, function(list, err)
        if not list then
            notify(err, vim.log.levels.ERROR)
            return
        end
        local items = {}
        for i, commit in ipairs(list) do
            items[#items + 1] = {
                display = ("%s  %s"):format(commit.sha:sub(1, 7), commit.subject),
                sha = commit.sha,
                drops = i - 1,
            }
        end
        items[#items + 1] = { display = "         before the agent started", sha = "HEAD", base = true, drops = #list }
        require("neo.plugins.picker").open({
            title = (" Rewind %s's files to "):format(agent.name),
            items = items,
            on_select = function(item)
                if item.drops == 0 then
                    notify("the worktree is already there")
                    return
                end
                local function go(sha)
                    malleable.confirm({
                        title = " Rewind ",
                        lines = {
                            ("Put %s's worktree back to %s?"):format(agent.name, vim.trim(item.display)),
                            ("%d later checkpoint%s and any uncommitted changes there are dropped."):format(
                                item.drops, item.drops == 1 and "" or "s"),
                            "The conversation is not rewound.",
                        },
                        on_yes = function()
                            M.rewind(agent, sha, function(ok, failure)
                                if ok then
                                    agent.session:notice("Files put back to " .. vim.trim(item.display))
                                    require("neo.plugins.claude.ui").refresh(agent.session)
                                else
                                    notify(failure, vim.log.levels.ERROR)
                                end
                            end)
                        end,
                    })
                end
                if not item.base then
                    vim.schedule(function() go(item.sha) end)
                    return
                end
                -- (where the branch left yours)
                git.run(agent.repo, { "merge-base", "HEAD", agent.branch }, {}, function(base)
                    if base.code ~= 0 then
                        notify(detail(base), vim.log.levels.ERROR)
                    else
                        go(vim.trim(base.stdout))
                    end
                end)
            end,
        })
    end)
end

-- The take view -------------------------------------------------------------

-- name -> { view, agent, files, rows, taken, skipped }
local views = {}

local function key_of(file, hunk)
    return (file.path or "?") .. "\n" .. hunk.header .. "\n" .. table.concat(hunk.lines, "\n")
end

local function path_of(file)
    for _, line in ipairs(file.header) do
        local path = line:match("^%+%+%+ b/(.+)$") or line:match("^%-%-%- a/(.+)$")
        if path then return path end
    end
    for _, line in ipairs(file.header) do
        local path = line:match("^diff %-%-git a/.- b/(.+)$")
        if path then return path end
    end
    return "?"
end

--- The view's lines for a parsed diff, and what each row is: a file, or
--- { file, hunk }. taken and skipped: hunks by key.
function M.render(files, taken, skipped)
    local lines, rows, marks = {}, {}, {}
    local left = 0
    for _, file in ipairs(files) do
        file.path = file.path or path_of(file)
        lines[#lines + 1] = file.path .. (file.binary and "  (binary: take it with finish)" or "")
        rows[#lines] = { file = file }
        marks[#marks + 1] = { #lines - 1, "ClaudeUser" }
        for _, hunk in ipairs(file.hunks or {}) do
            local key = key_of(file, hunk)
            local state = taken[key] and "taken" or (skipped[key] and "skipped") or nil
            if not state then left = left + 1 end
            lines[#lines + 1] = "  " .. hunk.header .. (state and ("  [" .. state .. "]") or "")
            rows[#lines] = { file = file, hunk = hunk }
            marks[#marks + 1] = { #lines - 1, state and "ClaudeDim" or "ClaudeTool" }
            if not state then
                for _, line in ipairs(hunk.lines) do
                    lines[#lines + 1] = "  " .. parse.clean(line)
                    rows[#lines] = { file = file, hunk = hunk }
                    local sign = line:sub(1, 1)
                    if sign == "+" then
                        marks[#marks + 1] = { #lines - 1, "ClaudeAdd" }
                    elseif sign == "-" then
                        marks[#marks + 1] = { #lines - 1, "ClaudeDelete" }
                    end
                end
            end
        end
    end
    if #lines == 0 then lines[1] = "This agent's branch has nothing yours doesn't." end
    return lines, rows, marks, left
end

local function draw(state)
    local view = state.view
    if not vim.api.nvim_buf_is_valid(view.buf) then return end
    view:when_stable(function()
        local lines, rows, marks = M.render(state.files, state.taken, state.skipped)
        state.rows = rows
        view:replace(lines)
        for _, mark in ipairs(marks) do
            pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, mark[1], 0,
                { end_col = #lines[mark[1] + 1], hl_group = mark[2], line_hl_group = mark[2] ~= "ClaudeUser" and mark[2] ~= "ClaudeTool" and mark[2] ~= "ClaudeDim" and mark[2] or nil })
        end
    end)
end

-- The agent's branch against yours, with its uncommitted work committed
-- first so nothing is missed.
local function load(state, done)
    local agent = state.agent
    local function diff()
        git.run(agent.repo, { "diff", "--no-color", "--no-ext-diff", "HEAD..." .. agent.branch }, {}, function(result)
            if result.code ~= 0 then
                notify(detail(result), vim.log.levels.ERROR)
                return
            end
            state.files = parse.diff(result.stdout)
            draw(state)
            if done then done() end
        end)
    end
    if agent.worktree and vim.fn.isdirectory(agent.worktree) == 1 and not agent.session.busy then
        M.checkpoint(agent, "work in progress", diff)
    else
        diff()
    end
end

-- Applies one hunk to your working tree. callback(ok, error).
local function apply(state, row, callback)
    local text = patch.hunk(row.file, row.hunk)
    git.mutate(state.agent.repo, { "apply", "--recount", "--whitespace=nowarn", "-" }, { stdin = text }, function(result)
        callback(result.code == 0, detail(result))
    end)
end

local function hunks_from(state, first, last)
    local list, seen = {}, {}
    for row = first, last do
        local entry = state.rows[row]
        if entry then
            for _, hunk in ipairs(entry.hunk and { entry.hunk } or entry.file.hunks or {}) do
                local key = key_of(entry.file, hunk)
                if not seen[key] and not state.taken[key] and not state.skipped[key] then
                    seen[key] = true
                    list[#list + 1] = { file = entry.file, hunk = hunk, key = key }
                end
            end
        end
    end
    return list
end

local function selection()
    local first, last = vim.fn.line("."), vim.fn.line(".")
    local mode = vim.fn.mode()
    if mode == "v" or mode == "V" or mode == "\22" then
        first, last = vim.fn.line("v"), vim.fn.line(".")
        if first > last then first, last = last, first end
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    end
    return first, last
end

local function take(state, list)
    if #list == 0 then
        notify("nothing left to take there")
        return
    end
    local index, failed = 0, {}
    local function step()
        index = index + 1
        local entry = list[index]
        if not entry then
            keel_git.reload_buffers()
            draw(state)
            if #failed > 0 then
                notify(("%d hunk%s didn't apply to your working tree:\n%s"):format(#failed, #failed == 1 and "" or "s",
                    table.concat(failed, "\n")), vim.log.levels.ERROR)
            else
                notify(("took %d hunk%s into your working tree"):format(#list, #list == 1 and "" or "s"))
            end
            return
        end
        apply(state, entry, function(ok, err)
            if ok then
                state.taken[entry.key] = true
            else
                failed[#failed + 1] = entry.file.path .. " " .. entry.hunk.header .. ": " .. first_line(err)
            end
            step()
        end)
    end
    step()
end

local function skip(state, list)
    for _, entry in ipairs(list) do state.skipped[entry.key] = true end
    draw(state)
end

local function keys(state)
    return {
        { "a", function() take(state, hunks_from(state, selection())) end, mode = { "n", "x" }, desc = "Take the hunk, or a file's hunks, into your working tree" },
        { "A", function() take(state, hunks_from(state, 1, #state.rows)) end, desc = "Take every hunk that's left" },
        { "d", function() skip(state, hunks_from(state, selection())) end, mode = { "n", "x" }, desc = "Skip the hunk: it stays on the agent's branch" },
        { "u", function()
            local first, last = selection()
            for row = first, last do
                local entry = state.rows[row]
                if entry and entry.hunk then state.skipped[key_of(entry.file, entry.hunk)] = nil end
            end
            draw(state)
        end, mode = { "n", "x" }, desc = "Stop skipping the hunk" },
        { "<CR>", function()
            local entry = state.rows[vim.fn.line(".")]
            if not entry then return end
            local path = vim.fs.joinpath(state.agent.worktree, entry.file.path)
            if vim.fn.filereadable(path) ~= 1 then return end
            vim.cmd("tabnew " .. vim.fn.fnameescape(path))
            if entry.hunk then pcall(vim.api.nvim_win_set_cursor, 0, { math.max(entry.hunk.new_start or 1, 1), 0 }) end
        end, desc = "Open the agent's copy of the file, in a new tab page" },
        { "gf", function() M.finish(state.agent) end, desc = "Finish the agent: merge, cherry-pick, keep, or discard" },
        { "gR", function() load(state) end, desc = "Read the agent's branch again" },
        { "q", function() pcall(vim.cmd, "close") end, desc = "Close" },
        { "g?", function(v) v:help() end, desc = "Show these keys" },
    }
end

--- Opens the agent's work against your branch, to take hunk by hunk.
function M.open(agent)
    if not agent.worktree or not agent.repo then
        notify("that agent works in your own directory: there is nothing to take")
        return
    end
    local name = "claude-take://" .. agent.name
    local state = views[name]
    if not state or not vim.api.nvim_buf_is_valid(state.view.buf) then
        state = { agent = agent, files = {}, rows = {}, taken = {}, skipped = {} }
        views[name] = state
        state.view = malleable.open({
            name = name,
            filetype = "claude_take",
            keys = keys(state),
            on_reload = function() draw(state) end,
            on_wipe = function() views[name] = nil end,
        })
    end
    state.agent = agent
    if vim.fn.bufwinid(state.view.buf) == -1 then
        vim.cmd("tabnew")
        local scratch = vim.api.nvim_get_current_buf()
        vim.api.nvim_win_set_buf(0, state.view.buf)
        pcall(vim.api.nvim_buf_delete, scratch, { force = true })
        vim.wo[0][0].number, vim.wo[0][0].relativenumber, vim.wo[0][0].wrap = false, false, false
        vim.wo[0][0].winbar = (" %s against your branch · a take · A take all · d skip · gf finish · g? keys "):format(agent.name)
    else
        vim.api.nvim_set_current_win(vim.fn.bufwinid(state.view.buf))
    end
    load(state)
    return state
end

-- Finishing -----------------------------------------------------------------

M.WAYS = {
    { id = "merge", label = "Merge its work into your branch as one staged change (squash)" },
    { id = "pick", label = "Cherry-pick its commits onto your branch, one by one" },
    { id = "keep", label = "Keep its branch, and remove only the worktree" },
    { id = "discard", label = "Discard its worktree and its branch" },
}

local function run(root, args, callback)
    git.mutate(root, args, {}, function(result)
        callback(result.code == 0, detail(result))
    end)
end

--- Moves Neovim's working directories out of `dir` (to `to`): the
--- global one, and any tab page's or window's own.
function M.leave(dir, to)
    local prefix = vim.fs.normalize(dir):lower() .. "/"
    local function inside(path)
        return (vim.fs.normalize(path):lower() .. "/"):sub(1, #prefix) == prefix
    end
    local here_win, here_tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
            local nr, tabnr = vim.api.nvim_win_get_number(win), vim.api.nvim_tabpage_get_number(tab)
            if vim.fn.haslocaldir(nr, tabnr) == 1 and inside(vim.fn.getcwd(nr, tabnr)) then
                pcall(vim.api.nvim_win_call, win, function() vim.cmd("lcd " .. vim.fn.fnameescape(to)) end)
            end
        end
        local tabnr = vim.api.nvim_tabpage_get_number(tab)
        if vim.fn.haslocaldir(-1, tabnr) == 1 and inside(vim.fn.getcwd(-1, tabnr)) then
            pcall(function()
                vim.api.nvim_set_current_tabpage(tab)
                vim.cmd("tcd " .. vim.fn.fnameescape(to))
            end)
        end
    end
    pcall(vim.api.nvim_set_current_tabpage, here_tab)
    pcall(vim.api.nvim_set_current_win, here_win)
    if inside(vim.fn.getcwd(-1, -1)) then pcall(vim.cmd, "cd " .. vim.fn.fnameescape(to)) end
end

--- Finishes an agent one of M.WAYS (by id). callback(true, message) or
--- callback(nil, error). On an error nothing of the agent's is removed.
function M.finish_as(agent, way, callback)
    local claude = require("neo.plugins.claude")
    local function remove(keep_branch, message)
        -- The agent's Claude Code runs in the worktree, and Neovim may
        -- have a tab page there (gw on the board): Windows removes no
        -- directory that a process is in, so both leave it first.
        claude.stop_agent(agent, function()
            M.leave(agent.worktree, agent.repo)
            worktree.remove(agent.repo, { path = agent.worktree, force = true }, function(ok, err)
                if not ok and vim.fn.isdirectory(agent.worktree) == 1 then
                    callback(nil, "couldn't remove the worktree: " .. tostring(err)
                        .. "\n(is something else using that directory? Finish the agent again once it isn't)")
                    return
                end
                local function done()
                    claude.drop_agent(agent)
                    keel_git.reload_buffers()
                    callback(true, message)
                end
                if keep_branch then
                    done()
                else
                    run(agent.repo, { "branch", "-D", agent.branch }, done)
                end
            end)
        end)
    end
    -- (after a removal that failed half way there are no files left to
    -- commit: the work was committed the first time)
    local checkpoint = worktree.leftover(agent.worktree)
        and function(_, _, done) done() end or M.checkpoint
    checkpoint(agent, "work in progress", function(_, checkpoint_err)
        if checkpoint_err and vim.fn.isdirectory(agent.worktree or "") == 1 then
            callback(nil, "couldn't commit the agent's work: " .. checkpoint_err)
            return
        end
        if way == "keep" then
            remove(true, ("kept the branch %s"):format(agent.branch))
        elseif way == "discard" then
            remove(false, ("discarded %s"):format(agent.name))
        elseif way == "merge" then
            run(agent.repo, { "merge", "--squash", agent.branch }, function(ok, err)
                if not ok then
                    callback(nil, "the merge didn't go through, so nothing of the agent's was removed:\n" .. err)
                    return
                end
                remove(false, ("%s's work is staged in your branch: commit it when you've looked"):format(agent.name))
            end)
        elseif way == "pick" then
            run(agent.repo, { "cherry-pick", "HEAD.." .. agent.branch }, function(ok, err)
                if not ok then
                    callback(nil, "the cherry-pick stopped, so nothing of the agent's was removed. "
                        .. "Finish it or run git cherry-pick --abort:\n" .. err)
                    return
                end
                remove(false, ("%s's commits are on your branch"):format(agent.name))
            end)
        else
            callback(nil, "no such way to finish: " .. tostring(way))
        end
    end)
end

--- Asks how to finish an agent, then does it.
function M.finish(agent)
    if not agent.worktree or not agent.repo then
        notify("that agent works in your own directory: there is nothing to finish")
        return
    end
    if agent.session and agent.session.busy then
        notify("the agent is working: interrupt it first", vim.log.levels.WARN)
        return
    end
    vim.ui.select(M.WAYS, {
        prompt = "Finish " .. agent.name .. ":",
        format_item = function(way) return way.label end,
    }, function(way)
        if not way then return end
        local function go()
            M.finish_as(agent, way.id, function(ok, message)
                notify(message, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
                registry.touch()
            end)
        end
        if way.id == "discard" then
            vim.schedule(function()
                malleable.confirm({
                    title = " Discard ",
                    lines = { ("Throw away %s's worktree and the branch %s?"):format(agent.name, agent.branch), "Its commits will be gone." },
                    on_yes = go,
                })
            end)
        else
            go()
        end
    end)
end

return M
