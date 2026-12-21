# Configuration

## `overrides.lua`

Settings that differ between machines go in `lua/neo/overrides.lua`. Git ignores this file, so each machine keeps its own.

```lua
return {
    colorscheme = "dark_modern",
    graphical = {
        font_family = "JetBrainsMono Nerd Font",
        font_size = 16,
    },
    projects = {
        dirs = {
            "Work",
            { "Uni", tag = "School" },
            { "Code/dotfiles", single = true },
            { "~/.wezterm.lua", file = true, name = "WezTerm" },
        },
        overwrite_defaults = false,
    },
    wiki = {
        dir = "Notes/wiki",
    },
    lc = {
        cmd = "~/.local/bin/lc",
        open = "show",
    },
    lsp = {
        format_on_save = true,
    },
}
```

Every section is optional.

## `colorscheme`

The colorscheme to start with, by the name `:colorscheme` takes. Without it Neovim's default stays in a terminal, and the GUIs (Neovide, neoGUI, Neovim-Qt) use `retrobox`. With it, the GUIs use it too. This config ships [`dark_modern` and `dark_2026`](plugins/vscode.md); any other installed colorscheme's name works too. A name that can't be loaded is reported and startup carries on.

## `graphical`

These apply in GUIs such as Neovide, neoGUI, and Neovim-Qt.

| Option | Default | Description |
|---|---|---|
| `font_family` | `"UbuntuMono Nerd Font"` | The GUI font |
| `font_size` | `22` | The GUI font size |

In Neovide, all animations are off. The cursor, scrolling, windows, and the progress bar jump straight to their new position, the cursor blinks without fading, and there are no cursor particles. To turn one back on, set its `vim.g.neovide_*` variable after `require("neo.graphical").setup()` runs.

## `projects`

| Option | Default | Description |
|---|---|---|
| `dirs` | None | Entries added to the default tracked set |
| `overwrite_defaults` | `false` | When `true`, `dirs` replaces the defaults instead of adding to them |

The defaults are `~/Projects` and this config.

An entry is a path, or a table with options:

| Entry | Meaning |
|---|---|
| `"Uni"` | Each subdirectory of `~/Uni` is a project, tagged `Uni` |
| `{ "Uni", tag = "School" }` | The same, tagged `School` |
| `{ "Work/dotfiles", single = true }` | The directory itself is one project |
| `{ "~/.wezterm.lua", file = true }` | One entry that opens a file |
| `{ "Work/neo", single = true, name = "Neo" }` | Shows under a different name |

Paths without a prefix are relative to your home directory. Paths starting with `~/`, `/`, `\\server\`, or a drive letter are used as written. Entries that don't exist are skipped, so one list can serve every machine.

Directories you track or untrack from the picker are saved per machine and applied on top of this set. See [Projects](plugins/projects.md).

## `wiki`

| Option | Default | Description |
|---|---|---|
| `dir` | `stdpath("data")/neo/wiki` | The [Wiki](plugins/wiki.md) directory, created on first use |
| `export_dir` | `wiki-export` beside the wiki | Where [`:Wiki export`](plugins/wiki.md#exporting) puts web pages and PDFs |
| `pdf_engine` | Typst if installed, otherwise a LaTeX engine | The program pandoc makes PDFs with |
| `pdf_template` | The wiki's own | A [pandoc template](plugins/wiki.md#how-pdfs-look) for PDFs |

A `dir`, `export_dir`, or `pdf_template` you set is read like a `projects.dirs` path, so `"Notes/wiki"` is `~/Notes/wiki`. Paths starting with `~` or `/`, and drive paths, are used as written.

The default is outside the repository and anything you sync. See [where the wiki is stored](plugins/wiki.md#where-the-wiki-is-stored).

## `lc`

Settings are layered in this order, with later ones winning: the defaults, this section, `vim.g.lc`, then `require("neo.plugins.lc").setup(opts)`.

| Option | Default | Description |
|---|---|---|
| `cmd` | `"lc"` | The command, as a string or a list. A leading `~/` expands |
| `picker` | `"neo"` | `"neo"` for the built-in picker, or `"select"` for `vim.ui.select` |
| `open` | `"start"` | What choosing a problem does: `"start"` or `"show"` |
| `statement` | `"leftabove vsplit"` | How the statement opens beside the solution, or `false` |
| `result` | `"botright 15split"` | How the result window opens, or `false` |
| `autowrite` | `true` | Save the problem's changed buffers before a run |
| `diagnostics` | `true` | Show compile errors and sanitizer reports as diagnostics |
| `quickfix` | `true` | Add errors and failed cases to the quickfix list |
| `notify` | `true` | Notify the verdict when a run ends |
| `keys` | See below | Keys in the result buffer. `close` and `help` apply to every lc view. Set one to `false` to disable it |

The default `keys` are `add_case = "a"`, `jump = "<CR>"`, `rerun = "r"`, `cancel = "<C-c>"`, `close = "q"`, and `help = "g?"`.

Compilers, language standards, and the workspace are lcclone's own settings, in `~/.config/lcclone/config`.

## `lsp`

Settings are layered in this order, with later ones winning: the defaults, this section, then `require("neo.plugins.lsp").setup(opts)`.

| Option | Default | Description |
|---|---|---|
| `enabled` | `true` | Set to `false` to start no language servers |
| `servers` | Python and C | Servers to change, add, or turn off. See below |
| `keys` | See below | Keys in buffers a server attached to. Set one to `false` to disable it |
| `format_on_save` | `false` | Format a buffer through its server when it's written |
| `autocomplete` | `true` | Show completion as you type, on Neovim 0.11 and later |
| `inlay_hints` | `false` | Show inlay hints, such as parameter names, where the server supports them |
| `diagnostics` | Virtual text, sorted by severity, rounded floats | Passed to `vim.diagnostic.config`, or `false` to leave it alone |
| `notify_missing` | `true` | Say once a session when a filetype's server isn't installed |

The default `keys` are `definition = "gd"`, `declaration = "gD"`, `hover = "K"`, `references = "grr"`, `implementation = "gri"`, `type_definition = "grt"`, `rename = "grn"`, `code_action = "gra"`, `format = "grf"`, `document_symbols = "gO"`, and `signature_help = "<C-s>"`.

`servers` is keyed by name. The defaults are `python` and `c`. Set one to `false` to turn it off. A server's fields:

| Field | Description |
|---|---|
| `filetypes` | The filetypes it starts for |
| `cmd` | The command, as a list such as `{ "pylsp" }`. Replaces `cmds` |
| `cmds` | Commands to try in order. The first whose program is installed wins |
| `root_markers` | Files or directories that mark a project's root |
| `settings` | Server settings, sent as `workspace/configuration` |
| `init_options` | Options sent when the server starts |

Lists you set replace the default's, and `settings` and `init_options` merge into it. For example, to make pyright strict:

```lua
lsp = {
    servers = {
        python = {
            settings = { python = { analysis = { typeCheckingMode = "strict" } } },
        },
    },
}
```

## Editor options

These are set in `options.lua`:

| Option | Value |
|---|---|
| `number`, `relativenumber` | On |
| `cursorline` | On |
| `expandtab` | On |
| `tabstop`, `shiftwidth` | `4` |
| `wrap`, `linebreak` | On |
| `autoindent`, `smartindent` | On |
| `clipboard` | `unnamedplus` |

Because of `clipboard`, yanks and deletes go to the system clipboard.

## Plugin setup options

A few plugins take options through their `setup()` call in `init.lua`:

| Plugin | Option | Default | Description |
|---|---|---|---|
| Harbor | `show_hidden` | `true` | Show dotfiles in listings |
| Anchor | `file` | `stdpath("data")/neo/anchor.json` | Where anchor lists are stored |
| Projects | `dirs` | See above | Replaces both the defaults and `overrides.lua` |
| Wiki | `dir`, `export_dir`, `pdf_engine`, `pdf_template` | See above | Each replaces its `overrides.lua` value |
