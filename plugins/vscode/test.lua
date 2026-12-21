-- lua/neo/plugins/vscode/test.lua
-- Run from anywhere: nvim -l path/to/plugins/vscode/test.lua
-- Standalone: neo.* requires resolve relative to this file. Needs no
-- network and no VS Code: the generator is run on small themes written
-- here.
local here = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local root = vim.fn.fnamemodify(here .. "/../..", ":p")

table.insert(package.loaders or package.searchers, 2, function(name)
    local rel = name:match("^neo%.(.+)$")
    if not rel then return end
    local base = root .. "/" .. rel:gsub("%.", "/")
    for _, cand in ipairs({ base .. ".lua", base .. "/init.lua" }) do
        local f = io.open(cand, "r")
        if f then
            f:close()
            return function() return dofile(cand) end
        end
    end
end)

local passed, failed = 0, 0
local function eq(desc, got, want)
    if vim.deep_equal(got, want) then
        passed = passed + 1
        print("ok   " .. desc)
    else
        failed = failed + 1
        print(("FAIL %s: got=%s want=%s"):format(desc, vim.inspect(got), vim.inspect(want)))
    end
end
local function ok(desc, cond) eq(desc, cond and true or false, true) end

local vscode = require("neo.plugins.vscode")
local generate = dofile(here .. "/generate.lua")

local function hl(name, follow)
    return vim.api.nvim_get_hl(0, { name = name, link = not follow })
end
local function hex(n) return n and ("#%06x"):format(n) end

-- colour arithmetic ---------------------------------------------------------
eq("rgba reads six digits", { vscode.rgba("#ff8000") }, { 255, 128, 0, 1 })
eq("rgba reads an opacity", { vscode.rgba("#00000080") }, { 0, 0, 0, 128 / 255 })
eq("mix: an opaque colour stays", vscode.mix("#102030", "#ffffff"), "#102030")
eq("mix: its own opacity", vscode.mix("#ffffff80", "#000000"), "#808080")
eq("mix: a given opacity", vscode.mix("#ff0000", "#0000ff", 0.5), "#800080")
eq("mix: nothing over something is nothing", vscode.mix(nil, "#000000"), nil)

-- the generator, on themes written here -----------------------------------------
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function write(name, text)
    local file = assert(io.open(dir .. "/" .. name, "wb"))
    file:write(text)
    file:close()
end
write("base.json", [[
{
    // a comment, and "//" inside a string below
    "colors": {
        "editor.background": "#101010",
        "editor.foreground": "#EEE",
        "foreground": "#aabbcc", /* a block comment */
    },
    "tokenColors": [
        { "scope": ["comment", "string"], "settings": { "foreground": "#00FF00" } },
        { "scope": "keyword, storage", "settings": { "foreground": "#0000ff", "fontStyle": "bold" } },
        { "scope": "keyword.control", "settings": { "foreground": "#ff00ff" } },
        { "scope": "source.js keyword.control", "settings": { "foreground": "#999999" } },
        { "scope": "markup.italic", "settings": { "fontStyle": "italic underline" } },
        { "name": "http://not.a/comment", "scope": "keyword.controlled", "settings": { "foreground": "#123456" } },
    ],
    "semanticTokenColors": { "newOperator": "#C586C0", "stringLiteral": { "foreground": "#111111" } },
}
]])
write("child.json", [[
{
    "include": "./base.json",
    "colors": { "editor.foreground": "#dddddd" },
    "tokenColors": [
        { "scope": "comment", "settings": { "foreground": "#777777", "fontStyle": "italic" } },
        { "scope": "keyword", "settings": { "fontStyle": "" } }
    ]
}
]])
local parsed = generate.jsonc('{ "a": "x // y", /* b */ "c": [1, 2,], } // end')
eq("jsonc: comments and trailing commas go, strings stay", parsed, { a = "x // y", c = { 1, 2 } })

local chain = generate.chain(dir, "child.json")
eq("chain: the included theme comes first", #chain, 2)
eq("colour: the theme's own wins", generate.color(chain, "editor.foreground"), "#dddddd")
eq("colour: else the included theme's", generate.color(chain, "editor.background"), "#101010")
eq("colour: else VS Code's default", generate.color(chain, "editorError.foreground"), "#f14c4c")
eq("colour: a default that names another id", generate.color(chain, "editorWidget.foreground"), "#aabbcc")
eq("colour: a default that thins another", generate.color(chain, "editorWidget.border"), "#aabbcc33")
eq("colour: a thinned see-through colour", generate.color(chain, "editor.foldBackground"), "#264f784d")
eq("colour: neither sets it", generate.color(chain, "editor.lineHighlightBackground"), nil)
eq("hex: three digits", generate.hex("#EEE"), "#eeeeee")
eq("hex: four digits", generate.hex("#abcd"), "#aabbccdd")
ok("hex: refuses what is no colour", not pcall(generate.hex, "red"))

eq("token: a later theme's rule wins", generate.token(chain, "comment"), { fg = "#777777", italic = true })
eq("token: a rule of the included theme", generate.token(chain, "string.quoted"), { fg = "#00ff00" })
eq("token: an empty fontStyle clears", generate.token(chain, "keyword"), { fg = "#0000ff" })
eq("token: the longer prefix wins, the rest is kept", generate.token(chain, "keyword.control.flow"), { fg = "#ff00ff" })
eq("token: a prefix ends at a dot", generate.token(chain, "keyword.controlled"), { fg = "#123456" })
eq("token: several font styles", generate.token(chain, "markup.italic"), { italic = true, underline = true })
eq("token: no rule", generate.token(chain, "variable"), {})
eq("token: a comma list as one string", generate.token(chain, "storage.type"), { fg = "#0000ff", bold = true })

local made = generate.palette(dir, "child.json")
eq("palette: semantic colours, either form", made.semantic, { newOperator = "#c586c0", stringLiteral = "#111111" })
eq("palette: an unset id is noted", made.none["editor.lineHighlightBackground"], true)
local text = generate.render("child", "Child", made, "abc123")
local loaded = assert(loadstring(text))()
eq("render: the file reads back as the palette", { loaded.ui, loaded.none, loaded.syntax, loaded.semantic },
    { made.ui, made.none, made.syntax, made.semantic })
eq("render: the same text each time", generate.render("child", "Child", generate.palette(dir, "child.json"), "abc123"), text)
ok("render: names the commit", text:find("abc123", 1, true))

-- the palettes in the repository ------------------------------------------------
local wanted = generate.wanted()
ok("groups.lua asks for colours", #wanted.ui > 50 and #wanted.syntax > 50)
for _, name in ipairs(vscode.themes) do
    local palette = vscode.palette(name)
    local bad = {}
    for id, color in pairs(palette.ui) do
        if not (color:match("^#%x%x%x%x%x%x$") or color:match("^#%x%x%x%x%x%x%x%x$")) or color ~= color:lower() then
            bad[#bad + 1] = id
        end
    end
    for scope, style in pairs(palette.syntax) do
        if style.fg and not style.fg:match("^#%x%x%x%x%x%x$") then bad[#bad + 1] = scope end
    end
    eq(name .. ": every colour is a colour", bad, {})
    -- Run generate.lua again after groups.lua asks for something new.
    local missing = {}
    for _, id in ipairs(wanted.ui) do
        if not palette.ui[id] and not palette.none[id] then missing[#missing + 1] = id end
    end
    for _, scope in ipairs(wanted.syntax) do
        if not palette.syntax[scope] then missing[#missing + 1] = scope end
    end
    eq(name .. ": the palette has all groups.lua asks for", missing, {})

    local groups = vscode.groups(name)
    local broken = {}
    for group, spec in pairs(groups) do
        if type(spec) == "table" then
            for key, value in pairs(spec) do
                if (key == "fg" or key == "bg" or key == "sp") and not value:match("^#%x%x%x%x%x%x$") then
                    broken[#broken + 1] = group
                end
            end
        elseif type(spec) ~= "string" then
            broken[#broken + 1] = group
        end
    end
    eq(name .. ": every group is a link or opaque colours", broken, {})
end

-- VS Code's values, to catch a palette made from the wrong files.
local modern, y2026 = vscode.palette("dark_modern"), vscode.palette("dark_2026")
eq("Dark Modern: background", modern.ui["editor.background"], "#1f1f1f")
eq("Dark Modern: text", modern.ui["editor.foreground"], "#cccccc")
eq("Dark Modern: comments are Dark+'s", modern.syntax["comment"].fg, "#6a9955")
eq("Dark Modern: functions are Dark+'s", modern.syntax["entity.name.function"].fg, "#dcdcaa")
eq("Dark Modern: control keywords are Dark+'s", modern.syntax["keyword.control"].fg, "#c586c0")
eq("Dark 2026: background", y2026.ui["editor.background"], "#121314")
eq("Dark 2026: text", y2026.ui["editor.foreground"], "#bbbebf")

-- :colorscheme --------------------------------------------------------------------
vim.o.termguicolors = true
local before = vim.g.colors_name
local rtp = vim.o.runtimepath
ok("before setup, :colorscheme doesn't know them", not pcall(vim.cmd.colorscheme, "dark_modern"))
vscode.setup({ colorscheme = false })
eq("setup leaves the colorscheme alone", vim.g.colors_name, before)
ok("setup adds one runtime directory", vim.o.runtimepath ~= rtp)
local once = vim.o.runtimepath
vscode.setup({ colorscheme = false })
eq("a second setup adds nothing", vim.o.runtimepath, once)
local listed = vim.fn.getcompletion("dark_", "color")
ok(":colorscheme completes both", vim.tbl_contains(listed, "dark_modern") and vim.tbl_contains(listed, "dark_2026"))

-- Links another plugin of this config makes, the way Keel and lc do.
vim.api.nvim_set_hl(0, "KeelAdd", { link = "DiffAdd", default = true })
local seen
vim.api.nvim_create_autocmd("ColorScheme", { callback = function(args) seen = args.match end })

for _, name in ipairs(vscode.themes) do
    local palette = vscode.palette(name)
    ok(name .. ": :colorscheme loads it", pcall(vim.cmd.colorscheme, name))
    eq(name .. ": g:colors_name", vim.g.colors_name, name)
    eq(name .. ": ColorScheme fires", seen, name)
    eq(name .. ": background is dark", vim.o.background, "dark")
    eq(name .. ": Normal is the editor's colours", { hex(hl("Normal").fg), hex(hl("Normal").bg) },
        { palette.ui["editor.foreground"], palette.ui["editor.background"] })
    eq(name .. ": comments", hex(hl("Comment", true).fg), palette.syntax["comment"].fg)
    eq(name .. ": a Treesitter capture", hex(hl("@keyword.conditional", true).fg), palette.syntax["keyword.control"].fg)
    eq(name .. ": a semantic token", hex(hl("@lsp.type.enumMember", true).fg), palette.syntax["variable.other.enummember"].fg)
    eq(name .. ": errors", hex(hl("DiagnosticError").fg), palette.ui["editorError.foreground"])
    ok(name .. ": error underline is a curl in that colour",
        hl("DiagnosticUnderlineError").undercurl and hex(hl("DiagnosticUnderlineError").sp) == palette.ui["editorError.foreground"])
    eq(name .. ": added sign", hex(hl("Added", true).fg), palette.ui["editorGutter.addedBackground"])
    ok(name .. ": a diff's added lines are tinted", hl("DiffAdd").bg and hl("DiffAdd").bg ~= hl("Normal").bg)
    eq(name .. ": terminal red", vim.g.terminal_color_1, palette.ui["terminal.ansiRed"])
    eq(name .. ": terminal bright white", vim.g.terminal_color_15, palette.ui["terminal.ansiBrightWhite"])
    eq(name .. ": a plugin's default link survives", hl("KeelAdd").link, "DiffAdd")

    -- Every link ends at a group that has something to show.
    local dangling = {}
    for group, spec in pairs(vscode.groups(name)) do
        if type(spec) == "string" and vim.tbl_isempty(hl(group, true)) then dangling[#dangling + 1] = group .. " -> " .. spec end
    end
    table.sort(dangling)
    eq(name .. ": no link leads nowhere", dangling, {})
end

vim.cmd.colorscheme("default")
ok("another colorscheme takes over again", vim.g.colors_name ~= "dark_2026")

-- The colorscheme overrides.lua names (given here as setup is given it).
vscode.setup({ colorscheme = "dark_modern" })
eq("setup applies a colorscheme it is given", vim.g.colors_name, "dark_modern")
local warned
local notify = vim.notify
vim.notify = function(msg) warned = msg end
ok("an unknown colorscheme doesn't stop startup", pcall(vscode.setup, { colorscheme = "no_such_scheme" }))
vim.notify = notify
ok("and is reported", warned and warned:find("no_such_scheme", 1, true))
eq("and the colours stay", vim.g.colors_name, "dark_modern")
ok("an unknown theme is refused", not pcall(vscode.load, "light_modern"))

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
