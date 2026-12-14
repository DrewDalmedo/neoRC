# Claude

An experimental [Claude Code](https://claude.com/claude-code) client made of ordinary buffers. Open it with `<leader>k` or `:Claude`.

It needs the `claude` command on your `PATH`, already signed in. Nothing starts until you send a prompt.

## The two buffers

```text
You

calc.lua's add subtracts. Fix it.

Claude

> Read  calc.lua
? Edit  calc.lua  (needs permission)
    -     return a - b
    +     return a + b
    a allow · A always allow · d deny

 Claude · claude-fable-5-2 · needs permission
 
 Prompt · :w sends · g? keys
```

![A tool call waiting for permission](claude/1-permission.png)

The top buffer is the transcript, with the session's model, state, and cost on the statusline under it. It is read-only, so every motion, search, and yank works on it, and `:w notes.txt` saves a copy.

The bottom buffer is the prompt. Write in it as you would in any buffer, then save it with `:w` (or `<C-;>`) to send it. A prompt sent while Claude is working joins the turn that's running.

There is one conversation per working directory, so each project keeps its own.

The transcript follows new text while the cursor is on its last line. Move up to read and it stays where you are; `G` follows again. A redraw never moves a Visual selection.

## Keys

In the transcript:

| Key | Action |
|---|---|
| `<Tab>` | Expand or collapse a tool call or thinking |
| `<CR>` | Open the tool call's file |
| `a` | Allow the waiting tool call |
| `A` | Allow it, and don't ask again for this kind |
| `d` | Deny it |
| `i` | Go to the prompt |
| `r` | Send the prompt under the cursor again, from where it was |
| `e` | Edit the prompt under the cursor, then send it from where it was |
| `<C-a>` | Add context or a prompt file to the prompt |
| `]]`, `[[` | Next and previous prompt |
| `<C-c>` | Interrupt Claude |
| `q` | Close both windows |
| `g?` | List these keys |

`a`, `A`, and `d` act on the tool call under the cursor when it's waiting, and otherwise on the first one that is.

In the prompt:

| Key | Mode | Action |
|---|---|---|
| `:w` | | Send |
| `<CR>` | Normal | Send |
| `<C-a>` | Normal, Insert | Add context or a prompt file |
| `<C-c>` | Normal | Interrupt Claude, or cancel sending from an earlier prompt |
| `g?` | Normal | List these keys |

## Commands

| Command | Action |
|---|---|
| `:Claude` | Open, or close when you're inside it |
| `:Claude new` | Start a fresh conversation |
| `:Claude continue` | Pick up this directory's most recent conversation. Its earlier messages aren't shown |
| `:Claude stop` | Interrupt the turn that's running |
| `:Claude mode <mode>` | Change the permission mode, such as `plan` or `acceptEdits`. Without a mode, shows it |
| `:Claude add` | Put a reference to the current file in the prompt |
| `:'<,'>Claude add` | Put the selected lines in the prompt. `<leader>k` in Visual mode does this |
| `:Claude add <source>` | Put a named [context source](#context) in the prompt |
| `:Claude context` | Pick a context source or a prompt file from a list. `<leader>K` does this |
| `:Claude prompt <name>` | Put a [prompt file](#prompt-files) in the prompt |
| `:Claude allow`, `always`, `deny` | Answer the waiting tool call from anywhere |
| `:Claude changes` | Open the last turn's changed hunks in quickfix |
| `:Claude review [ref\|file]` | Ask for a [review](#reviews) as findings. With a range, of those lines |
| `:Claude findings` | Reopen the review's findings. `:Claude findings clear` removes them |

## Context

Context is text about what you're looking at, put in the prompt for you. It lands in the prompt buffer, where you can read and trim it before you send. Nothing is attached out of sight.

| Source | What it adds |
|---|---|
| `selection` | The selected lines, in a code block, with their file and line range |
| `file` | The file's path |
| `diagnostics` | The file's diagnostics, as `path:line: severity: message` |
| `workspace` | The diagnostics of every open file |
| `quickfix` | The quickfix list, the same way |
| `anchors` | The project's [anchored](anchor.md) files, as paths |
| `harbor` | The files on the cursor line or the selected lines of a [Harbor](harbor.md) listing |
| `diff` | `git diff` of the working tree |
| `staged` | `git diff` of what's staged |

Paths are sent rather than contents wherever Claude can read the file itself. A list or diff longer than 400 lines is cut, and says by how much. A source with nothing to add says why and changes nothing.

`:Claude add` without a source means the file, the selected lines when you give a range, or the files in a Harbor listing.

`<leader>K`, `:Claude context`, and `<C-a>` in the prompt or transcript open a picker of every source and prompt file. From the prompt, the picker reads the window you came from, and `selection` means that file's last Visual selection.

With the `anchors` option on, each conversation's first prompt starts with the project's anchored files.

## Prompt files

A prompt file holds a prompt you reuse, such as review instructions. Its name is the file's name without the extension.

- A project's prompt files live in `.claude/prompts/` under the project.
- Yours for every project live in `prompts/` in Neovim's config directory. The `prompts` option moves that.

A project's file wins over a global one of the same name. `:Claude prompt <name>` adds one to the prompt, with completion, and the context picker lists them all.

## Changes

When a turn ends, every hunk Claude changed in it is a quickfix entry at the first line it changed. The transcript says how many there are, and `:cnext` walks them. The list is added on top of the quickfix stack, so yours is still there with `:colder`. The next turn's changes replace it. `:Claude changes` opens it again.

## Reviews

`:Claude review` asks for a review of your uncommitted changes and shows what it finds as diagnostics, from the source `Claude`, and as a quickfix list.

| Command | Reviews |
|---|---|
| `:Claude review` | The uncommitted changes |
| `:Claude review main` | The branch's changes against `main`, or any other ref |
| `:Claude review src/a.c` | One file |
| `:'<,'>Claude review` | The selected lines of the current file |

A review is a run of its own, apart from the conversation: it doesn't see your transcript, and its cost is shown with its result. It may read files and run `git diff`, `git log`, `git show`, and `git status`, and nothing else. A new review replaces the last one's findings.

## Sending an earlier prompt again

Put the cursor on one of your prompts in the transcript.

- `r` sends it again as it was.
- `e` puts it in the prompt buffer to change. `:w` then sends it, and `<C-c>` in the prompt cancels that, leaving the text as a new prompt.

Either way the conversation goes on from just before that prompt, as a new conversation: what came after it leaves the transcript. The original is still on disk under its own session id, but there is no picker for old sessions yet. Files Claude changed after that prompt are not put back.

## Editor tools

Claude can ask your Neovim questions while it works, through an MCP server the plugin gives it, called `neovim`. In the transcript these calls read as `Neovim buffers`, `Neovim lsp`, and so on.

| Tool | What Claude gets |
|---|---|
| `buffers` | The open files, which have unsaved changes, and the file and line you're on |
| `buffer` | A file's text as the buffer has it, unsaved changes included |
| `diagnostics` | One open file's diagnostics, or every open file's |
| `lsp` | From the language server: definition, references, or hover at a position, or a file's symbols |
| `quickfix` | The quickfix list |

All five only read, so Claude calls them without asking. They report file buffers only: never a transcript, a prompt, a terminal, or another view. `diagnostics` and `lsp` know only the files open in Neovim.

So you can say "fix the error I'm looking at" or "what calls this function" without pasting anything. The `tools` option turns the server off.

The server is a second, short-lived Neovim that Claude Code starts and that passes each call back to yours. Nothing listens on the network.

## Permissions

A tool call that needs your permission waits in the transcript, opened to show what it would do: the command, or the lines an edit removes and adds. Nothing runs until you answer. If the transcript isn't on screen, a notification tells you something is waiting.

`A` applies the rule Claude Code suggests for that call, such as accepting edits for the rest of the session. It's only offered when Claude Code suggests one.

When Claude asks you a question, it arrives the same way. Press `a` to choose from its options.

Your Claude Code settings, permission rules, `CLAUDE.md` files, and MCP servers apply as they do in the terminal.

## Files

When a tool call finishes, buffers whose files changed on disk are reloaded. Buffers with unsaved edits are left alone, and Neovim warns you about them as usual.

## Options

Set these in the `claude` section of `overrides.lua`. See [Configuration](../configuration.md#claude).

## Limits

This is a prototype.

- Earlier conversations can be continued but not replayed, and there is no session picker.
- Subagents' own messages aren't shown, only the tool call that started them.
- A question that allows several answers takes one.
- Images, slash-command completion, and Claude Code's IDE features (diff views, selection sharing) aren't there.
- A prompt you've typed but not sent counts as an unsaved buffer, so `:qa` asks about it.
- Tested on Linux only so far. The tests use a stand-in for the CLI, so they need no account.
