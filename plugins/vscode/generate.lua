-- lua/neo/plugins/vscode/generate.lua
-- Writes palettes/*.lua from VS Code's own theme files, so no colour in
-- them is typed by hand. Not needed to use the colorschemes: run it to
-- pick up a change in VS Code's themes, or after groups.lua asks for a
-- colour id or scope it didn't before.
--
--   nvim -l plugins/vscode/generate.lua <dir> [commit]
--
-- <dir> holds these files of github.com/microsoft/vscode, from
-- extensions/theme-defaults/themes/: dark_vs.json, dark_plus.json,
-- dark_modern.json and 2026-dark.json. [commit] is the commit they were
-- taken at, written into the palettes' headers.
--
-- A palette holds exactly what groups.lua asks for, found by running it
-- with a context that writes each request down:
--   ui        colour ids. From the theme, or the theme it includes, or
--             else VS Code's built-in default for dark themes (DEFAULTS
--             below, copied from its source: a theme file only lists what
--             it changes). As VS Code has them, see-through ones too
--   none      colour ids neither sets, so a typo isn't taken for one
--   syntax    scopes, each resolved against the theme's tokenColors the
--             way TextMate themes are: the rule with the longest matching
--             prefix wins, a later one on a tie, and what it leaves unset
--             comes from the next longest
--   semantic  the theme's semanticTokenColors
local here = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")

local M = {}

M.THEMES = {
    dark_modern = { file = "dark_modern.json", label = "Dark Modern" },
    dark_2026 = { file = "2026-dark.json", label = "Dark 2026" },
}

-- VS Code's defaults for dark themes, for the ids its theme files leave
-- alone. A value is a colour, "@id" for another id's colour, { "@id", f }
-- for that colour with its opacity multiplied by f (VS Code's
-- transparent()), or { any = { ids } } for the first of them that is set
-- (its oneOf()). From src/vs/platform/theme/common/colors/*.ts,
-- src/vs/editor/common/core/editorColorRegistry.ts,
-- src/vs/workbench/contrib/terminal/common/terminalColorRegistry.ts,
-- src/vs/workbench/common/theme.ts and extensions/git/package.json.
M.DEFAULTS = {
    ["foreground"] = "#CCCCCC",
    ["disabledForeground"] = "#CCCCCC80",
    ["errorForeground"] = "#F48771",
    ["descriptionForeground"] = { "@foreground", 0.7 },
    ["icon.foreground"] = "#C5C5C5",
    ["textLink.foreground"] = "#3794FF",
    ["badge.background"] = "#4D4D4D",
    ["scrollbarSlider.background"] = "#79797966",
    ["breadcrumb.foreground"] = { "@foreground", 0.8 },

    ["editor.selectionBackground"] = "#264F78",
    ["editor.inactiveSelectionBackground"] = { "@editor.selectionBackground", 0.5 },
    ["editor.lineHighlightBorder"] = "#282828",
    ["editor.findMatchHighlightBackground"] = "#EA5C0055",
    ["editor.foldBackground"] = { "@editor.selectionBackground", 0.3 },
    ["editor.wordHighlightBackground"] = "#575757B8",
    ["editor.wordHighlightStrongBackground"] = "#004972B8",
    ["editor.snippetTabstopHighlightBackground"] = "#7C7C7C4D",
    ["editorCursor.foreground"] = "#AEAFAD",
    ["editorWhitespace.foreground"] = "#E3E4E229",
    ["editorBracketMatch.background"] = "#0064001A",
    ["editorBracketMatch.border"] = "#888888",
    ["editorGutter.background"] = "@editor.background",
    ["editorGutter.foldingControlForeground"] = "@icon.foreground",
    ["editorGutter.addedBackground"] = "#487E02",
    ["editorGutter.modifiedBackground"] = "#1B81A8",
    ["editorGutter.deletedBackground"] = "@editorError.foreground",
    ["editorCodeLens.foreground"] = "#999999",
    ["editorInlayHint.foreground"] = "#969696",
    ["editorInlayHint.background"] = { "@badge.background", 0.1 },
    ["editorGhostText.foreground"] = "#FFFFFF56",
    ["editorUnnecessaryCode.opacity"] = "#000000AA",
    ["editorError.foreground"] = "#F14C4C",
    ["editorWarning.foreground"] = "#CCA700",
    ["editorInfo.foreground"] = "#59A4F9",
    ["editorHint.foreground"] = "#EEEEEEB3",

    ["editorWidget.foreground"] = "@foreground",
    ["editorWidget.border"] = { "@editorWidget.foreground", 0.2 },
    ["editorSuggestWidget.background"] = "@editorWidget.background",
    ["editorSuggestWidget.foreground"] = "@editor.foreground",
    ["editorSuggestWidget.selectedBackground"] = "@quickInputList.focusBackground",
    ["editorSuggestWidget.selectedForeground"] = "@quickInputList.focusForeground",
    ["editorSuggestWidget.highlightForeground"] = "@list.highlightForeground",
    ["editorSuggestWidget.focusHighlightForeground"] = "@list.focusHighlightForeground",
    ["quickInputList.focusBackground"] = "@list.activeSelectionBackground",
    ["quickInputList.focusForeground"] = "@list.activeSelectionForeground",
    ["list.activeSelectionBackground"] = "#04395E",
    ["list.activeSelectionForeground"] = "#FFFFFF",
    ["list.inactiveSelectionBackground"] = "#37373D",
    ["list.highlightForeground"] = "#2AAAFF",
    ["list.focusHighlightForeground"] = "@list.highlightForeground",

    ["diffEditor.insertedTextBackground"] = "#9CCC2C33",
    ["diffEditor.removedTextBackground"] = "#FF000033",
    -- (new Color(new RGBA(155, 185, 85, .2)) and RGBA(255, 0, 0, .2))
    ["diffEditor.insertedLineBackground"] = "#9BB95533",
    ["diffEditor.removedLineBackground"] = "#FF000033",

    ["statusBar.foreground"] = "#FFFFFF",
    ["tab.activeBackground"] = "@editor.background",
    ["editorGroupHeader.tabsBackground"] = "#252526",

    ["gitDecoration.addedResourceForeground"] = "#81B88B",
    ["gitDecoration.modifiedResourceForeground"] = "#E2C08D",
    ["gitDecoration.untrackedResourceForeground"] = "#73C991",
    ["gitDecoration.conflictingResourceForeground"] = "#E4676B",

    ["terminal.ansiBlack"] = "#000000",
    ["terminal.ansiRed"] = "#CD3131",
    ["terminal.ansiGreen"] = "#0DBC79",
    ["terminal.ansiYellow"] = "#E5E510",
    ["terminal.ansiBlue"] = "#2472C8",
    ["terminal.ansiMagenta"] = "#BC3FBC",
    ["terminal.ansiCyan"] = "#11A8CD",
    ["terminal.ansiWhite"] = "#E5E5E5",
    ["terminal.ansiBrightBlack"] = "#666666",
    ["terminal.ansiBrightRed"] = "#F14C4C",
    ["terminal.ansiBrightGreen"] = "#23D18B",
    ["terminal.ansiBrightYellow"] = "#F5F543",
    ["terminal.ansiBrightBlue"] = "#3B8EEA",
    ["terminal.ansiBrightMagenta"] = "#D670D6",
    ["terminal.ansiBrightCyan"] = "#29B8DB",
    ["terminal.ansiBrightWhite"] = "#E5E5E5",
}

--- VS Code's theme files are JSON with comments and trailing commas.
function M.jsonc(text)
    local out, i, n = {}, 1, #text
    while i <= n do
        local ch = text:sub(i, i)
        if ch == '"' then
            local j = i + 1
            while j <= n and text:sub(j, j) ~= '"' do
                j = j + (text:sub(j, j) == "\\" and 2 or 1)
            end
            out[#out + 1] = text:sub(i, j)
            i = j + 1
        elseif text:sub(i, i + 1) == "//" then
            i = (text:find("\n", i, true) or n + 1)
        elseif text:sub(i, i + 1) == "/*" then
            i = (select(2, text:find("*/", i, true)) or n) + 1
        else
            out[#out + 1] = ch
            i = i + 1
        end
    end
    local clean = table.concat(out):gsub(",(%s*[}%]])", "%1")
    return vim.json.decode(clean)
end

--- "#rgb", "#rgba", "#rrggbb" or "#rrggbbaa" as lower-case "#rrggbb"
--- or "#rrggbbaa".
function M.hex(color)
    local digits = color:match("^#(%x+)$")
    assert(digits and (#digits == 3 or #digits == 4 or #digits == 6 or #digits == 8), "not a colour: " .. tostring(color))
    if #digits <= 4 then digits = digits:gsub("%x", "%0%0") end
    return "#" .. digits:lower()
end

--- The theme in `file` of `dir` and every theme it includes, the theme
--- itself last: { colors, tokenColors, semanticTokenColors } each.
function M.chain(dir, file)
    local list = {}
    while file do
        local handle = assert(io.open(dir .. "/" .. file, "r"), "can't read " .. dir .. "/" .. file)
        local theme = M.jsonc(handle:read("*a"))
        handle:close()
        table.insert(list, 1, theme)
        file = theme.include and theme.include:match("[^/\\]+$")
    end
    return list
end

--- The colour of id in the themes of `chain`, else by VS Code's defaults.
function M.color(chain, id, seen)
    seen = seen or {}
    assert(not seen[id], "colour ids that refer to each other: " .. id)
    seen[id] = true
    for i = #chain, 1, -1 do
        local value = (chain[i].colors or {})[id]
        if value then return M.hex(value) end
    end
    local default = M.DEFAULTS[id]
    if type(default) == "string" then
        if default:sub(1, 1) == "@" then return M.color(chain, default:sub(2), seen) end
        return M.hex(default)
    elseif type(default) == "table" and default.any then
        for _, other in ipairs(default.any) do
            local found = M.color(chain, other, vim.deepcopy(seen))
            if found then return found end
        end
    elseif type(default) == "table" then
        local found = M.color(chain, default[1]:sub(2), seen)
        if not found then return nil end
        local alpha = #found == 9 and tonumber(found:sub(8, 9), 16) / 255 or 1
        return ("%s%02x"):format(found:sub(1, 7), math.floor(alpha * default[2] * 255 + 0.5))
    end
    return nil
end

--- The style of `scope` by the tokenColors of `chain`.
function M.token(chain, scope)
    local matches, order = {}, 0
    for _, theme in ipairs(chain) do
        for _, rule in ipairs(theme.tokenColors or {}) do
            order = order + 1
            local selectors = rule.scope or {}
            if type(selectors) == "string" then selectors = vim.split(selectors, ",") end
            local best
            for _, selector in ipairs(selectors) do
                selector = vim.trim(selector)
                -- (a selector with a space wants a scope inside another,
                -- which a highlight group can't say: left out)
                if not selector:find("%s") and (scope == selector or scope:sub(1, #selector + 1) == selector .. ".") then
                    best = math.max(best or 0, #selector)
                end
            end
            if best then matches[#matches + 1] = { length = best, order = order, settings = rule.settings or {} } end
        end
    end
    table.sort(matches, function(a, b)
        if a.length ~= b.length then return a.length < b.length end
        return a.order < b.order
    end)
    local style = {}
    for _, match in ipairs(matches) do
        if match.settings.foreground then style.fg = M.hex(match.settings.foreground) end
        if match.settings.fontStyle then
            style.bold, style.italic, style.underline, style.strikethrough = nil, nil, nil, nil
            for word in match.settings.fontStyle:gmatch("%a+") do
                if word == "bold" or word == "italic" or word == "underline" or word == "strikethrough" then style[word] = true end
            end
        end
    end
    return style
end

--- What groups.lua asks a context for: { ui = { ids }, syntax = { scopes },
--- semantic = { names } }, each sorted.
function M.wanted()
    local wanted = { ui = {}, syntax = {}, semantic = {} }
    local c = { mix = function() end }
    function c.ui(id) wanted.ui[id] = true end
    function c.over(id, on)
        wanted.ui[id] = true
        if on then wanted.ui[on] = true end
    end
    function c.fade(id, opacity) wanted.ui[id], wanted.ui[opacity] = true, true end
    function c.tok(...)
        for _, scope in ipairs({ ... }) do wanted.syntax[scope] = true end
        return {}
    end
    function c.sem(name) wanted.semantic[name] = true end
    dofile(here .. "/groups.lua")(c)
    for i = 0, 15 do
        local names = { "Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White" }
        wanted.ui["terminal.ansi" .. (i >= 8 and "Bright" or "") .. names[i % 8 + 1]] = true
    end
    wanted.ui["editor.background"] = true
    for kind, set in pairs(wanted) do
        local list = vim.tbl_keys(set)
        table.sort(list)
        wanted[kind] = list
    end
    return wanted
end

--- The palette of the theme in `file` of `dir`, as a table.
function M.palette(dir, file)
    local chain, wanted = M.chain(dir, file), M.wanted()
    local palette = { ui = {}, none = {}, syntax = {}, semantic = {} }
    for _, id in ipairs(wanted.ui) do
        local color = M.color(chain, id)
        if color then palette.ui[id] = color else palette.none[id] = true end
    end
    for _, scope in ipairs(wanted.syntax) do
        palette.syntax[scope] = M.token(chain, scope)
    end
    for _, name in ipairs(wanted.semantic) do
        for _, theme in ipairs(chain) do
            local value = (theme.semanticTokenColors or {})[name]
            if type(value) == "table" then value = value.foreground end
            if value then palette.semantic[name] = M.hex(value) end
        end
    end
    return palette
end

--- A palette as the text of its file.
function M.render(name, label, palette, commit)
    local lines = {
        ("-- lua/neo/plugins/vscode/palettes/%s.lua"):format(name),
        ("-- VS Code's %s theme, as much of it as groups.lua uses."):format(label),
        "-- Written by generate.lua: change that or groups.lua and run it again,",
        "-- not this file. The colours are VS Code's (github.com/microsoft/vscode,",
        ("-- %s), used under its MIT licence: see"):format(commit and ("at commit " .. commit) or "commit not noted"),
        "-- LICENSE-vscode.",
        "return {",
        ("    label = %q,"):format(label),
    }
    local function section(key, entries, value)
        lines[#lines + 1] = ("    %s = {"):format(key)
        local ids = vim.tbl_keys(entries)
        table.sort(ids)
        for _, id in ipairs(ids) do
            lines[#lines + 1] = ("        [%q] = %s,"):format(id, value(entries[id]))
        end
        lines[#lines + 1] = "    },"
    end
    section("ui", palette.ui, function(color) return ("%q"):format(color) end)
    section("none", palette.none, function() return "true" end)
    section("syntax", palette.syntax, function(style)
        local parts = {}
        if style.fg then parts[#parts + 1] = ("fg = %q"):format(style.fg) end
        for _, flag in ipairs({ "bold", "italic", "underline", "strikethrough" }) do
            if style[flag] then parts[#parts + 1] = flag .. " = true" end
        end
        return #parts > 0 and ("{ " .. table.concat(parts, ", ") .. " }") or "{}"
    end)
    section("semantic", palette.semantic, function(color) return ("%q"):format(color) end)
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

-- Run as a script (nvim -l generate.lua <dir> [commit]), not loaded by a
-- test: write every palette.
if arg and arg[0] and arg[0]:match("generate%.lua$") then
    local dir, commit = arg[1], arg[2]
    assert(dir, "usage: nvim -l generate.lua <dir of VS Code's theme files> [commit]")
    local names = vim.tbl_keys(M.THEMES)
    table.sort(names)
    for _, name in ipairs(names) do
        local theme = M.THEMES[name]
        local path = here .. "/palettes/" .. name .. ".lua"
        local file = assert(io.open(path, "wb"))
        file:write(M.render(name, theme.label, M.palette(dir, theme.file), commit))
        file:close()
        print("wrote " .. path)
    end
end

return M
