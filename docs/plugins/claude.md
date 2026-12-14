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
| `<C-c>` | Normal | Interrupt Claude |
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
| `:Claude allow`, `always`, `deny` | Answer the waiting tool call from anywhere |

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
