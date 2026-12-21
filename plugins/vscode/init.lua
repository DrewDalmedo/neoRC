-- lua/neo/plugins/vscode/init.lua
-- Colorschemes made from VS Code's own default themes:
--
--   :colorscheme dark_modern   Dark Modern: the Dark+ syntax colours with
--                              the Dark Modern interface
--   :colorscheme dark_2026     Dark 2026, the default in VS Code's source
--                              since it replaced Dark Modern there
--
-- setup() makes the two loadable (<Tab> after :colorscheme lists them)
-- and by itself changes no colours. To start with one, name it in
-- overrides.lua:
--   return { colorscheme = "dark_modern" }
-- They need 'termguicolors', which Neovim turns on by itself in a
-- terminal that can show them.
--
-- How it is put together:
--   palettes/<name>.lua  the theme's colours, copied out of VS Code's
--                        theme files by generate.lua. Data, not written
--                        by hand: run generate.lua again to change one
--   groups.lua           every highlight group, in terms of VS Code's
--                        colour ids and token scopes. One mapping for
--                        both themes
--   runtime/colors/      the files :colorscheme finds, one line each
--   LICENSE-vscode       VS Code's licence (MIT), which the colours are
--                        used under
--
-- What is covered: the editor's own groups, Vim's syntax groups,
-- Treesitter captures, the language server's semantic tokens and
-- references, diagnostics, diffs and Git, the terminal's sixteen colours,
-- and through those the groups this config's plugins link to (Keel, lc,
-- Harbor, the picker).
--
-- M.load(name) is what a colors file calls. M.groups(name) returns the
-- groups without applying them, and M.colors(name) the context groups.lua
-- is given, for a look at any one colour.
local M = {}

M.themes = { "dark_modern", "dark_2026" }

local here = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")

--- "#rrggbb" or "#rrggbbaa" as r, g, b, a (a from 0 to 1).
function M.rgba(hex)
    local r, g, b, a = hex:match("^#(%x%x)(%x%x)(%x%x)(%x?%x?)$")
    assert(r, "not a colour: " .. tostring(hex))
    return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), a ~= "" and tonumber(a, 16) / 255 or 1
end

--- Colour `top` at opacity `alpha` (default: its own) over colour `base`,
--- as "#rrggbb".
function M.mix(top, base, alpha)
    if not top or not base then return nil end
    local r, g, b, a = M.rgba(top)
    local br, bg, bb = M.rgba(base)
    a = alpha or a
    local function channel(over, under)
        return math.floor(over * a + under * (1 - a) + 0.5)
    end
    return ("#%02x%02x%02x"):format(channel(r, br), channel(g, bg), channel(b, bb))
end

function M.palette(name)
    assert(vim.tbl_contains(M.themes, name), "vscode: no theme called " .. tostring(name))
    return dofile(here .. "/palettes/" .. name .. ".lua")
end

--- The context groups.lua is given for the theme `name`.
function M.colors(name)
    local palette = type(name) == "table" and name or M.palette(name)
    local base = palette.ui["editor.background"]
    local c = { palette = palette, mix = M.mix }
    function c.over(id, on)
        local color = palette.ui[id]
        if not color then return nil end
        local under = on and c.ui(on) or base
        return M.mix(color, under)
    end
    function c.ui(id)
        return c.over(id)
    end
    function c.tok(...)
        local found
        for _, scope in ipairs({ ... }) do
            found = palette.syntax[scope]
            if found and found.fg then break end
        end
        return vim.deepcopy(found or {})
    end
    function c.sem(semantic)
        return palette.semantic[semantic]
    end
    -- Colour id `id` drawn as faintly as the opacity id says: VS Code
    -- names an opacity as a see-through black.
    function c.fade(id, opacity)
        local color, by = c.ui(id), palette.ui[opacity]
        if not color or not by then return color end
        return M.mix(color, base, 1 - select(4, M.rgba(by)))
    end
    return c
end

--- Every highlight group of the theme `name`: { [group] = spec }.
function M.groups(name)
    return dofile(here .. "/groups.lua")(M.colors(name))
end

local ANSI = {
    "Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White",
    "BrightBlack", "BrightRed", "BrightGreen", "BrightYellow", "BrightBlue", "BrightMagenta", "BrightCyan", "BrightWhite",
}

--- Applies the theme `name`: what colors/<name>.lua calls.
function M.load(name)
    local palette = M.palette(name)
    vim.cmd("highlight clear")
    if vim.fn.exists("syntax_on") == 1 then vim.cmd("syntax reset") end
    vim.o.background = "dark"
    vim.g.colors_name = name
    for group, spec in pairs(dofile(here .. "/groups.lua")(M.colors(palette))) do
        if type(spec) == "string" then spec = { link = spec } end
        vim.api.nvim_set_hl(0, group, spec)
    end
    for i, ansi in ipairs(ANSI) do
        vim.g["terminal_color_" .. (i - 1)] = palette.ui["terminal.ansi" .. ansi]
    end
end

--- Makes the themes loadable with :colorscheme. Changes no colours,
--- unless a colorscheme is asked for: opts.colorscheme, or without it the
--- `colorscheme` of overrides.lua (any colorscheme's name; false for
--- none whatever overrides.lua says).
function M.setup(opts)
    opts = opts or {}
    local runtime = vim.fs.normalize(here .. "/runtime")
    local known = false
    for _, dir in ipairs(vim.opt.runtimepath:get()) do
        if vim.fs.normalize(dir) == runtime then known = true end
    end
    if not known then vim.opt.runtimepath:append(runtime) end

    local name = opts.colorscheme
    if name == nil then
        local ok, cfg = pcall(require, "neo.overrides")
        name = ok and type(cfg) == "table" and cfg.colorscheme or nil
    end
    if type(name) == "string" and name ~= "" then
        local ok, err = pcall(vim.cmd.colorscheme, name)
        if not ok then
            vim.notify(("neo: colorscheme %s: %s"):format(name, err), vim.log.levels.WARN)
        end
    end
end

return M
