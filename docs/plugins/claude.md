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
| `<CR>` | Open the tool call's file. On a waiting edit or plan, [open it to change](#changing-an-edit-or-a-plan-first) |
| `a` | Allow the waiting tool call |
| `A` | Allow it, and don't ask again for this kind |
| `d` | Deny it |
| `D` | Deny it, and type why. Claude sees the reason |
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
| `:Claude context` | Pick a context source or a prompt file from a list. `<leader>kc` does this |
| `:Claude prompt <name>` | Put a [prompt file](#prompt-files) in the prompt |
| `:Claude allow`, `always`, `deny` | Answer the waiting tool call from anywhere |
| `:Claude agents` | List every [agent](#agents) with its state. `<leader>ka` does this |
| `:Claude board` | Open the [dispatch board](#the-dispatch-board). `<leader>kb` does this |
| `:Claude fix [rounds]` | Run the [build loop](#the-build-loop). `:Claude fix stop` ends it |
| `:Claude sessions` | Pick up an [earlier conversation](#earlier-conversations) of the working directory |
| `:Claude task` | Send the [wiki checkbox](#wiki-checkboxes-as-tasks) under the cursor to a new agent. `<leader>kt` does this |
| `:Claude anchor` | Offer the files this conversation edited, most-edited first, to put one in an [Anchor](anchor.md) slot |
| `:Claude take` | Open the agent's work [against your branch](#taking-an-agents-work), hunk by hunk. The agent is the one whose transcript you're in |
| `:Claude finish` | Merge, cherry-pick, keep or discard that agent's work, and remove its worktree |
| `:Claude rewind` | Put that agent's files back to an [earlier turn](#checkpoints-and-rewind) |
| `:Claude queue` | Open the [permission queue](#the-permission-queue). `<leader>kq` does this |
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
| `wiki` | The [wiki](wiki.md) page of the project the working directory belongs to |
| `harbor` | The files on the cursor line or the selected lines of a [Harbor](harbor.md) listing |
| `diff` | `git diff` of the working tree |
| `staged` | `git diff` of what's staged |

Paths are sent rather than contents wherever Claude can read the file itself. A list or diff longer than 400 lines is cut, and says by how much. A source with nothing to add says why and changes nothing.

`:Claude add` without a source means the file, the selected lines when you give a range, or the files in a Harbor listing.

`<leader>kc`, `:Claude context`, and `<C-a>` in the prompt or transcript open a picker of every source and prompt file. From the prompt, the picker reads the window you came from, and `selection` means that file's last Visual selection.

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

## The build loop

`:Claude fix` runs `:make`. If quickfix comes back with errors it sends them to Claude, waits for the turn to end, and runs `:make` again. It stops when the build is clean, or after three rounds with what's left in quickfix. `:Claude fix 5` allows five rounds; the `fix_rounds` option sets the default.

The build is whatever `:make` runs for the buffer you're in: your `makeprg`, read through `errorformat`. The `makeprg` option overrides it, for every project or per directory:

```lua
claude = {
    makeprg = { ["~/src/app"] = "cargo build", ["~/src/site"] = "npm run -s build" },
},
```

`:make` blocks Neovim while it runs, as it always does. It goes through Neovim's `'shell'`: on Windows, a Neovim started from Git Bash has shell settings that break `:make`, so start it from PowerShell or `cmd.exe`, or set `'shell'` yourself. Interrupting the turn (`<C-c>`, `:Claude stop`) ends the loop, and so does `:Claude fix stop` once the running turn is over. The loop runs in the working directory's own conversation, not in a board agent's.

## Earlier conversations

`:Claude sessions` lists the working directory's earlier conversations, newest first, each by its age and first prompt. Choosing one makes it the current conversation: your next prompt picks it up. Its earlier messages aren't shown.

The list is read from Claude Code's own files under `~/.claude/projects` (or `$CLAUDE_CONFIG_DIR`). That layout isn't documented, so a Claude Code update can empty the list; `:Claude continue` doesn't depend on it. Reviews started with `:Claude review` are listed too, since each is a conversation of its own.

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

These five only read, so Claude calls them without asking. They report file buffers only: never a transcript, a prompt, a terminal, or another view. `diagnostics` and `lsp` know only the files open in Neovim.

Four more change what you see, so each asks for permission like any other tool call, until you allow it for the session with `A`:

| Tool | What it does |
|---|---|
| `set_quickfix` | Adds a quickfix list titled with the agent's name. Your own list stays under it (`:colder`) |
| `set_diagnostics` | Marks findings on their lines, from the source `Claude (<agent>)`. `:Claude findings clear` removes them |
| `open` | Shows a file at a line in a file window, without moving your cursor out of the window you're in |
| `ask` | Opens a buffer along the bottom with Claude's question above it, and its draft in it if it sent one. `:w` sends your text back. Closing it tells Claude you didn't answer |

So you can say "fix the error I'm looking at" or "what calls this function" without pasting anything. The `tools` option turns the server off.

The server is a second, short-lived Neovim that Claude Code starts and that passes each call back to yours. Nothing listens on the network.

## Agents

Each working directory has its own agent: its own conversation and Claude Code process. Open another project's `:Claude` and its transcript and prompt take over the same two windows, while the first agent keeps working.

`:Claude agents` (`<leader>ka`) lists them all with their state:

| State | Meaning |
|---|---|
| `needs you` | A tool call or a question is waiting for an answer |
| `working` | A turn is running |
| `done` | A turn ended while its transcript wasn't on screen |
| `idle` | Nothing is running and nothing is unread |
| `failed` | Claude Code exited with an error |
| `stopped` | Known from an earlier Neovim, and not running in this one |

`<CR>` opens an agent. `<C-x>` forgets one that isn't running.

When any agent needs you, every window's statusline says so after the file name: `1 needs you`, `2 need you`. The Projects picker shows a project's agent's state after its name when it isn't idle.

The list is saved in `neo/claude.json` in Neovim's data directory, with each agent's directory and Claude session id. No process outlives Neovim, but opening a `stopped` agent picks its conversation up with your next prompt. The earlier messages aren't shown. The `agents_file` option moves the file.

## The dispatch board

`:Claude board` (`<leader>kb`) opens `claude://board`, a buffer with one agent per line that you edit to hand out work:

```text
[working]    fix-parser  Make the parser accept trailing commas
[needs you]  docs-keel   Update Keel's docs for the new log keys
[new]        Add a :Claude cost command
```

Write the buffer (`:w`) and it shows what it will do, then does it on `y`:

| You | It |
|---|---|
| Add a line | Starts an agent on that task, in a new [worktree](#worktrees) of the working directory's repository |
| Change a task | Sends the new text to that agent as its next prompt |
| Delete a line | Stops that agent and takes it off the board. Its worktree and branch stay |

A new line is the task itself. The agent is named after the task's first words, or write `name: task` to choose the name. The state in front of each line and the cost after it are drawn, not text, so you can't edit them by mistake, and they update as the agents work.

| Key | Action |
|---|---|
| `<CR>` | Open the agent's transcript and prompt |
| `gw` | Open the agent's worktree in [Keel](keel.md), in a new tab page |
| `gt` | Open the agent's work [against your branch](#taking-an-agents-work) |
| `gf` | Finish the agent: merge, cherry-pick, keep or discard |
| `gR` | Redraw, dropping unsaved edits |
| `g?` | List these keys |

Each agent's cost so far shows at the end of its line, and the total under the last line. Both count from when this Neovim started. The `budget` option, a number of dollars, starts each board agent with that limit (Claude Code's `--max-budget-usd`); there is none by default.

Board agents start in the `board_mode` permission mode, `acceptEdits` by default: they edit freely inside their worktree and still ask before running commands. Those requests show in the [permission queue](#the-permission-queue). The board refuses to start more agents than `max_agents` (4) working at once.

A board agent's changed hunks aren't put in quickfix when its turn ends, since several agents would keep replacing the list. `:Claude changes` from its transcript lists them.

### Worktrees

Each board agent works in its own Git worktree, on its own branch, so agents never touch each other's files or yours:

```text
~/Projects/neo                       your checkout
~/Projects/neo-claude/fix-parser     the agent's, on branch claude/fix-parser
```

Worktrees live beside the repository, not inside it, so file search and grep don't find every agent's copy. The working directory has to be in a Git repository to start a board agent.

On Windows a worktree's paths are longer than the repository's own, and Git refuses paths over 260 characters unless `core.longpaths` is set. The plugin's own Git calls and the agent's Claude Code allow long paths, but Keel and your terminal use your Git settings, so `git config --global core.longpaths true` is worth setting. A worktree that can't be made leaves no branch or directory behind.

Deleting an agent's line from the board leaves its worktree and branch. [Finishing the agent](#finishing-an-agent) removes them.

An agent in a worktree asks the [editor tools](#editor-tools) about its own copy of a file, which Neovim hasn't opened. For diagnostics and the language server, your copy of the same file answers while the two are identical. Once they differ, the tool says so and doesn't answer.

## Wiki checkboxes as tasks

In a [wiki](wiki.md) page, `:Claude task` (`<leader>kt`) on an open checkbox starts a board agent on that item:

```markdown
- [ ] Make the parser accept trailing commas
```

The agent gets the item's text as its task and the whole page under it as context, and is told the page's other items aren't its to do. It works in a new [worktree](#worktrees) of the project the page belongs to, wherever your working directory is. A page that is no project's uses the working directory's repository. From there it is a board agent like any other: it shows on the [board](#the-dispatch-board), asks through the [queue](#the-permission-queue), and you [take its work](#taking-an-agents-work) the same way.

When its first turn ends without an error, the box is ticked and a dated line goes in under it, with what Claude said it did and the branch the work is on:

```markdown
- [x] Make the parser accept trailing commas
  - 2026-12-14: Added the case to list() and a test for it (branch claude/make-the-parser)
```

The page is written if it had no unsaved edits; otherwise the change is left in the buffer for you to write. The item is found by its text, so it can have moved. If you ticked or reworded it meanwhile, nothing is changed and you're told. A ticked box means the agent finished a turn, not that the work is in your branch.

## Taking an agent's work

`gt` on the board, or `:Claude take` from an agent's transcript, opens `claude-take://<name>` in a new tab page: everything the agent's branch has that yours doesn't, as files and hunks. Work the agent hasn't committed is committed first, so nothing is missed.

```text
lua/parser.lua
  @@ -41,7 +41,9 @@ local function list()
  ...
  @@ -88,6 +90,6 @@  [taken]
docs/parser.md
  @@ -12,3 +12,4 @@  [skipped]
```

| Key | Action |
|---|---|
| `a` | Take the hunk under the cursor into your working tree. On a file's line, all of that file's hunks. Works on a Visual selection |
| `A` | Take every hunk that's left |
| `d` | Skip the hunk. It folds away and `A` passes over it |
| `u` | Stop skipping the hunk |
| `<CR>` | Open the agent's copy of the file, in a new tab page |
| `gf` | Finish the agent |
| `gR` | Read the agent's branch again |
| `q` | Close |

A taken hunk is applied to your files and nothing more: it isn't staged or committed, so [Keel](keel.md) shows it as an ordinary change. A hunk that no longer applies to your copy is reported and left alone. Taken and skipped marks last as long as the buffer does.

### Checkpoints and rewind

When a worktree agent's turn ends, what it changed is committed on its branch as `claude: <the prompt's first line>`. Commit hooks are skipped for these. So an agent's work is a list of commits, one per turn that changed something, and `gw` shows them in Keel's log.

`:Claude rewind`, from the agent's transcript, lists those checkpoints and puts the worktree's files back to the one you pick, after asking. Later checkpoints and uncommitted changes in the worktree are dropped. The conversation isn't rewound: Claude still remembers the later turns, so say what you undid. To go back in the conversation as well, [send an earlier prompt again](#sending-an-earlier-prompt-again).

Agents in your own directory get no checkpoints, since those would be commits on your branch.

### Finishing an agent

`gf` on the board or in the take view, or `:Claude finish`, asks how:

| Choice | What happens |
|---|---|
| Merge | `git merge --squash`: all of its work lands in your branch as one staged change, for you to look at and commit |
| Cherry-pick | Its commits go onto your branch one by one |
| Keep | Only the worktree is removed. The branch `claude/<name>` stays |
| Discard | The worktree and the branch are removed |

Every choice stops the agent's Claude Code, waits for it to exit, moves any tab page or window of yours out of the worktree, and takes the agent off the board. Merge and cherry-pick remove the worktree and the branch once the work is in. If Git refuses or stops, because of a conflict or because your own uncommitted changes are in the way, nothing of the agent's is removed and Git's message is shown. A conflict is left in your working tree as Git left it, for you to resolve or to back out of (`git reset --merge`, or `git cherry-pick --abort`); then finish the agent again.

## The permission queue

`:Claude queue` (`<leader>kq`) opens one buffer along the bottom listing every tool call that is waiting, across all agents:

```text
neo      Edit  plugins/claude/ui.lua
firmware Bash  make flash
```

| Key | Action |
|---|---|
| `a` | Allow |
| `A` | Allow, and don't ask again for this kind |
| `d` | Deny |
| `D` | Deny, and type why |
| `<CR>` | Go to that agent's transcript, with the call opened |
| `q` | Close |

`a`, `A`, `d`, and `D` act on the line under the cursor, or on every line of a Visual selection. The buffer redraws itself as calls arrive and are answered.

## Changing an edit or a plan first

Press `<CR>` on a waiting `Edit` or `Write` in the transcript. It opens in a tab page of its own as two windows in diff mode: the file as it is on the left, and on the right what Claude would make it, which you can edit. `]c` and `[c` move between the changes.

- `:w` allows the call with the text as you left it. Claude is told you changed its edit.
- `:q` or `:tabclose` leaves the call waiting, to allow or deny as usual.

When Claude's old text is in the file exactly once, the whole file is shown, and you can change any line of it. Otherwise only the two strings are shown and you can change the new one.

A waiting plan (`ExitPlanMode`) opens the same way, as one buffer holding the plan. `:w` approves the plan as you rewrote it, and Claude works from your version.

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

- Earlier conversations can be picked up but not replayed: their messages aren't shown.
- Subagents' own messages aren't shown, only the tool call that started them.
- A question that allows several answers takes one.
- Images, slash-command completion, and Claude Code's IDE features (diff views, selection sharing) aren't there.
- A prompt you've typed but not sent counts as an unsaved buffer, so `:qa` asks about it.
- Tested on Linux only so far. The tests use a stand-in for the CLI, so they need no account.
