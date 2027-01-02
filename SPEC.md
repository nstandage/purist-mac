# Purist for Mac: build spec

Version 1. Owner: Nathan. Written 2026-12-28 against Purist plugin 0.1.11.

**For Claude Code:** build in the stage order in section 12. Stop only at the points marked **STOP**. If the code or a tool contradicts this spec, say so in `PROGRESS.md`, choose the sensible option and carry on, unless the choice risks Nathan's notes. Then stop and ask.

## 1. What this is

A native macOS app with everything the Purist Obsidian plugin does, plus a fast global quick-add panel. It replaces a Keyboard Maestro macro (`reference/Obsidian Quick Capture.kmmacros`), which is slow and omits `ongoing` projects.

For Nathan only for now. No sandboxing or notarizing. Releases go to GitHub and installed copies update themselves with Sparkle (`scripts/release.sh`). Others may use it later, so folders, headings, property names and statuses come from settings, never from code.

```
Purist.app (Swift) -> Obsidian CLI `eval` -> Purist plugin bridge -> Tasks plugin -> vault
```

### Related repos

| Path | What |
|---|---|
| `~/Developer/Purist-mac` | This app. **Public repo** (`nstandage/purist-mac`) |
| `~/Developer/Purist---Obsidian-Tasks` | The plugin. **Public repo.** Read its `AGENTS.md` and `README.md` first |
| `~/Developer/Purist-backend` | Go server for a future iOS app. Read for reference; do not change. `purist-backend-spec.md` sections 4 and 6-9 and `internal/bridge` show the client side of the bridge |

### Not in scope

iOS app, Go server, notarized distribution, widgets, due-date reminders, a completed-task browser, managing areas, several vaults at once.

## 2. Rules that must always hold

1. **Purist owns every task rule.** The app never parses task Markdown, runs a query or decides what belongs in a list.
2. **The app never writes a file in the vault.** All changes go through the plugin. Reading and watching files is allowed.
3. **Never do a change twice.** Retry automatically only when the request provably never started.
4. **Never lose typed text.** Anything queued or half-typed is on disk until saved or deliberately discarded.
5. **No failure is silent.**
6. **Development only touches `test-vault`** in the plugin repo. Never the real vault (`~/Documents/J.A.R.V.I.S.`). Do not make a new copy of the real vault without asking.
7. **Nothing from the real vault goes in the public plugin repo**: no project names, note text or this spec.
8. **Only Nathan releases the plugin, changes the real template or turns on real-vault writes.**
9. **The dev build can only reach the test Obsidian.** It runs `obsidian-cli` with the test `HOME`, and test Obsidian is started with that same `HOME` (a wrapper, or a change to `scripts/test-obsidian.sh`). It may launch only the test instance with the test profile, never plain Obsidian. If the test `HOME` or profile is not configured, it refuses to make any call.

## 3. Platform and code

- Target macOS 15. Build with **Xcode 16.4** (the Mac runs 15.5 and will not be updated).
- Swift. **AppKit** for the main window, lists and quick-add panel. SwiftUI is fine for Settings.
- Standard AppKit controls, fonts, colours and light/dark mode. No custom web-like styling.
- Core logic (transport, snapshot models, queue, date parsing, key bindings) in a local Swift package, separate from the app target, so it is testable and reusable.
- Sign with Nathan's free Personal Team so permissions survive rebuilds.
- Two builds: release (`Purist`) and development (`Purist Dev`), with separate bundle IDs, settings, queue and spool. The dev build never registers ⌘⇧Space (the macro still owns it) and only opens the test vault.

## 4. Talking to Purist

The protocol exists: see `src/obsidian/bridge.ts` and `src/data/apiTypes.ts`.

- CLI: `/Applications/Obsidian.app/Contents/MacOS/obsidian-cli`. Run directly, no shell:
  `vault=<name> eval code=void app.plugins.plugins.purist.bridge.run("<spool base64url>","<id>")`
- Spool: `~/Library/Application Support/<bundle id>/spool/`, mode 0700, files 0600, never inside the vault.
- ID: 32 lowercase hex. Write `<id>.request.json` by temp file and rename. Fields: `protocol`, `id`, `vaultPath` (real path), `startBy` (now + 5 s), `readOnly`, `method`, `device`, `params`.
- Read `<id>.started.json` and `<id>.response.json`. Watch the folder or poll every 25 ms. Delete all files after.
- **Ignore the CLI's output and exit code.** It exits 0 on failure.
- One request at a time.
- Before writing a request file, save its ID and state `sending` in the disk queue.
- On relaunch, resolve every `sending` ID from its response file, started file or `requests.state` before sending anything else. Only then clean up its spool files.
- Hold later writes while an earlier one is unresolved (backend spec section 8).
- `read_only` leaves queued items waiting; it does not move them to Needs attention.
- No started file by `startBy` + 1 s: never ran, safe to retry.
- Started but no response within 15 s (40 s for project creation): for writes, ask `requests.state` if the `instance` is unchanged. Otherwise the result is **unknown**. Never retry it.
- Delete stale spool files the queue no longer needs.

Each Mac needs Obsidian's **Command line interface** setting on.

### Staying current

Read `snapshot` on launch, on activation, after every change, every 30 s while a window is visible, and shortly after vault files change (FSEvents, debounced; this also catches LiveSync). Skip redraws when the data is identical. Keep the last snapshot on disk, show it at once on launch, and label it with its read time when Obsidian is unreachable. After midnight, mark it out of date.

## 5. Plugin changes

Work on a branch in the plugin repo. Every write shares the one write queue. Task and list-line writes go through `runTransaction`, property writes through the plugin's existing property path, and each returns a `changeId` that can be undone. Exceptions:

- **Create project:** undo trashes the note only if unchanged; otherwise refuse and explain.
- **Rename project:** undo renames it back if there is no clash.
- **Perspectives and favorites:** no undo. Confirm before deleting a perspective.

The API never opens a window, except that `ui.open` focuses Obsidian. Existing API calls and in-Obsidian behaviour stay compatible (the Go server depends on them). Verify each gap in the code before building it.

| Need | Change |
|---|---|
| Task notes | `tasks.add` accepts note lines; `tasks.edit` can replace a task's plain note lines without touching subtasks |
| Position | `tasks.add` and a move can go before, after or under a given task |
| Move to Inbox | A move currently requires a live project. Accept the Inbox as a destination |
| Read-only mode | Add `lists.headings` and `ui.open` to `READ_METHODS`, or both fail while changes are off |
| Views | `views.projects` covers live projects only. Provide views for someday (and other non-live) projects, so go-to-project, search and jump work. For tasks with no view (excluded folders), open the note in Obsidian |
| Context tags | Check whether snapshot tags cover open tasks only. If so, also return every known context subtag |
| Settings | Return the effective settings (after `loadSettings` defaults) from `status` or `snapshot` |
| Uncomplete | `tasks.uncomplete` restores a completed task and the subtasks closed with it. For a repeating task, also remove the generated next occurrence if unchanged; if it changed, keep it and say so. Do not rely on `changes.undo`, which fails when neighbouring lines changed. `tasks.complete` must return what is needed to do this |
| Uncancel | The same for cancelled tasks |
| Several tasks | Complete, cancel, delete, move and edit accept several refs, with **one** `changeId` and no partial result |
| Someday | Add and move accept `someday` projects (configurable). They stay out of the sidebar |
| Lists | `lists.headings` and `lists.append` (plain line at the end of a note or of a heading's section) |
| New project | `projects.create` with name, status, area, parent, sequential, order. Uses the existing QuickAdd and template-answers flow. Never prompts. Check it does not steal focus |
| Turn into project | Accept parent and sequential too |
| Project properties | `projects.update`: status, start, due, sequential, area, parent, order. Refuse parent cycles. Changing a project's area also updates its descendants |
| Rename | `projects.rename`, updating links (including `parent`). Refuse clashes with `project_exists`. Must not show Obsidian's "update links?" prompt |
| Order | New `order` property (name is a setting). Purist sorts by it, unordered projects after, alphabetically. Renumber with gaps of 10 |
| Areas | The snapshot lists every area used by a project of any status (ignoring null), not only live ones |
| Favorites | `favorites.set` |
| Open in Obsidian | `ui.open` with path and optional line, focusing Obsidian |
| History | Undo history large enough for multi-task work (at least 200) |

Undo history lives in memory, so it is lost when Obsidian restarts. Say so when ⌘Z cannot act.

`npm test` and `npm run build` must pass. Add tests for every new write.

## 6. Quick add

### Panel

- Global shortcut, default **⌘⇧Space**, changeable. Opens a floating panel without bringing up the main window, even while the app is hidden (⌘H), over any Space, including full-screen apps.
- **Stays in front until added or dismissed**, so Nathan can copy from other apps and paste in. The shortcut refocuses it.
- Opens instantly from the cached snapshot.
- All fields always visible, in this Tab order: **Task, Project, Start, Due, Scheduled, Repeat, Note, Priority, Flag**. Task is focused on open.
- Flag means Tasks priority `high`. ⌘⇧L toggles it. Priority menu has all levels.
- Dates accept what the macro's `parseDate` accepts (`today`, `tom`, `+3`, `2w`, weekday names, `12/18`, `dec 18`, ISO). Port it with tests. Show the resolved date under the field; block saving an unreadable one.
- Repeat takes Tasks wording (`every week`, `when done`).
- `#` in Task autocompletes only subtags of the Purist tag parent (`context`), inserting `#context/x`. Other typed text is left alone.

### Project search

Empty means Inbox. Active and ongoing projects together, then on-hold, then someday, each ranked by match quality; on-hold and someday dimmed and labelled. Completed and dropped are hidden. Every typed word must match; names starting with the text rank first.

**Lists:** notes chosen in Settings also appear, labelled "List". Text is added as a plain line, optionally under a heading picked from the note. Dates, priority, repeat, flag and note are disabled.

### Keys

| Key | Does |
|---|---|
| ↩ | Add everything and close. In Note it is a new line |
| ⌘↩ | Add everything and close, from any field |
| ⇧↩ | Stack this task and start another |
| Esc | Close an open autocomplete; else leave the field (to the stack if there is one); else discard and close. An empty panel closes at once |
| ⌘Z (on an empty, just-opened panel) | Restore the discarded tasks |

### Stacking several tasks

Stacked tasks show above the form with name, project, due date and flag. ↑/↓ move between them, ↩ opens one for editing, and ⇧↩ commits the edit. **Nothing is sent until the whole panel is added.** The draft and stack are saved to disk as they change. Discarding removes all of them.

### Sending

- On open, ping Purist in the background. No healthy answer in about 1 s: coloured border and a short note saying why (not running, CLI off, plugin missing, slow). Typing and saving still work.
- On save, write each task to a disk queue with its own ID, then close. Send in order. Handle each result separately.
- If Obsidian is not running, launch it without taking focus, then send.
- Never started: keep and retry with increasing delays.
- Rejected, or unknown: move to **Needs attention**, showing what was typed and why. Retry is manual and is a new request. For unknown, ask Nathan to check first.
- Show failures as a Dock badge, a Mac notification and a banner in the app.

## 7. Main window

A normal Dock app. Closing the window leaves it running so the shortcut works; ⌘Q quits. Opens at login (setting). Optional menu bar item, **off by default**, with quick add and jumps to projects and perspectives. Multiple windows and tabs, toolbar, menus, right-click actions.

### Purist parity

Match the plugin's behaviour and use its README as the checklist: sidebar (Inbox, Upcoming with its overdue and today pills, favorites, perspectives, tags, projects by area), views from the snapshot's `views`, subtasks and disclosure state, inherited dates (italics, warning marker), dimming, on-hold and stalled markers, due projects in Upcoming, confirmations for closing or deleting subtasks, cancel, delete, turn into project, Process Inbox (including its keys and all its actions), perspective editor with preview, undo, and jump to the line in Obsidian.

Offline: the cached lists are readable. Only quick adds and completions queue; other actions are disabled with the reason.

The name of the project or view is above the list, not in the toolbar. A project's name can be selected, by clicking it or with ↑ from the first task, and the inspector then shows the project. Clicking an empty place deselects everything. D, S, E and ⇧A act on it. The toolbar is one bar across the window: the sidebar button, and in Upcoming its view settings, on the left, and everything else on the right. Links in titles and notes open with a click: a project here, any other note in Obsidian, an address in the browser.

### Rows stay put

Completed, cancelled or edited tasks **stay where they are** until ⌘K or leaving the view, even if they no longer belong. Completed show ticked; others that no longer belong show slightly faded. Space on a ticked task uncompletes it. Deleted tasks vanish at once. A refresh must keep these rows, the selection and any field being edited.

### Side inspector

A panel down the right side; ⌥⌘I, the toolbar button or dragging its divider hides and shows it. One field per line, and the note takes the height that is left. Selecting never expands or moves rows.

- **Task:** title, project, priority, start, due, scheduled, repeat, note, plus a go-to-project button.
- **Several tasks:** differing values show "Multiple". Changing a field applies to all, with one ⌘Z. Title and note need a single selection.
- **Project** (selected in the sidebar or by its name above the list): name, status, start, due, sequential, area, parent.

### Creating tasks

| Where | ↩ | ⇧↩ | ⌘↩ |
|---|---|---|---|
| Task list | New task below | New task above | Edit title, all text selected |
| Sidebar, project | New project | New project | Rename |
| Sidebar, area | New project in area | Same | |
| Inspector | Save, return to the list | | |

In the inspector's Note field, ↩ is a new line and ⌘↩ saves.

⌥↩ equals ↩. A new task is typed inline; leaving it empty creates nothing. In Upcoming, tags and perspectives it goes into the selected task's note, after its subtree (above for ⇧↩), and stays visible until clean-up. With nothing selected it goes to the Inbox.

### Projects

- Created instantly, no form. Name is typed inline in the sidebar; Esc before naming cancels.
- From a project: a sibling with the same area and parent. From an area (↩ or its **+** button): top level in that area. No global **+**.
- Defaults from Settings: status `active`, sequential on.
- Drag beside a project to make it a sibling, onto one to make it a child, onto an area to move it there. Area, parent and order update. One ⌘Z undoes a drag.

### Dragging tasks

Onto a project or Inbox moves them. Within a project or Inbox view, dragging reorders or nests under a task. Sorted views do not reorder.

## 8. Keyboard shortcuts

**Every shortcut is changeable in Settings**, with a warning on conflicts. Single keys act only when not typing. Nathan expects to tune these, so keep them in one table in code.

| Key | Action |
|---|---|
| ↑ ↓, ⇧↑ ⇧↓ | Move, extend selection |
| ← → | Close / open subtasks or projects |
| Space | Complete / uncomplete |
| ⌘K | Clean up |
| Esc | Field or inspector -> task list -> sidebar (on the current view or project) |
| Tab | Cycle sidebar, list, inspector |
| 1 / 2 / 3-9 | Inbox / Upcoming / favorites in order |
| ⌘O | Jump to a project, tag or perspective |
| / | Go to the search field in the toolbar: search open tasks, go to where the result lives and select it |
| A | Go to the task's project |
| ⇧A | Open its note in Obsidian |
| D / S / ⇧S | Due / start / scheduled |
| R | Repeat |
| E / ⇧E | Edit title / note |
| C or ⌘N | New task |
| M | Move |
| F / ⇧F | Flag / priority |
| X | Cancel |
| ⇧X | Skip a repeating task to its next date |
| ⌘⌫ | Delete |
| Z | Process Inbox |
| ⌘Z / ⇧⌘Z | Undo / redo where supported (undo is required, redo is not) |

## 9. Settings

- Vault (folder picker). Projects folder, Inbox, headings, properties and statuses come from Purist's settings (`<vault>/.obsidian/plugins/purist/data.json`); take the effective values from the API (the file only as a fallback, since it can lack keys) and show them read-only with "change in Purist".
- Quick-add shortcut and optional open-window shortcut (unset).
- List notes for quick add.
- Default project status and sequential.
- Include someday projects in quick add (on).
- Key bindings.
- Open at login; menu bar item.
- **Allow changes to this vault** (off until Nathan turns it on; sends `readOnly: true` while off).

## 10. Performance targets

- Panel visible and typeable within 150 ms of the shortcut, with Obsidian closed or busy.
- Project search updates within a frame while typing.
- A change shows in the list at once (optimistically), and is corrected if refused.

## 11. Testing

- Unit tests for the package: protocol states, queue and retry rules (including unknown), date parsing, search ranking, rows-stay-put logic.
- Integration tests against the test Obsidian, comparing snapshot views and vault contents before and after.
- **UI tests take over the keyboard and screen.** Never run them while Nathan is working; batch them and ask.

## 12. Stages

Commit at the end of each. Keep `PROGRESS.md` with what is done, choices made and what needs Nathan.

**0. Checks.** Nathan installs Xcode 16.4 (from developer.apple.com/download/all) and signs in. **STOP.** Nathan quits Obsidian.
- Does running the test Obsidian and the CLI with a separate, short `HOME` give them their own `~/.obsidian-cli.sock` (socket paths are limited to about 104 bytes)? With permission, reopen the real Obsidian and confirm calls still reach only the test one. If isolation fails, build against a fake bridge with recorded responses and batch live tests for when Obsidian is quit.
- Bridge speed with Obsidian hidden or covered, and against a synthetic vault of real size (about 80 projects).
- Does a CLI call launch Obsidian when it is closed? Adjust the health check to suit.
- *Done when:* results are in `PROGRESS.md`.

**1. Plugin API** (section 5). *Done when:* new calls pass unit and test-vault tests, and existing tests still pass.

**2. Transport and reading.** Package, bridge client, snapshot, cache, Settings basics. *Done when:* every view in the app matches Purist in the test vault.

**3. Quick add** (section 6). *Done when:* tasks, stacks and list lines land correctly; with Obsidian quit, nothing is lost or duplicated; killing app or Obsidian mid-send never duplicates.

**4. Task work.** Lists, inspector, shortcuts, rows-stay-put, multi-edit, undo, drag. *Done when:* each action leaves the test vault as Purist would, and undo restores it byte for byte.

**5. Projects.** Create, rename, properties, nesting, order. *Done when:* links and properties are correct after each, with no Obsidian pop-ups.

**6. Parity.** Process Inbox, perspective editor, favorites, search, menu bar, login item, notifications. *Done when:* every README feature is ticked off in `PROGRESS.md`.

**7. Real vault.**
- **STOP.** Nathan merges and releases the plugin, and updates it through BRAT.
- **STOP.** Nathan turns on the CLI on each Mac (it appears to be off on the Mac Studio).
- **STOP.** Show Nathan the project template change (see the plugin README, "Letting a project template take answers"; keep his status and area lists). He approves it and turns on "Project template accepts answers from the API".
- Run read-only and compare views with Purist.
- **STOP.** Nathan turns on changes. Then he retires the macro and the app takes ⌘⇧Space.

Also set up the MacBook Air (macOS 15 or later). A copy of a Personal Team build may not run there, so check; building on that Mac may be simpler.
