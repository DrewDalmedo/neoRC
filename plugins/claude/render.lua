-- lua/neo/plugins/claude/render.lua
-- A session's blocks as buffer lines. Like Keel's status, the buffer is a
-- render of the model: collapsed things simply aren't in it, and rows maps
-- each line back to the block it shows.
--
--   local out = render.render(session)
--   out.lines   the buffer's lines
--   out.rows    row (from 1) -> block
--   out.heads   rows of the "You" headings, for jumping between turns
--   out.marks   { row (from 0), group } for a whole line, or
--               { row, group, col, end_col } for part of one
local M = {}

local MAX_RESULT_LINES = 30
local MAX_INPUT_LINES = 60
local INDENT = "    "

local function split(text)
    return vim.split((tostring(text):gsub("\r", "")), "\n", { plain = true })
end

--- path, relative to the session's directory when it's inside it.
function M.relative(session, path)
    local normal = vim.fs.normalize(path)
    local cwd = session.cwd or ""
    if cwd ~= "" and normal:sub(1, #cwd + 1) == cwd .. "/" then
        return normal:sub(#cwd + 2)
    end
    return normal
end

local function first_line(text)
    local line = split(text)[1] or ""
    if #line > 100 then line = line:sub(1, 100) .. "…" end
    return line
end

--- What a tool call is about, in one line.
function M.summary(session, tool)
    local input = tool.input or {}
    if type(input.file_path) == "string" then return M.relative(session, input.file_path) end
    if type(input.notebook_path) == "string" then return M.relative(session, input.notebook_path) end
    for _, key in ipairs({ "command", "pattern", "description", "url", "query", "prompt", "skill" }) do
        if type(input[key]) == "string" then return first_line(input[key]) end
    end
    if type(input.questions) == "table" and input.questions[1] then
        return first_line(input.questions[1].question or "")
    end
    return ""
end

-- Tools whose result only repeats what the call already shows.
local QUIET = { Edit = true, MultiEdit = true, Write = true, NotebookEdit = true }

-- What a tool call answered, as lines for a reader: without the notes
-- Claude Code adds for the model, Read's line numbers, or blank ends.
local function result_lines(tool)
    local text = tool.result:gsub("<system%-reminder>.-</system%-reminder>", "")
    local lines = split(text)
    if tool.name == "Read" then
        for i, line in ipairs(lines) do
            lines[i] = line:gsub("^%s*%d+[\t→]", "", 1)
        end
    end
    while #lines > 0 and vim.trim(lines[#lines]) == "" do lines[#lines] = nil end
    while #lines > 0 and vim.trim(lines[1]) == "" do table.remove(lines, 1) end
    return lines
end

local function capped(lines, max)
    if #lines <= max then return lines, nil end
    local kept = {}
    for i = 1, max do kept[i] = lines[i] end
    return kept, ("… %d more lines"):format(#lines - max)
end

-- detail(text, group) adds one indented line.
local function input_lines(tool, detail)
    local input = tool.input or {}
    local function body(text, prefix, group)
        local lines, more = capped(split(text), MAX_INPUT_LINES)
        for _, line in ipairs(lines) do detail(prefix .. line, group) end
        if more then detail(more, "ClaudeDim") end
    end

    if tool.name == "Bash" and type(input.command) == "string" then
        body(input.command, "$ ", "ClaudeCommand")
    elseif type(input.old_string) == "string" and type(input.new_string) == "string" then
        body(input.old_string, "- ", "ClaudeDelete")
        body(input.new_string, "+ ", "ClaudeAdd")
    elseif tool.name == "Write" and type(input.content) == "string" then
        body(input.content, "+ ", "ClaudeAdd")
    elseif tool.name == "ExitPlanMode" and type(input.plan) == "string" then
        body(input.plan, "")
    elseif type(input.questions) == "table" then
        for _, question in ipairs(input.questions) do
            detail(tostring(question.question or ""), "ClaudeCommand")
            for _, option in ipairs(question.options or {}) do
                local about = option.description and (": " .. first_line(option.description)) or ""
                detail("  - " .. tostring(option.label) .. about)
            end
        end
    else
        -- (the heading line shows the path already)
        local keys = vim.tbl_filter(function(key)
            return key ~= "file_path" and key ~= "notebook_path"
        end, vim.tbl_keys(input))
        table.sort(keys)
        for _, key in ipairs(keys) do
            local value = input[key]

            if type(value) ~= "string" then
                local ok, encoded = pcall(vim.json.encode, value)
                value = ok and encoded or tostring(value)
            end
            if value:find("\n", 1, true) then
                detail(key .. ":")
                body(value, "  ")
            else
                detail(key .. ": " .. value)
            end
        end
    end
end

local function tool_lines(session, tool, add)
    local permission = tool.permission
    local pending = permission and permission.state == "pending"
    local open = tool.open or pending

    local marker = pending and "?" or (open and "v" or ">")
    local summary = M.summary(session, tool)
    local note = ""
    if pending then
        note = "  (needs permission)"
    elseif permission and permission.state == "denied" then
        note = "  (denied)"
    elseif permission and permission.state == "cancelled" and not tool.done then
        note = "  (cancelled)"
    elseif not tool.done then
        note = "  …"
    end
    local group = "ClaudeTool"
    if pending then group = "ClaudeAsk" elseif tool.is_error then group = "ClaudeError" end
    -- The marker, the name, what it's about, and its state, each its own
    -- colour (the summary keeps the text's).
    -- (an MCP tool is mcp__server__tool: this Neovim's read as "Neovim x")
    local name = tool.name:gsub("^mcp__neovim__", "Neovim "):gsub("^mcp__(.-)__", "%1 ")
    local head = marker .. " " .. name
    local body = head .. (summary ~= "" and ("  " .. summary) or "")
    local parts = { { "ClaudeDim", 0, #marker }, { group, #marker + 1, #head } }
    if note ~= "" then
        parts[3] = { pending and "ClaudeAsk" or "ClaudeDim", #body, #body + #note }
    end
    add(body .. note, tool, parts)
    if not open then return end

    local function detail(text, hl)
        add(text == "" and "" or (INDENT .. text), tool, hl)
    end
    input_lines(tool, detail)
    if pending then
        local always = permission.suggestions and #permission.suggestions > 0
        local hint = always and "a allow · A always allow · d deny" or "a allow · d deny"
        if tool.name == "Edit" or tool.name == "Write" or tool.name == "ExitPlanMode" then
            hint = hint .. " · <CR> change it first"
        end
        detail(hint, "ClaudeAsk")
    end
    if tool.result and tool.result ~= "" and (tool.is_error or not QUIET[tool.name]) then
        local lines, more = capped(result_lines(tool), MAX_RESULT_LINES)
        for _, line in ipairs(lines) do
            detail(line, tool.is_error and "ClaudeError" or "ClaudeDim")
        end
        if more then detail(more, "ClaudeDim") end
    end
end

function M.render(session)
    local out = { lines = {}, rows = {}, heads = {}, marks = {} }

    local function add(text, block, group)
        out.lines[#out.lines + 1] = text
        if block then out.rows[#out.lines] = block end
        if type(group) == "table" then
            for _, part in ipairs(group) do
                out.marks[#out.marks + 1] = { #out.lines - 1, part[1], part[2], part[3] }
            end
        elseif group then
            out.marks[#out.marks + 1] = { #out.lines - 1, group }
        end
    end
    local function gap()
        if #out.lines > 0 and out.lines[#out.lines] ~= "" then add("") end
    end

    local speaker = nil
    local function heading(who)
        if speaker == who then return end
        speaker = who
        gap()
        add(who, nil, who == "You" and "ClaudeUser" or "ClaudeAssistant")
        if who == "You" then out.heads[#out.heads + 1] = #out.lines end
        add("")
    end

    local last_kind = nil
    for _, block in ipairs(session.blocks) do
        local kind = block.kind
        if kind == "user" then
            -- (each prompt gets its own heading)
            speaker = nil
            heading("You")
            for _, line in ipairs(split(block.text)) do add(line, block) end
        elseif kind == "text" then
            if block.text ~= "" then
                heading("Claude")
                gap()
                for _, line in ipairs(split(block.text)) do add(line, block) end
            end
        elseif kind == "thinking" then
            heading("Claude")
            gap()
            add((block.open and "v" or ">") .. " Thinking", block, "ClaudeDim")
            if block.open then
                for _, line in ipairs(split(block.text)) do add(INDENT .. line, block, "ClaudeDim") end
            end
        elseif kind == "tool" then
            heading("Claude")
            -- Consecutive tool calls stay together as a list.
            if last_kind ~= "tool" then gap() end
            tool_lines(session, block, add)
        elseif kind == "notice" then
            gap()
            for _, line in ipairs(split(block.text)) do
                add("  " .. line, block, block.error and "ClaudeError" or "ClaudeDim")
            end
            speaker = nil
        end
        if kind ~= "text" or block.text ~= "" then last_kind = kind end
    end

    if #out.lines == 0 then
        add("  Write a prompt below and save it (:w) to send it.", nil, "ClaudeDim")
    end
    return out
end

return M
