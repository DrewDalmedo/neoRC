# Plan: Wiki

Status: all six phases are implemented with tests. Drew tried phases 1 to 3 by hand, on Windows too, and accepted them. Phases 4 to 6 wait for him to try them. Nothing is merged or tagged. All thirteen choices are decided.

Stops for testing by hand: after phase 1, after phases 2 and 3, and after phases 4 and 5. Between them, gaps that are easy to undo are settled and listed under [Provisional](#provisional).

## Goal

A personal wiki of plain markdown files that works like VimWiki: an index page, links you follow with `<CR>` and that create the page they point to, `<BS>` to go back. On top of that:

- every project the Projects picker lists has a notes page of its own. One key toggles to it from anywhere in the project, and back to where you were
- the index is your own file, with one marked block the plugin keeps filled with a link to every project's page

Only markdown: `.md` files, standard `[text](target.md)` links, filetype `markdown`. The wiki stays readable in any other editor or renderer, and there is no data file beside it.

## What the existing code gives it

| Piece | What the wiki uses | Notes |
|---|---|---|
| Projects | `projects.items()` | The list of projects. Each item has `tag`, `name`, `path`, and `file` for a file entry. It reads the tracked set and scans the directories afresh on every call, so the wiki never caches it and never needs to hear about tracking changes |
| Projects | `projects.resolve(path)` | Resolves a `dir` you set the way a `dirs` entry is resolved: a bare name is relative to home. The default isn't resolved this way, since it is already absolute |
| Projects | new `projects.find(dir)` | The only change to an existing plugin's API. See below |
| Picker | `picker.open`, `picker.util.open_file` | Page finding and grep, in phase 3 |
| Scope | `grep.run` | It already takes a `cwd`, so the wiki points it at its own directory without changing it. Scope's file scan isn't used: it skips directories named `build`, `dist`, `vendor` and the like, which in the wiki are projects' names, so `find.lua` walks the wiki itself |
| Malleable | `malleable.confirm` only | Wiki pages are real files in ordinary buffers, so they aren't malleable views. The confirm float is used for a rename in phase 4 |
| Harbor | `sync.after` | Phase 4 adds an optional hook there, the same way it already calls `anchor.store.rename` behind a `pcall(require, ...)` |
| `overrides.lua` | a `wiki` section | Read the way `lc/config.lua` reads its section: a missing file is fine, a broken one is reported |

`projects.name(dir)` already finds the project at a working directory, by real path, but returns only its name. The wiki needs the tag as well, so phase 1 adds `projects.find(dir)` returning the whole item, and `projects.name` becomes `find(dir).name`. The behaviour of `name` and its tests don't change.

A project switch (`projects.switch`) saves modified file buffers and then deletes every buffer. Wiki pages are plain files, so they are saved like any other and nothing in the wiki needs to take part in the switch.

## Layout on disk

```text
stdpath("data")/neo/wiki/            the default; the `dir` option moves it
  index.md                           yours, with one generated block
  anything-else.md                   pages you create by following links
  projects/
    Projects/
      neo/
        index.md                     the page for project "neo", tagged "Projects"
        design.md                    a page you linked from it
    Neovim/
      Config/
        index.md
```

The default sits beside `anchor.json` and `projects.json`, which are already in `stdpath("data")/neo/`. See [Where the wiki lives](#where-the-wiki-lives) for what that means in practice.

A project's page is found from its tag and name alone: `projects/<tag>/<name>/index.md`. No absolute path is stored anywhere, so the same wiki works on a Windows machine and a Linux machine where the projects live in different places, and it can be kept in Git.

Each project gets a directory and not a single file, so that pages you link from a project's page are created next to it and stay with that project.

### Names

The tag and the name become directory names through one function, `slug()`:

- characters Windows forbids (`< > : " / \ | ? *` and control characters) become `_`
- trailing dots and spaces are dropped
- a reserved device name (`CON`, `NUL`, `COM1`, ...) gets a `_` suffix
- an empty result becomes `_`

This applies on every platform, so a page made on Linux always has a name Windows can check out.

Two projects can't share a page. Slugs are compared without regard to case on every platform, because the wiki may be opened on Windows or macOS later. When two listed projects come out the same, the first in picker order keeps the page and the other is reported once, by name, when the index is refreshed.

When a directory already exists under a different case (`neovim/config`, made on another machine), links point to it as it is spelled on disk.

## The index

`index.md` is created on first use from a short template:

```markdown
# Wiki

## Projects

<!-- wiki:projects -->
<!-- /wiki:projects -->
```

Everything outside the two marker comments is yours and is never touched. Everything between them is replaced with the project list:

```markdown
<!-- wiki:projects -->
- Embedded
  - [blinky](projects/Embedded/blinky/index.md)
- Neovim
  - [Config](projects/Neovim/Config/index.md)
- Projects
  - [neo](projects/Projects/neo/index.md)
<!-- /wiki:projects -->
```

The rules:

- **What is listed.** Every project the picker lists on this machine, plus every `projects/<tag>/<name>/` directory in the wiki that holds an `index.md`. The second part keeps notes in the list after a project is untracked, deleted, or only exists on another machine. The plugin can't tell those cases apart, so it doesn't mark them.
- **Order.** By tag, then by name, ignoring case. It doesn't follow the picker's order, so two machines with differently ordered `dirs` produce the same block.
- **Links to pages that don't exist yet** are normal, as in VimWiki. Following one creates the page.
- **Missing markers.** Nothing is generated. `:Wiki projects` inserts an empty block at the cursor. One marker without the other is reported and left alone.
- **When it runs.** When the index is read into a buffer, when `:Wiki` or `<leader>ww` opens it, and before it is written. If the block changed and the buffer had no unsaved changes, the buffer is written straight away, so the refresh never leaves a modified buffer behind. If the buffer already had your edits, the block is updated in the buffer and saved with your next `:w`.
- The work is done on buffer lines and written by Neovim, so the file keeps its own line endings. The template is written with LF on every platform, so a new wiki is the same bytes everywhere.

A project whose page doesn't exist yet on any machine appears only on machines that track it. That is the one way two machines can disagree about the block, and it ends when the page is created.

## Links and keys in a page

These apply only to markdown buffers whose file is inside the wiki directory, compared by real path and without case on Windows. Other markdown files are unaffected.

| Key | Mode | Action |
|---|---|---|
| `<CR>` | Normal | Follow the link under the cursor. On a word that isn't in a link, turn it into `[word](word.md)` |
| `<CR>` | Visual | Turn the selection into a link |
| `<BS>` | Normal | Go back to the page you came from |
| `<Tab>`, `<S-Tab>` | Normal | Next link, previous link |
| `<C-Space>` | Normal, Visual | Toggle the checkbox on the line, or on every selected line |

Following a link:

- `page.md`, `sub/page.md`, `../page.md` are relative to the current page's directory. A target starting with `/` is relative to the wiki directory.
- A target with no extension gets `.md` when no file of that exact name exists. Links the plugin writes always include `.md`, so they work in other renderers.
- `#heading` after the target, or alone, jumps to that heading, matched the way GitHub derives anchors.
- A target with a URL scheme (`https://...`) goes to `vim.ui.open`.
- A page that doesn't exist opens as a new, empty buffer. Its directories are created when you first write it, so a link you tried and abandoned leaves nothing behind.
- Targets are percent-decoded, and `<target with spaces>` is accepted. Generated targets percent-encode spaces and parentheses.

`<BS>` pops a per-window list of where each `<CR>` was pressed, and restores the cursor.

Checkboxes are GitHub's task list syntax, so they render anywhere:

- `- [ ] task` becomes `- [x] task`, and back. `[X]` counts as checked.
- A list item with no box gets an empty one: `- task` becomes `- [ ] task`.
- Any list marker works: `-`, `*`, `+`, and `1.` or `1)`, at any indent. A line that isn't a list item is left alone.
- In Visual mode, the selected list items all end up in one state. When none has a box, each gets an empty one, which turns a plain list into a task list. Otherwise they are all checked, unless every one of them already is.
- The whole toggle is one undo step, and `.` doesn't need to repeat it.

VimWiki's partial states (`[.]`, `[o]`) and its updating of a parent item from its children are left out, because other renderers don't know them.

`<C-Space>` is VimWiki's key. Some terminals send it as `<Nul>`, which Neovim reads as `<C-Space>` already; if one turns up that doesn't, the key becomes an option then.

Out of scope for the first version: reference-style links (`[text][ref]`), `[[wikilinks]]`, diary pages, tables, HTML export.

## Commands and global keys

| Command | Key | Action |
|---|---|---|
| `:Wiki` | `<leader>ww` | Open the index |
| `:Wiki project` | `<leader>wp`, `<C-'>` | Toggle between where you are and the notes page of the project you're in |
| `:Wiki project {name}` | | Open the named project's notes page |
| `:Wiki projects` | | Insert the project block at the cursor, or refresh it |
| `:Wiki dir` | | Print where the wiki is |
| `:Wiki pages` | `<leader>wf` | Find a page by name |
| `:Wiki grep` | `<leader>wg` | Search all pages |
| `:Wiki rename [new]` | | Rename the current page and update links to it |
| `:Wiki export [html\|pdf] [all] [open]` | | Export the current page or every page as a web page or a PDF (phase 6) |
| `:Wiki check` | | Report how the wiki sees the current buffer |

One command with subcommands and completion, as `:Projects` and `:Anchor` have. `<leader>w` is unused today. Global keys go in `keybinds/wiki.lua`, registered in `keybinds/init.lua`.

`:Wiki project <Tab>` completes `tag/name`. Opening a wiki page never changes the working directory.

## The project page toggle

The requirement: the current project's notes are one key combination away at all times, to jot something down and return.

| Key | Mode | Action |
|---|---|---|
| `<leader>wp` | Normal | Toggle |
| `<C-'>` | Normal, Visual, Insert, Terminal | Toggle, leaving the mode first |

A leader key can't be typed in Insert or Terminal mode, so a second key covers those. `<C-'>` sits next to `<C-;>`, which already saves in every mode here, and needs the same kind of terminal or GUI that `<C-;>` and `<C-CR>` already need.

**Going to the page.** From any buffer that isn't a wiki page, the key opens the page of the project the window is in, in the current window:

- The project is the window's working directory, matched against the picker's projects by real path through `projects.find`. `:lcd` and `:tcd` count, as they do for Anchor.
- The place you left is remembered for that window: the buffer and its view (cursor, scroll).
- A page that doesn't exist yet opens as a new buffer holding `# <project name>`, unmodified, so leaving without typing creates nothing.
- A page you've visited before opens where you last were in it.
- When the working directory isn't a project, the key opens the wiki index instead and says why. It still toggles back. The key always lands somewhere you can write.

**Coming back.** From any wiki page, in a window that remembers a place, the key returns to it:

- The page is written first if it has changes, so notes are never left unsaved in a hidden buffer. A write that fails keeps you on the page with the error.
- The buffer and view come back as they were. It works for a Harbor listing, a Keel view or a terminal as well as a file, since those buffers are hidden and not wiped. From a terminal you return to the buffer in Normal mode.
- Following links from the project page doesn't lose the place: the key returns from whichever wiki page you ended up on.
- If the buffer you left is gone, it says so and stays on the page.
- On a wiki page in a window that remembers nothing (you opened the page with `:e`), the key goes to the alternate buffer, as `<C-h>` does here, and says so when there isn't one.

Each window remembers its own place, and the memory goes with the window. A project switch closes every window but one and deletes the buffers, so it starts clean.

## Configuration

A `wiki` section in `overrides.lua`, then `require("neo.plugins.wiki").setup(opts)` on top:

| Option | Default | Description |
|---|---|---|
| `dir` | `stdpath("data")/neo/wiki` | The wiki directory, created on first use. A value you set is resolved like a Projects `dirs` entry, so `"Notes/wiki"` is `~/Notes/wiki` |

One option to start with. The index file name, the `projects` directory name, and the keys stay fixed until there's a reason to change them.

## Where the wiki lives

By default the wiki is in Neovim's data directory, under the `neo` directory this config already uses for `anchor.json` and `projects.json`:

| Platform | Default location |
|---|---|
| Linux | `~/.local/share/nvim/neo/wiki`, or under `$XDG_DATA_HOME/nvim` when that is set |
| macOS | `~/.local/share/nvim/neo/wiki`, the same rule as Linux |
| Windows | `%LOCALAPPDATA%\nvim-data\neo\wiki` |

`NVIM_APPNAME` changes the `nvim` part, so a second Neovim profile gets a wiki of its own.

What follows from that:

- **It isn't somewhere you'd think to back up.** The data directory is outside the config, usually outside dotfile repositories, and on Windows outside the folders that roam or sync. Nothing copies the wiki anywhere unless you arrange it.
- **Its neighbours are disposable and it isn't.** Everything else this config keeps in `stdpath("data")/neo/` can be lost and rebuilt, and deleting the data directory is a common way to reset Neovim. Doing that now deletes the notes too. The docs page has to say so plainly.
- **The directory is awkward to reach from outside Neovim.** It is hidden on Linux and macOS and deep in `AppData` on Windows. Phase 5 documents the path per platform, and `:Wiki dir` prints it. That subcommand is new with this change.
- **Syncing between machines is opt-in.** The tag-and-name layout still makes one wiki work on several machines, but only once you put it somewhere shared: set `dir` to a synced folder, or make the default directory a Git repository.
- **Using Keel and Scope on it.** Tracking the wiki as a single project (`{ "<path>", single = true, name = "Wiki" }` in `projects.dirs`) lets you switch into it and use Keel there. The plugin doesn't do this for you.
- **Moving it later.** Changing `dir` doesn't move existing pages. The plugin never copies or deletes the old directory, so you move it yourself.
- **Tests** always pass `setup({ dir = <temp> })`. `--clean` doesn't change `stdpath("data")`, so a test that forgot would write into your real wiki; the runner asserts the directory is under the temp root before anything is written.

## Modules

```text
plugins/wiki/
  init.lua       setup(), :Wiki, option layering, the header comment that documents it all
  paths.lua      the wiki directory, slug(), is a file inside the wiki, relative targets
  link.lua       find the link under the cursor, parse and build targets, wrap a word
  nav.lua        follow, back, next and previous link, buffer-local keys
  toggle.lua     the project page toggle and each window's remembered place
  list.lua       checkbox toggling: one pure function from lines to lines
  index.lua      render the project block into a list of lines; apply it to a buffer
  find.lua       the page picker and the search
  rename.lua     :Wiki rename, rewriting links after a move, and the hook Harbor calls
  export.lua     :Wiki export: pages to web pages and PDFs through pandoc
  projects.lua   the only module that calls neo.plugins.projects: items to pages, find by cwd
  test.lua       the standalone runner
  tests/         helpers.lua, paths.lua, link.lua, list.lua, nav.lua, projects.lua, toggle.lua, index.lua, find.lua, rename.lua, export.lua, statusline.lua, windows.lua
keybinds/wiki.lua
docs/plugins/wiki.md
```

`link.lua`, `list.lua` and `index.lua` are pure functions over strings and lists of lines, so most of the tests need no buffers or files.

`init.lua` in the repository root calls `require("neo.plugins.wiki").setup()` after Projects.

## Phases

Each phase ends with passing tests on all three platforms and is usable on its own.

1. **Pages, links, checkboxes and the project page toggle.** `paths`, `link`, `nav`, `list`, the `dir` option, `:Wiki` opening a plain index from the template, the buffer-local keys including `<C-Space>`, creating directories on write. Then project pages, which the toggle needs: `projects.find`, `wiki/projects.lua`, `slug()` collisions, `toggle.lua`, `:Wiki project`, `<leader>wp` and `<C-'>`. The toggle was a phase of its own before it became the main requirement.
2. **The generated block.** `index.lua`, the markers, the union with pages on disk, the refresh points, `:Wiki projects`.
3. **Finding.** `:Wiki pages` and `:Wiki grep` on the shared picker, the search through Scope's `grep.run`.
4. **Renames.** `:Wiki rename` rewriting links in other pages, and the Harbor hook: renaming a page in Harbor updates links to it, and renaming a project's directory moves its wiki directory. Until then a renamed project just gets a new page, and the old one stays listed, because nothing in the wiki is ever deleted by the plugin.
5. **Docs and release.** `docs/plugins/wiki.md`, the keybinding and configuration pages, the README table, the layout in `development.md`. A new plugin, commands, keys, and an option make this a minor version.
6. **Export.** Asked for by Drew after phase 5 was planned: "Add it as phase 6", then "Prefer Typst". `:Wiki export` hands pages to pandoc and gets web pages or PDFs, for the current page or the whole wiki, with links between pages leading to the exported files. Out of scope when the plan was first written; the docs written in phase 5 were extended for it.

## Export

- **pandoc does the work.** The page is read as GitHub-flavoured markdown (`--from=gfm`), so task lists, tables and heading anchors come out as GitHub shows them. Without pandoc on `PATH` the command says so and does nothing.
- **Web pages** are whole documents (`--standalone`) with the page's first heading as their title, and carry their images inside them (`--embed-resources`, or `--self-contained` before pandoc 2.19).
- **PDFs** go through `--pdf-engine`. Typst is used when it is on `PATH` and pandoc is 3.1.2 or later; otherwise the first of `xelatex`, `lualatex`, `pdflatex`, `tectonic`. With none, the message names Typst and a LaTeX engine as what to install. `pdf_engine` in `overrides.lua` names one outright, and is never replaced by another when it is missing.
- **Links** are rewritten in the text handed to pandoc, by the same reading of links the rest of the plugin uses: `other.md#part` becomes `other.html#part` (or `.pdf`), a `/`-rooted link becomes relative, a link to a directory leads to its index. Fenced code, URLs and links to other files are untouched.
- **Where it goes.** `export_dir` in `overrides.lua`; by default `wiki-export` beside the wiki, so `stdpath("data")/neo/wiki-export`. It mirrors the wiki's layout. A directory inside the wiki is refused, since `:Wiki grep` would search the results.
- **Nothing is deleted.** A page renamed since the last export leaves its old file in the export directory.
- **All pages as a PDF are one document**, `wiki.pdf`. Drew expected this when he tried the first version, which made a PDF per page. The pages are ordered as a tree (next point), each on a new page, after a table of contents. To make it, every heading is given an id (`wiki-3`, `wiki-3-2`) through pandoc's `attributes` extension, and links to pages and headings are rewritten to those ids. A page that doesn't start with a heading gets one from its file name. Paths of pictures are rewritten to count from the wiki's top, where pandoc runs.
- **The order is a tree made from links.** Drew found the path order "out of order" and asked for "a tree", with pages ordered "according to their hierarchical position". The index is the root; a page's children are the pages it links to, in link order; a page linked from several places goes where it is nearest the index (found level by level), and the tree is read out top to bottom. Pages no link reaches come last under an "Unlinked pages" heading, in path order, each with what only it links to beneath it. Links to missing pages, to itself, and inside fenced code don't count. So the generated project list in the index puts project pages in the index's own order, each followed by the pages linked from it.
- **Line breaks are kept.** Drew found lines of links, one under the other in the page, run together in the PDF. That is markdown: a single line break inside a paragraph is a space, in every output, not only Typst's. Pages are now read with pandoc's `hard_line_breaks`, for web pages and PDFs alike, so the export has the lines the screen has.
- **Links in PDFs are styled.** Typst draws links as plain text, which is why the first version's index looked as if it had no links: they were there, pointing at the other pages' PDF files, but nothing showed it. A Typst show rule now makes them blue and underlined, and LaTeX gets `colorlinks`.
- **Templates.** Asked for by Drew: "a nice typst and latex template for the wiki". `plugins/wiki/templates/wiki.typ` and `wiki.tex` are pandoc templates, passed with `--template` by the engine in use, and made to look alike: the page's place in the wiki and the date at the top of each page, the page number at the bottom, first-level headings over a blue line, code on a grey ground in a frame, blue links, task-list boxes drawn rather than taken from a font, a line beside quotes, and for the document of every page a title page and the table of contents on a page of its own. `pdf_template` in `overrides.lua` names another template. The wiki tells a template `wiki-header`, `wiki-date`, and for the whole wiki `wiki-title` and `wiki-subtitle`, as metadata, so pandoc escapes them for the engine. The Typst template names its fonts itself, which also avoids the font fault of pandoc 3.1.3 with Typst 0.15.
- pandoc runs in the background, four pages at a time. The first failure is shown with what pandoc said.

Found while building it: pandoc 3.1.3 with Typst 0.15 fails, because that pandoc's Typst template names no font and newer Typst refuses that. The export retries once naming Typst's own default font, which works. Other mismatches between an old pandoc and a new Typst may still fail; the docs say to update pandoc or pick a LaTeX engine.

## Tests

`plugins/wiki/test.lua` follows `malleable/test.lua`: the standalone loader, `t.eq` and `t.ok`, one file per area in `tests/`, `FAIL` and `ok` lines the CI runner reads, and `cquit` with the result. The CI runner picks it up without changes, since it runs every `plugins/*/test.lua`.

The fixtures are a temp directory, resolved to its real path first, with `projects.setup({ dirs = ... })` pointed into it and `projects.store.file` repointed, as the Projects tests do.

What needs the most care:

- **Windows.** 8.3 temp paths, `\` in buffer names against `/` in stored paths, comparing without case. Forbidden names are tested through `slug()` on strings, never by creating such files.
- **Line endings.** A `dos` index keeps CRLF through a refresh.
- **The block.** Markers missing, doubled, or half present; your text before and after is byte-for-byte unchanged; a second refresh changes nothing; a modified buffer isn't written.
- **Two machines.** The same wiki rendered with two different `dirs` orders gives the same block. A page with no project on this machine stays listed.
- **Links.** Parentheses and spaces in targets, several links on one line, the cursor on the text or the target, multibyte text before the link, anchors, `..` out of the wiki directory.
- **Checkboxes.** Each list marker, nested and indented items, tabs, a box with text that itself contains `[ ]`, a mixed Visual selection, lines that aren't list items, one undo step.
- **The toggle.** There and back restores the buffer and the view; from Insert and Terminal mode; back after following links; a changed page is written on the way back and a failed write stays put; the buffer you left was wiped; two windows each keep their own place; a working directory that isn't a project lands on the index; a new page left untouched creates no file.
- **Collisions.** Two projects with the same tag and name, and two that differ only in case.

Checked on Neovim 0.10.4 and 0.13.0 on Linux: `vim.fs.normalize` collapses `..`, and the bundled markdown ftplugin maps none of `<CR>`, `<BS>`, `<Tab>`, `<S-Tab>` or `<C-Space>`. Not checked: `vim.ui.open` on each platform (the tests replace it), and how real terminals deliver `<C-Space>` and `<C-'>`.

## Provisional

Settled during phase 1 without asking, and easy to change:

- `:Wiki index` exists as a subcommand, so `:Wiki` alone has a name to complete.
- `:Wiki` and `<leader>ww` remember the place you left, like the toggle, so the toggle key returns from the index too.
- A new project page starts with `# <project name>` and the cursor on the line under it.
- A link to a directory opens that directory's `index.md`.
- A repeated heading's anchors are numbered `name-1`, `name-2`, as GitHub does.
- The index template already holds the two marker comments, empty until phase 2, so no existing index needs changing then.
- A project whose page name is taken by another gets the index from the toggle, with a message naming both.
- `:Wiki project {name}` takes `tag/name`, or the name alone when only one project has it.
- A project left out of the list because another has its page's name is reported once per session, not on every refresh.
- A read-only index is never refreshed.
- `:Wiki grep` searches every file in the wiki, not only `.md` files, and leaves out `.git`.
- `:Wiki pages` lists `.md` files only, and skips directories whose name starts with a dot.
- Pages chosen from either picker open the way the toggle opens one, so the toggle key returns from them.
- `:Wiki projects` stays, though the list refreshes by itself: it is the way to put the list into an index that has none.
- The statusline names a page by its place in the wiki (asked for by Drew as "Wiki: <project name>/<file name>"). The forms chosen: `Wiki: neo/index.md` for a project's page and `Wiki: neo/design.md` for one beside it, with the tag left out; `Wiki: index.md` and `Wiki: sub/page.md` for pages outside `projects/`. The project's name is its directory in the wiki, so a name that had to be made safe shows in its safe form. Two projects with one name under different tags look the same there.
- For that, the picker's statusline gained `add_labeler(fn)`, beside its namer and slotter. The namer couldn't do it: it names the working directory, and a page is shown from any working directory.
- `:Wiki check` reports what the wiki makes of the current buffer: the directory, the buffer's name, both in their real form, whether it counts as a page, and what the statusline shows. It was added to find a Windows fault that couldn't be reproduced on Linux.
- A file is in the wiki when its path is under the wiki's as written or in real form; either is enough. The statusline's name for a page is worked out afresh on each redraw and never remembered.
- On macOS, paths are compared by case as written. Real paths cover the usual cases; a wiki directory typed in the wrong case in `overrides.lua` would not be recognised.

Settled during phases 4 and 5:

- `:Wiki rename` renames at once, with no confirmation float. It refuses a name that is taken, so nothing is overwritten, and renaming back undoes it.
- `:Wiki rename` renames files only. A directory of pages is renamed in Harbor, and the links follow through the same hook.
- The wiki's own `index.md` can't be renamed, since `:Wiki` would only make a new one.
- A new name is relative to the page's directory, or to the wiki when it starts with `/`, and gets `.md` when it has no extension.
- The page being renamed is saved first. Other open pages get the new links in their buffers: written at once when they had no unsaved changes, left modified when they had.
- A rewritten link keeps its text, its anchor, its title, whether it started with `/` and whether it left out `.md`. A target in angle brackets comes out with `%20` instead.
- Links that leave the wiki, and links to things that didn't move, are never touched. Reference-style links aren't links to the wiki at all, as before.
- When a project's directory is renamed in Harbor and the new name already has notes, nothing moves and a message names both directories.
- Notes follow a project that is a subdirectory of a tracked directory: renamed there, or moved to another tracked directory, where they go under the new tag. A project tracked by itself (`single = true`) is not followed, because its entry still names the old path, so it is no project until the entry is changed. Renames made outside Neovim, and a new `name =` in `overrides.lua`, are not followed either.
- For this Projects gained `scan_tag(dir)`, beside `find(dir)`: once a project's directory is gone, its old tag can only be had from the tracked directory that held it.
- Harbor calls the wiki after its own buffers and Anchor's slots are updated, and a failure there is a warning, never a failed save.
- `:Wiki check` stays, as the first thing to run when a page isn't treated as one. The docs page lists it under troubleshooting.
- The docs page says to back the wiki up, in a warning block.
- No version tag was made. The change is a minor version by the rules in `development.md`.

Settled during phase 6:

- The command's words are `html`, `pdf`, `all` and `open`, in any order; a web page of the current page when none is given.
- `open` was not asked for. It opens the result with `vim.ui.open` (the index, after `all`).
- `:Wiki export all pdf` makes one document and there is no way to ask for a PDF per page, other than exporting pages one at a time. A single page's PDF still links to other pages as `.pdf` files, which only lead somewhere if those were exported too.
- The tree is made from links, not from directories. A page in a project's directory that nothing links to is "unlinked", though it sits beside the project's notes.
- To show the tree in the contents, a page's headings are moved down: one level for pages the index links to, two for everything deeper, never past the sixth level. So a deep page's title is a third-level heading, and trees deeper than that look flat from there on. The contents list three levels.
- `:Wiki pages` still lists pages by path, not by this tree.
- Keeping line breaks cuts the other way for prose wrapped by hand at a fixed width: it breaks in the export where it breaks in the file, and no longer reflows. There is no option to turn it off. GitHub renders the same pages with the lines run together, as before.
- Setext headings (underlined with `===`) get no id in the combined document, so a link to one leads to the start of its page. A heading ending in `{...}` would be read by pandoc as attributes there.
- The templates' look is a first proposal: A4, Libertinus Serif at 11pt, DejaVu Sans Mono for code, one accent colour (`#1a5fb4`), the date as `2026-12-14`. Changing any of it means editing the template or pointing `pdf_template` at a copy.
- Where the two templates differ: Typst draws a grid around table cells and LaTeX rules above and below; a task-list item has a bullet before its box in Typst and none in LaTeX; LaTeX's contents set first-level entries in bold. In LaTeX, struck-out text needs the `soul` or `ulem` package and is left unstruck without one, and the fonts fall back to LaTeX's own when Libertinus isn't installed.
- One option, `pdf_template`, for both engines, since only one engine is in use at a time.
- Engines that are neither Typst nor LaTeX (`weasyprint`, `wkhtmltopdf`) get no template.
- Checked here with pandoc 3.1.3 and 3.8.3, Typst 0.15.1, xelatex and pdflatex from TeX Live 2023. lualatex could not be run here (it fails on any document in this container), and tectonic was not tried.
- The default export directory is beside the wiki in Neovim's data directory, which is as awkward to reach as the wiki is. The message after an export gives the path.
- A page open in a buffer is exported as the buffer has it, unsaved changes included, and is not saved.
- Web pages embed their images. A page with many or large images gives a large file, and an image at a URL is fetched by pandoc while exporting.
- Links to files that aren't pages (a text file, a download) are left as written, so in the export directory they lead nowhere unless you copy those files there.
- Web pages have pandoc's default look. PDFs have the wiki's templates (below).
- The options are flat, `export_dir` and `pdf_engine`, beside `dir`. pandoc's own path isn't an option; it has to be on `PATH`.
- The tests run pandoc and Typst when they are installed and skip those checks, saying so, when they aren't. CI machines may have neither.

## Choices

Choices 1 to 11 are decided: Drew accepted the picks, on the condition that the project page is one key combination away at all times, which [the toggle](#the-project-page-toggle) covers. Choices 12 and 13 came with the toggle, and stood when he tried phase 1.

1. **Where notes live.** Decided: one central wiki directory, by default `stdpath("data")/neo/wiki`, with the `dir` option to move it. It was `~/wiki` in the first draft. The consequences are under [Where the wiki lives](#where-the-wiki-lives).
2. **How a project maps to a page.** By tag and name, or by path. **Decided: tag and name.** It works across machines and needs no data file. The cost is that a renamed project gets a new page until phase 4.
3. **A directory or a single file per project.** **Decided: a directory with `index.md`.** Sub-pages stay with their project. The cost is a longer link in the index.
4. **What the generated block lists.** Only this machine's projects, or those plus every project page on disk. **Decided: both.** Notes never drop out of the index, and a synced wiki doesn't churn between machines.
5. **File entries.** The picker lists single files such as `~/.wezterm.lua` as projects. **Decided: list them and give them pages**, since the block mirrors the picker. The toggle still goes by the working directory, so it never lands on one.
6. **When the block refreshes.** On read, on `:Wiki`, and before a write, writing at once when the buffer was clean. The alternative is a manual `:Wiki projects` only, as `:VimwikiGenerateLinks` is. **Decided: automatic**, since the request is for a list that fills itself.
7. **Link syntax.** Standard markdown links only, or `[[wikilinks]]` as well. **Decided: markdown only**, so pages render anywhere.
8. **Scope of the keys.** Only markdown files inside the wiki, or every markdown file. **Decided: inside the wiki only.** `<CR>`, `<BS>` and `<Tab>` are too common to change everywhere.
9. **Global keys.** `<leader>ww`, `<leader>wp`, `<leader>wf`, `<leader>wg`. **Decided: these.** `<leader>ww` is VimWiki's own, and the prefix is free.
10. **Name.** `wiki` and `:Wiki`, or a name in the style of Keel, Harbor and Anchor, such as Logbook. **Decided: `wiki`**, as Projects and Picker are named for what they are.
11. **Extras.** Decided for checkboxes: toggling is in, in phase 1, on `<C-Space>`. Diary pages are the other VimWiki feature this leaves out. **Decided: diary pages stay out of the first version.**
12. **The toggle's key outside Normal mode.** `<leader>wp` can't work in Insert or Terminal mode. The options are a second key that works in every mode, or Normal mode only. **Decided: add `<C-'>`** in Normal, Visual, Insert and Terminal mode, beside `<C-;>`.
13. **Where the page opens.** In the current window, or in a float over it. **Decided: the current window.** Links, `<BS>` and splits then behave as on any wiki page, and the toggle back restores the view exactly. A float would keep your code visible behind the notes, but it is small and is a second kind of window to maintain.
