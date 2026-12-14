-- lua/neo/plugins/wiki/list.lua
-- Checkboxes on list items, as text: GitHub's task lists, so they show as
-- boxes anywhere markdown is rendered.
--
--   - [ ] to do        - [x] done        - an item without a box
--
-- A list item is a line starting (after any indent) with -, *, + or a
-- number followed by . or ), then a space. Nothing here touches a buffer.

local M = {}

-- line as a list item: { prefix, state, rest }, where prefix runs through
-- the marker's space, state is "open", "done" or nil for no box, and rest
-- is what follows the box (or the marker). nil when it isn't an item.
local function parse(line)
    -- (a thematic break, "* * *" or "- - -", would pass for an item)
    local rule = line:match("^%s*([-*_])[%s%-*_]*$")
    if rule then
        local marks = select(2, line:gsub("%" .. rule, ""))
        if marks >= 3 and not line:find("[^%s%" .. rule .. "]") then
            return nil
        end
    end
    local indent, body = line:match("^(%s*)(.*)$")
    local marker = body:match("^[-*+]") or body:match("^%d+[.)]")
    if not marker then return nil end
    local gap, text = body:sub(#marker + 1):match("^(%s+)(.*)$")
    if not gap then return nil end
    local item = { prefix = indent .. marker .. gap, rest = text }
    local box, tail = text:match("^%[([ xX])%](.*)$")
    if box and (tail == "" or tail:match("^%s")) then
        item.state = box == " " and "open" or "done"
        item.rest = tail
    end
    return item
end

local function build(item, state)
    local box = state == "done" and "[x]" or "[ ]"
    if item.state then
        return item.prefix .. box .. item.rest
    end
    return item.prefix .. box .. (item.rest ~= "" and " " .. item.rest or "")
end

--- lines with their list items' checkboxes toggled, and whether anything
--- changed. One item: no box gets an empty one, an empty one is checked,
--- a checked one is emptied. Several: when none has a box, each gets an
--- empty one; otherwise they all end up checked, or all empty when every
--- one of them was checked already. Lines that aren't list items stay as
--- they are.
function M.toggle(lines)
    local items, boxed, done = {}, 0, 0
    local count = 0
    for i, line in ipairs(lines) do
        local item = parse(line)
        if item then
            items[i] = item
            count = count + 1
            if item.state then boxed = boxed + 1 end
            if item.state == "done" then done = done + 1 end
        end
    end
    if count == 0 then
        return lines, false
    end
    local state
    if boxed == 0 then
        state = "open"
    elseif done == count then
        state = "open"
    else
        state = "done"
    end
    local out, changed = {}, false
    for i, line in ipairs(lines) do
        out[i] = items[i] and build(items[i], state) or line
        changed = changed or out[i] ~= line
    end
    return out, changed
end

return M
