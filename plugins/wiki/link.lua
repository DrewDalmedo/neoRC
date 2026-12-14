-- lua/neo/plugins/wiki/link.lua
-- Markdown links as text: finding them in a line, taking a target apart,
-- and writing one. Nothing here touches a buffer or a file.
--
-- Only inline links count, [text](target), with the target either bare
-- (parentheses in it balanced or written %28 %29) or in <angle brackets>,
-- and an optional "title" after it. Reference links ([text][ref]) and
-- [[wikilinks]] aren't links here.

local M = {}

-- The ] closing the [ at open (a byte index), or nil. Brackets inside
-- nest, and a backslash takes the next character as it is.
local function closing_bracket(line, open)
    local depth, i = 1, open + 1
    while i <= #line do
        local c = line:sub(i, i)
        if c == "\\" then
            i = i + 1
        elseif c == "[" then
            depth = depth + 1
        elseif c == "]" then
            depth = depth - 1
            if depth == 0 then return i end
        end
        i = i + 1
    end
    return nil
end

-- The target of a link whose ( is at open, the index of its closing ),
-- and the indexes the target is written between (its < > included), or
-- nil when what follows isn't a link's (target "title").
local function destination(line, open)
    local i = open + 1
    while line:sub(i, i):match("%s") do i = i + 1 end
    local target
    local from, to = i, nil
    if line:sub(i, i) == "<" then
        local close = line:find(">", i + 1, true)
        if not close then return nil end
        target = line:sub(i + 1, close - 1)
        i = close + 1
    else
        local start, depth = i, 0
        while i <= #line do
            local c = line:sub(i, i)
            if c == "\\" then
                i = i + 1
            elseif c == "(" then
                depth = depth + 1
            elseif c == ")" then
                if depth == 0 then break end
                depth = depth - 1
            elseif c:match("%s") then
                break
            end
            i = i + 1
        end
        target = line:sub(start, i - 1)
    end
    to = i - 1
    while line:sub(i, i):match("%s") do i = i + 1 end
    local quote = line:sub(i, i)
    if quote == '"' or quote == "'" then
        local close = line:find(quote, i + 1, true)
        if not close then return nil end
        i = close + 1
        while line:sub(i, i):match("%s") do i = i + 1 end
    end
    if line:sub(i, i) ~= ")" then return nil end
    return target, i, from, to
end

--- Every link in line, in order: { first, last, text, target,
--- target_first, target_last }, first and last being the byte indexes
--- (from 1) of its [ and its ), and the target's own those it is written
--- between (target_last is target_first - 1 for an empty one).
function M.all(line)
    local out, i = {}, 1
    while true do
        local open = line:find("[", i, true)
        if not open then break end
        i = open + 1
        if open == 1 or line:sub(open - 1, open - 1) ~= "\\" then
            local close = closing_bracket(line, open)
            if close and line:sub(close + 1, close + 1) == "(" then
                local target, last, from, to = destination(line, close + 1)
                if target then
                    out[#out + 1] = {
                        first = open,
                        last = last,
                        text = line:sub(open + 1, close - 1),
                        target = target,
                        target_first = from,
                        target_last = to,
                    }
                    i = last + 1
                end
            end
        end
    end
    return out
end

--- The link in line that the byte column col (from 0, as a cursor's) is
--- on, or nil.
function M.at(line, col)
    for _, link in ipairs(M.all(line)) do
        if col + 1 >= link.first and col + 1 <= link.last then
            return link
        end
    end
    return nil
end

local function decode(s)
    return (s:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

--- A target taken apart: { url = target } for one with a scheme
--- (https:, mailto:; a lone letter is a drive, not a scheme), else
--- { path, anchor }, percent-decoded, either of which may be "" or nil:
--- "page.md#top" is { path = "page.md", anchor = "top" }.
function M.parse(target)
    target = vim.trim(target)
    if target:match("^%a[%w+.-]+:") then
        return { url = target }
    end
    local path, anchor = target:match("^(.-)#(.*)$")
    if not path then
        path = target
    end
    return { path = decode(path), anchor = anchor and decode(anchor) or nil }
end

--- path as a link target: what would end the target early, or read as
--- something else, is percent-encoded.
function M.encode(path)
    return (path:gsub("[%%%s()<>#]", function(c)
        return ("%%%02X"):format(c:byte())
    end))
end

--- A link: [text](path), with path encoded.
function M.make(text, path)
    return ("[%s](%s)"):format(text, M.encode(path))
end

--- The anchor a heading's text gets, as GitHub derives it: lower case,
--- punctuation dropped, spaces as hyphens.
function M.anchor(heading)
    local s = vim.fn.tolower(vim.trim(heading))
    s = s:gsub("[^%w%-_ \128-\255]", "")
    return (s:gsub(" ", "-"))
end

--- The text of line when it's a heading (# to ######), else nil.
function M.heading(line)
    local hashes, text = line:match("^%s?%s?%s?(#+)%s+(.-)%s*$")
    if not hashes or #hashes > 6 then
        return nil
    end
    return (text:gsub("%s+#+$", ""))
end

return M
