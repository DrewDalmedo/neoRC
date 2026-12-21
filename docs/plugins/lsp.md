# LSP

Language servers for Python and C, through Neovim's built-in LSP client. Open a `.py`, `.c`, or `.h` file and the server starts on its own. Nothing to set up beyond installing a server.

Forgot a key? `:help neo-lsp` opens the same reference inside Neovim, keys first. Tags such as `:help neo-lsp-grr` or `:help :Lsp-restart` jump straight to one entry.

## Servers

| Language | Filetypes | Servers, in the order they're tried |
|---|---|---|
| Python | `python` | `basedpyright-langserver`, `pyright-langserver`, `pylsp`, `jedi-language-server` |
| C | `c`, `cpp`, `objc`, `objcpp`, `cuda` | `clangd` |

The first one installed wins. If none is, a note says what to install, once a session.

| Server | Install |
|---|---|
| pyright | `npm install -g pyright` |
| basedpyright | `pip install basedpyright` |
| python-lsp-server | `pip install python-lsp-server` |
| clangd | From [LLVM](https://clangd.llvm.org/installation), or your package manager, such as `apt install clangd` or `brew install llvm` |

On Windows, `winget install LLVM.LLVM` provides clangd.

### Project roots

One server runs per project. The root is the nearest directory, going up from the file, that holds one of these. Without one, it's the file's own directory.

| Language | Markers |
|---|---|
| Python | `pyproject.toml`, `setup.py`, `setup.cfg`, `requirements.txt`, `Pipfile`, `pyrightconfig.json`, `.git` |
| C | `.clangd`, `.clang-tidy`, `.clang-format`, `compile_commands.json`, `compile_flags.txt`, `configure.ac`, `.git` |

For Python, every server (pyright, basedpyright, pylsp, and jedi-language-server) uses the activated virtual environment (`$VIRTUAL_ENV`), or else a `.venv` or `venv` directory at the root. That is how `gd` reaches a class from a package installed there.

clangd needs to know how a project builds to resolve its headers. Generate a `compile_commands.json` with `cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON` or [Bear](https://github.com/rizsotto/Bear) (`bear -- make`), or list flags one per line in a `compile_flags.txt`.

## Keys

These appear in a buffer once a server attaches. They match Neovim 0.11's own LSP keys, so they work the same on 0.10.

| Key | Mode | Action |
|---|---|---|
| `gd` | Normal | Go to the definition |
| `gD` | Normal | Go to the declaration |
| `K` | Normal | Hover documentation |
| `grr` | Normal | List references |
| `gri` | Normal | List implementations |
| `grt` | Normal | Go to the type definition |
| `grn` | Normal | Rename the symbol |
| `gra` | Normal, Visual | Code actions |
| `grf` | Normal | Format the buffer |
| `gO` | Normal | List the document's symbols |
| `<C-s>` | Insert | Signature help |

Neovim's own diagnostic keys work everywhere: `[d` and `]d` move to the previous and next diagnostic, and `<C-w>d` shows the one under the cursor. `gq` formats a range through the server.

On Neovim 0.11 and later, completion pops up as you type after `.`, `->`, or `::`, and `<C-x><C-o>` asks for it anywhere. On 0.10, use `<C-x><C-o>`.

## Commands

| Command | Action |
|---|---|
| `:Lsp` or `:Lsp info` | The servers, the command each found, and what's running |
| `:Lsp start` | Start the current buffer's servers |
| `:Lsp stop` | Stop them |
| `:Lsp restart` | Stop them and start them again |
| `:Lsp format` | Format the buffer |
| `:Lsp log` | Open the LSP log |

`:checkhealth neo.plugins.lsp` shows which servers are installed.

## When a server doesn't start

1. Run `:Lsp` in a Python or C buffer. `E492: Not an editor command` means your checkout is on a branch without this plugin. `git -C ~/.config/nvim/lua/neo log -1 --oneline` shows which.
2. `not found` means none of the commands above is on Neovim's `$PATH`. Check with `:echo exepath('pylsp')`.
3. `stopped (exit 1) before it started` means the program is there but crashes. Run the command it names, such as `pylsp`, in a shell to see the error, or `:Lsp log`. The next installed server is tried meanwhile, and `:Lsp restart` tries the failed one again once it's fixed.

Debian's `python3-pylsp` runs `/usr/bin/python3` and needs that Python's `python3-ujson` and `python3-jedi`. If `/usr/bin/python3` points at a different Python version, pylsp stops with `No module named 'ujson'`. `python3 -c 'import pylsp, ujson'` checks it.

## Options

Set these in the `lsp` section of `overrides.lua`. See [Configuration](../configuration.md#lsp).

```lua
return {
    lsp = {
        format_on_save = true,
        servers = {
            python = { cmd = { "pylsp" } },
            c = false,
            rust = {
                filetypes = { "rust" },
                cmd = { "rust-analyzer" },
                root_markers = { "Cargo.toml", ".git" },
            },
        },
        keys = { references = "gr", format = false },
    },
}
```
