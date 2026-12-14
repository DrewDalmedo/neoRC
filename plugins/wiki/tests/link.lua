-- lua/neo/plugins/wiki/tests/link.lua
local link = require("neo.plugins.wiki.link")

local function targets(line)
    local out = {}
    for _, l in ipairs(link.all(line)) do
        out[#out + 1] = l.target
    end
    return out
end

return function(t)
    t.eq("no links", link.all("plain text [not a link] (nor this)"), {})
    t.eq("one link", link.all("see [the page](page.md) now"),
        { { first = 5, last = 23, text = "the page", target = "page.md", target_first = 16, target_last = 22 } })
    local function span(line)
        local l = link.all(line)[1]
        return line:sub(l.target_first, l.target_last)
    end
    t.eq("a target's span", span("x [a](b/c.md#d) y"), "b/c.md#d")
    t.eq("a target's span keeps its angle brackets", span("[a](<b c.md>)"), "<b c.md>")
    t.eq("a target's span leaves the title out", span('[a]( b.md "T" )'), "b.md")
    t.eq("an empty target's span", span("[a]()"), "")
    t.eq("several links", targets("[a](a.md) and [b](b.md), [c](c.md)"), { "a.md", "b.md", "c.md" })
    t.eq("parentheses balance", targets("[a](a_(b).md) x"), { "a_(b).md" })
    t.eq("angle brackets hold spaces", targets("[a](<my page (1).md>)"), { "my page (1).md" })
    t.eq("a title is left out", targets('[a](a.md "A title") [b](b.md \'t\')'), { "a.md", "b.md" })
    t.eq("brackets nest in the text", link.all("[a [b] c](x.md)")[1].text, "a [b] c")
    t.eq("an image in a link", targets("[![alt](img.png)](page.md)"), { "page.md" })
    t.eq("an escaped bracket isn't a link", targets("\\[a](a.md) [b](b.md)"), { "b.md" })
    t.eq("an unclosed target isn't a link", targets("[a](a.md and [b](b.md)"), { "b.md" })
    t.eq("an empty target", targets("[a]()"), { "" })
    t.eq("a reference link isn't one", targets("[a][ref] [[wiki]]"), {})

    -- the link the cursor is on, by byte column from 0
    local line = "é [text](p.md) z"
    local first = line:find("[", 1, true)
    t.eq("before the link", link.at(line, first - 2), nil)
    t.eq("on the bracket", link.at(line, first - 1).target, "p.md")
    t.eq("on the text", link.at(line, first + 2).target, "p.md")
    t.eq("on the target", link.at(line, first + 9).target, "p.md")
    t.eq("on the closing parenthesis", link.at(line, line:find(")", 1, true) - 1).target, "p.md")
    t.eq("after the link", link.at(line, line:find(")", 1, true)), nil)
    t.eq("the second of two", link.at("[a](a.md) [b](b.md)", 12).target, "b.md")

    t.eq("parse a page", link.parse("page.md"), { path = "page.md" })
    t.eq("parse an anchor", link.parse("page.md#some-heading"), { path = "page.md", anchor = "some-heading" })
    t.eq("parse an anchor alone", link.parse("#top"), { path = "", anchor = "top" })
    t.eq("parse decodes", link.parse("my%20page%20%281%29.md"), { path = "my page (1).md" })
    t.eq("parse a url", link.parse("https://example.com/a#b"), { url = "https://example.com/a#b" })
    t.eq("parse mailto", link.parse("mailto:me@example.com"), { url = "mailto:me@example.com" })
    t.eq("a drive letter is no scheme", link.parse("C:/notes/a.md"), { path = "C:/notes/a.md" })

    t.eq("encode a plain path", link.encode("projects/Code/neo/index.md"), "projects/Code/neo/index.md")
    t.eq("encode what would end a target", link.encode("my page (1)#2 100%.md"),
        "my%20page%20%281%29%232%20100%25.md")
    t.eq("encode and parse agree", link.parse(link.encode("a b (c) <d> #e %f.md")).path, "a b (c) <d> #e %f.md")
    t.eq("make", link.make("My page", "My page.md"), "[My page](My%20page.md)")
    t.eq("a made link is found again", link.all(link.make("x", "a (b) c.md"))[1].target, "a%20%28b%29%20c.md")

    t.eq("heading", link.heading("## Some Heading"), "Some Heading")
    t.eq("heading with closing hashes", link.heading("# Title ##"), "Title")
    t.eq("indented heading", link.heading("  # Title"), "Title")
    t.eq("no space is no heading", link.heading("#tag"), nil)
    t.eq("seven hashes is no heading", link.heading("####### deep"), nil)
    t.eq("text is no heading", link.heading("not # a heading"), nil)
    t.eq("anchor", link.anchor("Some Heading"), "some-heading")
    t.eq("anchor drops punctuation", link.anchor("What's new? (v2.0)"), "whats-new-v20")
    t.eq("anchor keeps hyphens and underscores", link.anchor("a-b_c d"), "a-b_c-d")
end
