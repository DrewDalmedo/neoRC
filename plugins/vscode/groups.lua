-- lua/neo/plugins/vscode/groups.lua
-- Neovim's highlight groups in terms of a VS Code theme: each group is
-- built from the theme's own colour ids ("editor.background") and from the
-- TextMate scopes its token colours are written for ("keyword.control"),
-- so one mapping serves every palette in palettes/.
--
-- The function below gets a context c and returns { [group] = spec }, a
-- spec being nvim_set_hl()'s table, or a string to link to that group.
--   c.ui(id)        the colour id, as "#rrggbb". VS Code colours can be
--                   see-through; one that is comes back already laid over
--                   the editor's background. nil when the theme has none
--   c.over(id, on)  the same, laid over the colour id `on` instead
--   c.tok(scope, ...) the token colour of a scope: { fg, bold, italic, ... }.
--                   Given several, the first scope the theme colours
--   c.sem(name)     a semanticTokenColors entry of the theme, or nil
--   c.mix(a, b, t)  colour a at opacity t over colour b
-- generate.lua calls this with a context that only writes down what was
-- asked for, which is how it knows what to copy out of VS Code's files:
-- there every call returns nil or {}, so nothing here may index a result.
return function(c)
    local ui, over, tok = c.ui, c.over, c.tok
    local g = {}

    local function fg(color)
        return color and { fg = color } or {}
    end
    -- A token's colour with more attributes on top.
    local function with(scope, extra)
        return vim.tbl_extend("force", tok(scope), extra)
    end

    -- The editor ----------------------------------------------------------
    local bg = ui("editor.background")
    g.Normal = { fg = ui("editor.foreground"), bg = bg }
    g.NormalNC = "Normal"
    g.MsgArea = "Normal"
    g.Cursor = { fg = bg, bg = ui("editorCursor.foreground") }
    g.lCursor = "Cursor"
    g.CursorIM = "Cursor"
    g.TermCursor = "Cursor"
    -- VS Code outlines the cursor's line; a terminal cell can only be
    -- filled, so the outline's colour is the fill when no fill is set.
    g.CursorLine = { bg = ui("editor.lineHighlightBackground") or ui("editor.lineHighlightBorder") }
    g.CursorColumn = "CursorLine"
    g.ColorColumn = "CursorLine"
    g.LineNr = { fg = ui("editorLineNumber.foreground"), bg = ui("editorGutter.background") }
    g.LineNrAbove = "LineNr"
    g.LineNrBelow = "LineNr"
    g.CursorLineNr = { fg = ui("editorLineNumber.activeForeground"), bg = ui("editorGutter.background") }
    g.SignColumn = { bg = ui("editorGutter.background") }
    g.CursorLineSign = "SignColumn"
    g.FoldColumn = { fg = ui("editorGutter.foldingControlForeground"), bg = ui("editorGutter.background") }
    g.CursorLineFold = "FoldColumn"
    g.Folded = { fg = ui("descriptionForeground"), bg = ui("editor.foldBackground") }
    g.Visual = { bg = ui("editor.selectionBackground") }
    g.VisualNOS = { bg = ui("editor.inactiveSelectionBackground") }
    g.Search = { bg = ui("editor.findMatchHighlightBackground") }
    g.CurSearch = { bg = ui("editor.findMatchBackground") }
    g.IncSearch = "CurSearch"
    g.Substitute = "CurSearch"
    -- (VS Code draws a box round the pair: the underline stands for it)
    g.MatchParen = { bg = ui("editorBracketMatch.background"), sp = ui("editorBracketMatch.border"), underline = true }
    g.NonText = { fg = ui("editorWhitespace.foreground") }
    g.Whitespace = "NonText"
    g.SpecialKey = "NonText"
    g.EndOfBuffer = "NonText"
    g.Conceal = { fg = ui("descriptionForeground") }
    g.WinSeparator = { fg = ui("editorGroup.border") }
    g.VertSplit = "WinSeparator"
    g.QuickFixLine = { bg = ui("list.inactiveSelectionBackground") }
    g.SnippetTabstop = { bg = ui("editor.snippetTabstopHighlightBackground") }
    g.ComplMatchIns = { fg = ui("editorGhostText.foreground") }

    -- Bars ----------------------------------------------------------------
    g.StatusLine = { fg = ui("statusBar.foreground"), bg = ui("statusBar.background") }
    g.StatusLineNC = { fg = ui("descriptionForeground"), bg = ui("statusBar.background") }
    g.StatusLineTerm = "StatusLine"
    g.StatusLineTermNC = "StatusLineNC"
    g.TabLine = { fg = ui("tab.inactiveForeground"), bg = ui("tab.inactiveBackground") }
    g.TabLineSel = { fg = ui("tab.activeForeground"), bg = ui("tab.activeBackground") }
    g.TabLineFill = { bg = ui("editorGroupHeader.tabsBackground") }
    g.WinBar = { fg = ui("breadcrumb.foreground"), bg = bg }
    g.WinBarNC = { fg = ui("descriptionForeground"), bg = bg }

    -- Floats, menus and messages -------------------------------------------
    local float = ui("editorWidget.background")
    g.NormalFloat = { fg = ui("editorWidget.foreground"), bg = float }
    g.FloatBorder = { fg = over("editorWidget.border", "editorWidget.background"), bg = float }
    g.FloatTitle = { fg = ui("editorWidget.foreground"), bg = float, bold = true }
    g.FloatFooter = { fg = ui("descriptionForeground"), bg = float }
    local menu = ui("editorSuggestWidget.background")
    g.Pmenu = { fg = ui("editorSuggestWidget.foreground"), bg = menu }
    g.PmenuSel = {
        fg = ui("editorSuggestWidget.selectedForeground"),
        bg = over("editorSuggestWidget.selectedBackground", "editorSuggestWidget.background"),
    }
    g.PmenuKind = { fg = ui("descriptionForeground"), bg = menu }
    g.PmenuKindSel = "PmenuSel"
    g.PmenuExtra = { fg = ui("descriptionForeground"), bg = menu }
    g.PmenuExtraSel = "PmenuSel"
    g.PmenuSbar = { bg = menu }
    g.PmenuThumb = { bg = over("scrollbarSlider.background", "editorSuggestWidget.background") }
    g.PmenuMatch = { fg = ui("editorSuggestWidget.highlightForeground") }
    g.PmenuMatchSel = { fg = ui("editorSuggestWidget.focusHighlightForeground") }
    g.WildMenu = "PmenuSel"
    g.ErrorMsg = { fg = ui("errorForeground") }
    g.WarningMsg = { fg = ui("editorWarning.foreground") }
    g.ModeMsg = { fg = ui("foreground") }
    g.MoreMsg = { fg = ui("textLink.foreground") }
    g.Question = { fg = ui("textLink.foreground") }
    g.Directory = { fg = ui("textLink.foreground") }
    g.Title = with("markup.heading", {})

    -- Diagnostics ------------------------------------------------------------
    local diagnostics = {
        Error = ui("editorError.foreground"),
        Warn = ui("editorWarning.foreground"),
        Info = ui("editorInfo.foreground"),
        Hint = ui("editorHint.foreground"),
        -- (VS Code has no "ok": what it marks an added line with)
        Ok = ui("editorGutter.addedBackground"),
    }
    for name, color in pairs(diagnostics) do
        g["Diagnostic" .. name] = fg(color)
        g["DiagnosticUnderline" .. name] = { sp = color, undercurl = true }
        g["DiagnosticVirtualText" .. name] = "Diagnostic" .. name
        g["DiagnosticVirtualLines" .. name] = "Diagnostic" .. name
        g["DiagnosticFloating" .. name] = "Diagnostic" .. name
        g["DiagnosticSign" .. name] = "Diagnostic" .. name
    end
    -- Unused code is drawn fainter, by the opacity the theme names.
    g.DiagnosticUnnecessary = { fg = c.fade("editor.foreground", "editorUnnecessaryCode.opacity") }
    g.DiagnosticDeprecated = { strikethrough = true }
    g.SpellBad = { sp = ui("editorError.foreground"), undercurl = true }
    g.SpellCap = { sp = ui("editorWarning.foreground"), undercurl = true }
    g.SpellRare = { sp = ui("editorInfo.foreground"), undercurl = true }
    g.SpellLocal = { sp = ui("editorInfo.foreground"), undercurl = true }

    -- Differences and Git ----------------------------------------------------
    -- VS Code shows a changed line as one removed and one added, so a
    -- changed line here is an added one with its changed text marked.
    g.DiffAdd = { bg = ui("diffEditor.insertedLineBackground") }
    g.DiffDelete = { bg = ui("diffEditor.removedLineBackground") }
    g.DiffChange = { bg = ui("diffEditor.insertedLineBackground") }
    g.DiffText = { bg = ui("diffEditor.insertedTextBackground") }
    g.DiffTextAdd = "DiffText"
    g.Added = { fg = ui("editorGutter.addedBackground") }
    g.Changed = { fg = ui("editorGutter.modifiedBackground") }
    g.Removed = { fg = ui("editorGutter.deletedBackground") }
    g.diffAdded = tok("markup.inserted")
    g.diffRemoved = tok("markup.deleted")
    g.diffChanged = tok("markup.changed")
    g.diffFile = tok("meta.diff.header")
    g.diffOldFile = "diffFile"
    g.diffNewFile = "diffFile"
    g.diffIndexLine = "diffFile"
    g.diffLine = "diffFile"
    g.diffSubname = fg(ui("descriptionForeground"))
    -- (the names gitsigns and its like use, should one be installed)
    g.GitSignsAdd = "Added"
    g.GitSignsChange = "Changed"
    g.GitSignsDelete = "Removed"
    g.gitcommitSummary = fg(ui("editor.foreground"))
    g.gitcommitOverflow = fg(ui("editorWarning.foreground"))
    g.gitcommitSelectedFile = fg(ui("gitDecoration.addedResourceForeground"))
    g.gitcommitDiscardedFile = fg(ui("gitDecoration.modifiedResourceForeground"))
    g.gitcommitUntrackedFile = fg(ui("gitDecoration.untrackedResourceForeground"))
    g.gitcommitUnmergedFile = fg(ui("gitDecoration.conflictingResourceForeground"))

    -- The language server ------------------------------------------------------
    g.LspReferenceText = { bg = ui("editor.wordHighlightBackground") }
    g.LspReferenceRead = { bg = ui("editor.wordHighlightBackground") }
    g.LspReferenceWrite = { bg = ui("editor.wordHighlightStrongBackground") }
    g.LspReferenceTarget = "LspReferenceText"
    g.LspInlayHint = { fg = ui("editorInlayHint.foreground"), bg = ui("editorInlayHint.background") }
    g.LspCodeLens = { fg = ui("editorCodeLens.foreground") }
    g.LspCodeLensSeparator = "LspCodeLens"
    g.LspSignatureActiveParameter = { fg = ui("list.highlightForeground"), bold = true }

    -- Syntax: Vim's standard groups ---------------------------------------------
    g.Comment = tok("comment")
    g.Constant = tok("constant.language")
    g.String = tok("string")
    g.Character = tok("string.quoted.single")
    g.Number = tok("constant.numeric")
    g.Float = tok("constant.numeric")
    g.Boolean = tok("constant.language")
    g.Identifier = tok("variable")
    g.Function = tok("entity.name.function")
    g.Statement = tok("keyword.control")
    g.Conditional = tok("keyword.control.conditional")
    g.Repeat = tok("keyword.control.loop")
    g.Label = tok("keyword.control")
    g.Operator = tok("keyword.operator")
    g.Keyword = tok("keyword")
    g.Exception = tok("keyword.control.exception")
    g.PreProc = tok("meta.preprocessor")
    g.Include = tok("keyword.control.import")
    g.Define = tok("keyword.control.directive.define")
    g.Macro = tok("entity.name.function.preprocessor")
    g.PreCondit = tok("keyword.control.directive.conditional")
    g.Type = tok("storage.type")
    g.StorageClass = tok("storage.modifier")
    g.Structure = tok("storage.type")
    g.Typedef = tok("storage.type")
    g.Special = tok("constant.character.escape")
    g.SpecialChar = tok("constant.character.escape")
    g.Tag = tok("entity.name.tag")
    g.Delimiter = tok("punctuation")
    g.SpecialComment = tok("comment")
    g.Debug = tok("keyword.other.debugger")
    g.Underlined = { fg = ui("textLink.foreground"), underline = true }
    g.Ignore = fg(ui("disabledForeground"))
    g.Error = tok("invalid")
    -- (VS Code doesn't mark TODO; it is the comment it is in, made bold)
    g.Todo = with("comment", { bold = true })

    -- Treesitter ------------------------------------------------------------------
    local ts = {
        ["variable"] = "variable",
        ["variable.builtin"] = "variable.language",
        ["variable.parameter"] = "variable.parameter",
        ["variable.parameter.builtin"] = "variable.language",
        ["variable.member"] = "variable.other.property",
        ["constant"] = "variable.other.constant",
        ["constant.builtin"] = "constant.language",
        ["constant.macro"] = "entity.name.function.preprocessor",
        ["module"] = "entity.name.namespace",
        ["module.builtin"] = "entity.name.namespace",
        ["label"] = "entity.name.label",
        ["string"] = "string",
        ["string.documentation"] = "string.quoted.docstring",
        ["string.regexp"] = "string.regexp",
        ["string.escape"] = "constant.character.escape",
        ["string.special"] = "constant.character.escape",
        ["string.special.symbol"] = "constant.other.symbol",
        ["string.special.path"] = "string",
        ["character"] = "string.quoted.single",
        ["character.special"] = "constant.character.escape",
        ["boolean"] = "constant.language.boolean",
        ["number"] = "constant.numeric",
        ["number.float"] = "constant.numeric.float",
        ["type"] = "entity.name.type",
        -- int and its like are storage.type in the C family's grammars
        -- and support.type in most newer ones (below, per language).
        ["type.builtin"] = "support.type",
        ["type.builtin.c"] = "storage.type",
        ["type.builtin.cpp"] = "storage.type",
        ["type.builtin.java"] = "storage.type",
        ["type.builtin.c_sharp"] = "storage.type",
        ["type.definition"] = "entity.name.type",
        ["attribute"] = "entity.name.function.decorator",
        ["attribute.builtin"] = "entity.name.function.decorator",
        ["property"] = "variable.other.property",
        ["function"] = "entity.name.function",
        ["function.builtin"] = "support.function",
        ["function.call"] = "entity.name.function",
        ["function.macro"] = "entity.name.function.preprocessor",
        ["function.method"] = "entity.name.function.member",
        ["function.method.call"] = "entity.name.function.member",
        ["constructor"] = "entity.name.type.class",
        -- (in Lua's queries a "constructor" is a table's braces)
        ["constructor.lua"] = "punctuation",
        ["operator"] = "keyword.operator",
        ["keyword"] = "keyword",
        ["keyword.coroutine"] = "keyword.control.flow",
        ["keyword.function"] = "storage.type.function",
        ["keyword.operator"] = "keyword.operator.wordlike",
        ["keyword.import"] = "keyword.control.import",
        ["keyword.type"] = "storage.type",
        ["keyword.modifier"] = "storage.modifier",
        ["keyword.repeat"] = "keyword.control.loop",
        ["keyword.return"] = "keyword.control.flow",
        ["keyword.debug"] = "keyword.other.debugger",
        ["keyword.exception"] = "keyword.control.exception",
        ["keyword.conditional"] = "keyword.control.conditional",
        ["keyword.conditional.ternary"] = "keyword.operator.ternary",
        ["keyword.directive"] = "keyword.control.directive",
        ["keyword.directive.define"] = "keyword.control.directive.define",
        ["punctuation.delimiter"] = "punctuation.separator",
        ["punctuation.bracket"] = "punctuation",
        ["punctuation.special"] = "punctuation.definition.template-expression.begin",
        ["comment"] = "comment",
        ["comment.documentation"] = "comment.block.documentation",
        ["markup.strong"] = "markup.bold",
        ["markup.italic"] = "markup.italic",
        ["markup.strikethrough"] = "markup.strikethrough",
        ["markup.underline"] = "markup.underline",
        ["markup.heading"] = "markup.heading",
        ["markup.quote"] = "markup.quote",
        ["markup.math"] = "markup.math",
        ["markup.link"] = "meta.link",
        ["markup.link.label"] = "string.other.link.title.markdown",
        ["markup.link.url"] = "markup.underline.link",
        ["markup.raw"] = "markup.inline.raw",
        ["markup.raw.block"] = "markup.fenced_code.block.markdown",
        ["markup.list"] = "punctuation.definition.list.begin.markdown",
        ["markup.list.checked"] = "punctuation.definition.list.begin.markdown",
        ["markup.list.unchecked"] = "punctuation.definition.list.begin.markdown",
        ["diff.plus"] = "markup.inserted",
        ["diff.minus"] = "markup.deleted",
        ["diff.delta"] = "markup.changed",
        ["tag"] = "entity.name.tag",
        ["tag.builtin"] = "entity.name.tag",
        ["tag.attribute"] = "entity.other.attribute-name",
        ["tag.delimiter"] = "punctuation.definition.tag",
    }
    for capture, scope in pairs(ts) do
        g["@" .. capture] = tok(scope)
    end
    g["@string.special.url"] = { fg = ui("textLink.foreground"), underline = true }
    g["@comment.error"] = { fg = ui("editorError.foreground"), bold = true }
    g["@comment.warning"] = { fg = ui("editorWarning.foreground"), bold = true }
    g["@comment.note"] = { fg = ui("editorInfo.foreground"), bold = true }
    g["@comment.todo"] = "Todo"

    -- Semantic tokens ------------------------------------------------------------
    -- The scopes VS Code itself gives each token type and modifier when a
    -- theme has no rule of its own for it (tokenClassificationRegistry.ts).
    -- Where it gives several, the first the theme colours is used.
    local lsp = {
        ["type.comment"] = "comment",
        ["type.string"] = "string",
        ["type.keyword"] = "keyword.control",
        ["type.number"] = "constant.numeric",
        ["type.regexp"] = "constant.regexp",
        ["type.operator"] = "keyword.operator",
        ["type.namespace"] = "entity.name.namespace",
        ["type.type"] = { "entity.name.type", "support.type" },
        ["type.struct"] = "entity.name.type.struct",
        ["type.class"] = { "entity.name.type.class", "support.class" },
        ["type.interface"] = "entity.name.type.interface",
        ["type.enum"] = "entity.name.type.enum",
        ["type.typeParameter"] = "entity.name.type.parameter",
        ["type.function"] = { "entity.name.function", "support.function" },
        ["type.method"] = { "entity.name.function.member", "support.function" },
        ["type.macro"] = "entity.name.function.preprocessor",
        ["type.variable"] = { "variable.other.readwrite", "entity.name.variable" },
        ["type.parameter"] = "variable.parameter",
        ["type.property"] = "variable.other.property",
        ["type.enumMember"] = "variable.other.enummember",
        ["type.event"] = "variable.other.event",
        ["type.decorator"] = { "entity.name.decorator", "entity.name.function" },
        ["typemod.variable.readonly"] = "variable.other.constant",
        ["typemod.property.readonly"] = "variable.other.constant.property",
        ["typemod.type.defaultLibrary"] = "support.type",
        ["typemod.class.defaultLibrary"] = "support.class",
        ["typemod.interface.defaultLibrary"] = "support.class",
        ["typemod.variable.defaultLibrary"] = { "support.variable", "support.other.variable" },
        ["typemod.property.defaultLibrary"] = "support.variable.property",
        ["typemod.function.defaultLibrary"] = "support.function",
        ["typemod.method.defaultLibrary"] = "support.function",
    }
    for name, scopes in pairs(lsp) do
        if type(scopes) == "string" then scopes = { scopes } end
        g["@lsp." .. name] = tok(unpack(scopes))
    end
    -- (the token types the theme colours by name: the C++ extension's)
    for _, name in ipairs({ "newOperator", "stringLiteral", "customLiteral", "numberLiteral" }) do
        g["@lsp.type." .. name] = fg(c.sem(name))
    end
    g["@lsp.mod.deprecated"] = { strikethrough = true }

    return g
end
