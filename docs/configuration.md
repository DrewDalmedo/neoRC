# Configuration

## `overrides.lua`

Settings that differ between machines go in `lua/neo/overrides.lua`. Git ignores this file, so each machine keeps its own.

```lua
return {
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
    claude = {
        model = "sonnet",
    },
}
```

Every section is optional.

## `graphical`

These apply in GUIs such as Neovide and Neovim-Qt.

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

## `claude`

| Option | Default | Description |
|---|---|---|
| `cmd` | `"claude"` | The Claude Code command, as a string or a list. A leading `~/` expands |
| `args` | `{}` | Extra arguments for every start, such as `{ "--add-dir", "../lib" }` |
| `model` | None | The model, as `--model` takes it. Unset, Claude Code's own default applies |
| `permission_mode` | None | The mode to start in, such as `"plan"` or `"acceptEdits"`. `:Claude mode` changes it |
| `split` | `"botright vsplit"` | How the transcript window opens |
| `prompt_height` | `8` | The height of the prompt window |
| `prompts` | `prompts/` in Neovim's config directory | Where your prompt files for every project live |
| `tools` | `true` | Give Claude the [editor tools](plugins/claude.md#editor-tools). `false` starts it without them |
| `board_mode` | `"acceptEdits"` | The permission mode agents started from the [board](plugins/claude.md#the-dispatch-board) begin in |
| `max_agents` | `4` | How many agents may be working at once before the board refuses to start another |
| `budget` | `false` | The most a board agent may spend, in dollars, or `false` for no limit |
| `makeprg` | `false` | What [`:Claude fix`](plugins/claude.md#the-build-loop) builds with instead of your `makeprg`: a string, or a table of directory to command |
| `fix_rounds` | `3` | How many times `:Claude fix` sends the build's errors before it stops |
| `agents_file` | `neo/claude.json` in Neovim's data directory | Where the list of [agents](plugins/claude.md#agents) is kept between Neovims |
| `anchors` | `false` | Start each conversation's first prompt with the project's anchored files |

See [Claude](plugins/claude.md).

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
