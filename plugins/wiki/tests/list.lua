-- lua/neo/plugins/wiki/tests/list.lua
local list = require("neo.plugins.wiki.list")

local function one(line)
    local out = list.toggle({ line })
    return out[1]
end

return function(t)
    t.eq("an item gets a box", one("- task"), "- [ ] task")
    t.eq("an empty box is checked", one("- [ ] task"), "- [x] task")
    t.eq("a checked box is emptied", one("- [x] task"), "- [ ] task")
    t.eq("a capital X counts as checked", one("- [X] task"), "- [ ] task")
    t.eq("star marker", one("* [ ] task"), "* [x] task")
    t.eq("plus marker", one("+ task"), "+ [ ] task")
    t.eq("numbered with a dot", one("1. [ ] task"), "1. [x] task")
    t.eq("numbered with a parenthesis", one("12) task"), "12) [ ] task")
    t.eq("indent is kept", one("    - [ ] task"), "    - [x] task")
    t.eq("a tab indent is kept", one("\t- [x] task"), "\t- [ ] task")
    t.eq("the marker's spacing is kept", one("-   [ ] task"), "-   [x] task")
    t.eq("an item with nothing in it", one("- "), "- [ ]")
    t.eq("a box with nothing after it", one("- [ ]"), "- [x]")
    t.eq("only the first box toggles", one("- [ ] say [ ] or [x]"), "- [x] say [ ] or [x]")
    t.eq("a link at the start is no box", one("- [a](a.md)"), "- [ ] [a](a.md)")
    t.eq("a box needs a space after it", one("- [x]y"), "- [ ] [x]y")
    t.eq("multibyte text", one("- [ ] café ☕"), "- [x] café ☕")

    for _, line in ipairs({ "plain text", "", "-no space", "**bold** text", "1.5 litres", "---", "* * *",
        "- - -", "# - [ ] heading", "[ ] no marker" }) do
        local out, changed = list.toggle({ line })
        t.eq(("not an item: %q"):format(line), { out[1], changed }, { line, false })
    end

    -- several at once end up alike
    t.eq("none boxed: each gets an empty box",
        list.toggle({ "- a", "- b", "  - c" }), { "- [ ] a", "- [ ] b", "  - [ ] c" })
    t.eq("mixed: all checked",
        list.toggle({ "- [ ] a", "- [x] b", "- c" }), { "- [x] a", "- [x] b", "- [x] c" })
    t.eq("all checked: all emptied",
        list.toggle({ "- [x] a", "* [X] b" }), { "- [ ] a", "* [ ] b" })
    t.eq("all empty: all checked",
        list.toggle({ "- [ ] a", "- [ ] b" }), { "- [x] a", "- [x] b" })
    t.eq("other lines are left alone",
        list.toggle({ "Tasks:", "- [ ] a", "", "text", "- [ ] b" }),
        { "Tasks:", "- [x] a", "", "text", "- [x] b" })
    local _, changed = list.toggle({ "text", "" })
    t.eq("nothing to toggle changes nothing", changed, false)
    _, changed = list.toggle({ "- a" })
    t.eq("a toggle reports the change", changed, true)
end
