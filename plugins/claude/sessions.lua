-- lua/neo/plugins/claude/sessions.lua
-- Earlier conversations of a directory, read from where Claude Code keeps
-- them: <config dir>/projects/<the directory, with every character that
-- isn't a letter or digit turned into "-">/<session id>.jsonl. That
-- layout is Claude Code's own and not documented, so everything here
-- fails soft: a file that doesn't read as expected is left out.
local M = {}

--- Where Claude Code keeps its files.
function M.config_dir()
    local dir = vim.env.CLAUDE_CONFIG_DIR
    if dir and dir ~= "" then return dir end
    return vim.fs.joinpath(vim.uv.os_homedir(), ".claude")
end

--- The directory holding `root`'s conversations.
function M.dir(root)
    local name = root:gsub("[^%w]", "-")
    return vim.fs.joinpath(M.config_dir(), "projects", name)
end

local function text_of(content)
    if type(content) == "string" then return content end
    if type(content) ~= "table" then return nil end
    for _, part in ipairs(content) do
        if type(part) == "table" and part.type == "text" and type(part.text) == "string" then return part.text end
    end
end

--- The first prompt in a conversation's file, as one line, or nil. Reads
--- only the start of the file.
function M.first_prompt(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local found
    for _ = 1, 200 do
        local line = file:read("*l")
        if not line then break end
        if line:find('"type":"user"', 1, true) then
            local ok, msg = pcall(vim.json.decode, line)
            local text = ok and type(msg) == "table" and msg.type == "user" and not msg.isSidechain and not msg.isMeta
                and type(msg.message) == "table" and text_of(msg.message.content)
            -- (commands and their output are recorded as user messages too)
            if text and vim.trim(text) ~= "" and not text:find("^%s*<") then
                found = vim.trim(text):gsub("%s+", " ")
                break
            end
        end
    end
    file:close()
    return found
end

--- root's conversations, newest first: { id, path, time, prompt }.
function M.list(root)
    local dir = M.dir(root)
    local list = {}
    for name, kind in vim.fs.dir(dir) do
        local id = name:match("^(.+)%.jsonl$")
        if id and kind == "file" then
            local path = vim.fs.joinpath(dir, name)
            local stat = vim.uv.fs_stat(path)
            local prompt = M.first_prompt(path)
            if stat and prompt then
                list[#list + 1] = { id = id, path = path, time = stat.mtime.sec, prompt = prompt }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.id < b.id
    end)
    return list
end

--- How long ago `time` was, in a few characters.
function M.ago(time, now)
    local seconds = math.max(0, (now or os.time()) - time)
    if seconds < 3600 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 86400 then return ("%dh"):format(math.floor(seconds / 3600)) end
    return ("%dd"):format(math.floor(seconds / 86400))
end

return M
