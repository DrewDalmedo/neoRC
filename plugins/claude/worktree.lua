-- lua/neo/plugins/claude/worktree.lua
-- Git worktrees for agents, so several can work on one repository without
-- touching each other's files or yours. Each agent gets
--
--   <parent>/<repo>-claude/<name>     on the branch claude/<name>
--
-- beside the repository, not inside it, so searching the repository
-- doesn't find every agent's copy of every file.
--
-- Everything runs through Keel's git module. Removing never throws work
-- away quietly: a worktree with uncommitted changes is only removed when
-- asked to with force.
local git = require("neo.plugins.keel.git")

local M = {}

M.BRANCH_PREFIX = "claude/"

--- A name that is safe as a directory and a branch: lower case, with
--- anything else as "-". nil when nothing is left.
function M.slug(text)
    local slug = tostring(text or ""):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    if slug == "" then return nil end
    return slug
end

--- Where the worktree called name lives for the repository at root.
function M.path(root, name)
    root = vim.fs.normalize(root)
    return vim.fs.joinpath(vim.fs.dirname(root), vim.fs.basename(root) .. "-claude", name)
end

function M.branch(name)
    return M.BRANCH_PREFIX .. name
end

local function detail(result)
    local text = vim.trim(result.stderr or "")
    if text == "" then text = vim.trim(result.stdout or "") end
    return text
end

--- Makes the worktree called name from root's HEAD, on a new branch.
--- callback({ path, branch }) or callback(nil, error).
function M.create(root, name, callback)
    local path, branch = M.path(root, name), M.branch(name)
    if vim.uv.fs_stat(path) then
        callback(nil, path .. " already exists")
        return
    end
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    git.mutate(root, { "worktree", "add", "-b", branch, path }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
        else
            callback({ path = path, branch = branch })
        end
    end)
end

--- root's worktrees: { path, branch, head, main }, the repository's own
--- first. Read from git, so ones made by hand or on another day are there.
function M.list(root, callback)
    git.run(root, { "worktree", "list", "--porcelain" }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
            return
        end
        callback(M.parse(result.stdout))
    end)
end

--- The entries of `git worktree list --porcelain`.
function M.parse(text)
    local list, entry = {}, nil
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        local key, value = line:match("^(%S+)%s*(.*)$")
        if key == "worktree" then
            entry = { path = vim.fs.normalize(value), main = #list == 0 or nil }
            list[#list + 1] = entry
        elseif entry and key == "HEAD" then
            entry.head = value
        elseif entry and key == "branch" then
            entry.branch = value:gsub("^refs/heads/", "")
        elseif entry and key == "detached" then
            entry.detached = true
        end
    end
    return list
end

--- Whether the worktree at path has changes that aren't committed.
--- callback(dirty, error).
function M.dirty(path, callback)
    git.run(path, { "status", "--porcelain" }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
        else
            callback(vim.trim(result.stdout) ~= "")
        end
    end)
end

--- Removes a worktree, and its branch when that is fully merged. opts:
--- path, branch, and force to remove one with uncommitted changes.
--- callback(true, { branch_kept }) or callback(nil, error, dirty).
function M.remove(root, opts, callback)
    M.dirty(opts.path, function(dirty, err)
        if dirty == nil and vim.uv.fs_stat(opts.path) then
            callback(nil, err)
            return
        end
        if dirty and not opts.force then
            callback(nil, "it has uncommitted changes", true)
            return
        end
        local args = { "worktree", "remove" }
        if opts.force then args[#args + 1] = "--force" end
        args[#args + 1] = opts.path
        git.mutate(root, args, {}, function(result)
            if result.code ~= 0 then
                callback(nil, detail(result))
                return
            end
            if not opts.branch then
                callback(true, {})
                return
            end
            -- (-d refuses a branch that isn't merged, which is the point)
            git.mutate(root, { "branch", "-d", opts.branch }, {}, function(deleted)
                callback(true, { branch_kept = deleted.code ~= 0 or nil })
            end)
        end)
    end)
end

return M
