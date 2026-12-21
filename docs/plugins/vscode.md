# VS Code colours

Two colorschemes made from VS Code's own default dark themes.

| Colorscheme | What it is |
|---|---|
| `dark_modern` | Dark Modern: the Dark+ syntax colours with the Dark Modern interface |
| `dark_2026` | Dark 2026, which VS Code's source now names as its default dark theme |

Neither is turned on by default.

## Using one

Try it in a running session:

```vim
:colorscheme dark_modern
```

To start with it every time, name it in [`overrides.lua`](../configuration.md):

```lua
return {
    colorscheme = "dark_modern",
}
```

That setting applies in a terminal and in the GUIs; without it the GUIs keep `retrobox`. `:colorscheme default` goes back to Neovim's colours. Both need `termguicolors`, which Neovim turns on by itself in a terminal that supports true colour, and in every GUI.

## What is coloured

- The editor: text, line numbers, cursor line, selection, search, folds, matching brackets, statusline, tabline, floating windows, the completion menu, messages
- Vim's syntax groups, so every language with a syntax file, including the ones the [Syntax](syntax.md) plugin defines
- Treesitter captures
- The language server's semantic tokens, references, inlay hints, and code lenses
- Diagnostics: text, signs, virtual text, and curly underlines in the diagnostic's colour
- Diffs, added, changed and removed lines, Git commit messages
- The terminal's sixteen colours
- Keel, lc, Harbor, and the picker, through the groups they link to

## Where the colours come from

No colour is typed by hand. `plugins/vscode/generate.lua` reads VS Code's theme files and writes `plugins/vscode/palettes/<name>.lua`. One mapping, `plugins/vscode/groups.lua`, says which VS Code colour or token scope each highlight group takes, and serves both themes.

Where a theme file sets nothing, VS Code falls back to a built-in default. Those defaults are copied into `generate.lua` from VS Code's source. VS Code draws some colours see-through; those are blended with the editor's background, since a highlight group can't be.

To pick up a change in VS Code, download `dark_vs.json`, `dark_plus.json`, `dark_modern.json`, and `2026-dark.json` from `extensions/theme-defaults/themes/` in [microsoft/vscode](https://github.com/microsoft/vscode) into one directory, then run:

```bash
nvim -l plugins/vscode/generate.lua <that directory> <the commit they are from>
```

Run it as well after `groups.lua` asks for a colour or scope it didn't use before. The tests fail until you do.

## Differences from VS Code

- Colours follow Treesitter captures and semantic tokens, not TextMate grammars, so a few tokens are classed differently from VS Code.
- A theme rule that depends on nesting, such as a colour for a keyword only inside a template string, is left out.
- VS Code marks the current line with a border. Here it is a background of the border's colour.
- Unused code is dimmed by blending toward the background, by the amount VS Code's theme gives.

## Licence

The colours are VS Code's, copyright Microsoft Corporation, used under the MIT licence. The full text is in `plugins/vscode/LICENSE-vscode`.
