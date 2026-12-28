# Progress

| Stage | State |
|---|---|
| 0. Checks | **Done** |
| 1. Plugin API | **Done** |
| 2. Transport and reading | **Done** |
| 3. Quick add | **Done**, except a look at it in front |
| 4. Task work | **Done**, except a look at it in front |
| 5. Projects | **Done**, except a look at it in front |
| 6. Parity | In progress |
| 7. Real vault | Waits for Nathan |

## Needs Nathan now

Nothing is blocking. One bug to know about, in Purist itself (0.1.11, not fixed): in Upcoming, clicking a due project's triangle does nothing, though the README says it lists the project's tasks. `ViewState.content` never passes `isKeyOpen`, so it always stays closed. The Mac app does what the README says.

## Stage 0 results (2026-12-28)

Nathan installed Xcode 16.4 and quit Obsidian, so the live checks were run.

| Question | Answer |
|---|---|
| Does a separate `HOME` give the test Obsidian its own socket? | **Yes.** The test one is at `~/.purist-test-home/.obsidian-cli.sock`. `~/.obsidian-cli.sock` was not created |
| Do calls reach the test vault? | **Yes.** With the test Obsidian quit, a call fails and does not reach anything else |
| Do both work side by side? | **Yes** (Nathan allowed reopening the real one). With both open, every test call reached `test-vault`, even with no vault named, and asking for the real vault by name gave "Vault not found". Quitting the test one left the real socket in place, and later test calls failed |
| Does opening Obsidian normally work while the test one is open? | **No.** macOS treats them as one app, so the Dock or `open -a` only brings the test one forward. Quit the test one first, or use `open -n -a Obsidian` |
| Does a CLI call launch Obsidian? | **No.** It prints "The CLI is unable to find Obsidian" and exits 1 in about 60 ms |
| Is it safe to start the test Obsidian with the normal `HOME`? | **No.** Obsidian's code deletes whatever socket is there when it starts and when it quits. `scripts/test-obsidian.sh` used the normal `HOME` until now |
| Does a socket mean the CLI is on, or Obsidian is ready? | **No.** The CLI setting is checked on each call. See the pop-up below for the one call that hung |

The test vault's notes were unchanged afterwards.

### "Keychain Not Found" pop-ups (fixed 2026-12-28)

Nathan saw this about four times. An earlier version of this file wrongly said none had appeared.

- **Cause:** the test `HOME` has no login keychain, so macOS asked about it on every test launch. Obsidian hangs until it is answered, which is also why one early call took 19 s and then failed.
- **Fix:** `scripts/test-obsidian.sh` now passes `--use-mock-keychain`. It is the only place that starts a test or synthetic Obsidian. The dev app must pass it too.
- **Checked on the next launch:** no pop-up window in 16 s, none of the keychain errors every earlier launch logged, and the first call took 35 ms. The synthetic vault has not been relaunched since, but uses the same script.
- **Real keychain:** the log shows the pop-up's reset ran for the test `HOME`. The real login keychain is intact: still the default, not renamed or replaced. Nothing was changed by hand.


### Bridge speed

20 read-only calls each, in ms: median / slowest. Plugin 0.1.10 on `test-vault`, 0.1.11 on the synthetic vault; Obsidian 1.15.1 on `test-vault`. The synthetic profile started on the app's bundled version.

| Window | `status`, test vault | `snapshot`, test vault (150 KB) | `status`, synthetic | `snapshot`, synthetic (741 KB) |
|---|---|---|---|---|
| Visible | 35 / 60 | 46 / 57 | 34 / 60 | 89 / 106 |
| Covered | 34 / 62 | 44 / 60 | 34 / 62 | 444 / 631 |
| Hidden | 34 / 63 | 100 / 163 | 34 / 56 | 87 / 93 |
| Minimised | 34 / 62 | 44 / 48 | 34 / 60 | 87 / 91 |

The slow covered snapshots came right after the cover window was made, and the hidden and minimised ones that followed were fast, so the cause is not established. Even the slowest is well inside the limits.

### What this means for the app

- Health check: a fast failure means not running. A `status` answer within 1 s means healthy. No answer means loading or slow, so keep waiting items queued.
- After launching Obsidian, keep pinging until `status` answers before sending any write. A pop-up in Obsidian can stall it for any length of time.
- When the dev app launches the test Obsidian, it must pass `--use-mock-keychain`.

## Stage 1 results (2026-12-28)

Every row of the table in section 5 of the spec is built, on the plugin's local branch `mac-app-api`.

- **Checks:** 385 unit tests pass, and the build has 0 errors. `scripts/e2e-bridge.mjs` makes 78 checks over the real CLI and file bridge in `test-vault`: each kind of change, no pop-up at any moment, and each undo restoring every note byte for byte.
- **Not tested live:** `ui.open` (it takes the focus), and the older server-driven `e2e` scripts, which were not re-run.

What the calls do where the spec left room:

| Call | Choice |
|---|---|
| Notes | `tasks.edit` needs `notesWere`, the text the app started from, and refuses if the notes changed since |
| Reopening | `complete` and `cancel` return `closed`. The app sends it back to `uncomplete` or `uncancel`. A next occurrence that was changed is kept, and the message says so |
| Someday and other unlisted projects | Their views are in `views.otherProjects`, so `views.projects` still means the listed ones for the Go server |
| Project place | `place` (`before`, `after` or `last`) renumbers only when there is no room between neighbours |
| Parent | Moving a project under a parent also gives it the parent's area |
| Rename | Obsidian asks about links unless its setting says always. The plugin answers "always" for that one call and leaves the setting alone |
| Creating | QuickAdd opens the new note in Obsidian, replacing what was there. The plugin now puts back what was open |

## Stage 2 results (2026-12-28)

- **Every view matches Purist.** `scripts/compare-views.mjs` lays out each view in a real app window that is never shown, and reads the same views off Purist's own screen in the test Obsidian. All 168 match (84 views, closed and with everything opened, 703 rows), and so do the 73 sidebar items. It compares titles, details, notes, order, depth and dimming.
- **30 unit tests** in `Core` cover every protocol outcome, the checks that keep the dev build on the test Obsidian, following tasks between refreshes, and the cache.
- A note changed on disk showed up in the app about 0.9 s later.
- The dev app has been run in the background only. How it looks and behaves in front has not been checked by hand.

How it is put together:

| Part | What |
|---|---|
| `Core/` | Swift package: bridge client, models, cache, list and sidebar layout. No UI |
| `App/` | The AppKit app. Debug builds "Purist Dev", Release builds "Purist" |
| Release build | Refuses every call until stage 7 |
| Plugin | The snapshot now also gives each task's direct subtasks and own notes, and its links and tags already picked out, so the app reads no Markdown |

## Stage 3 results (2026-12-28)

`scripts/quick-add-test.mjs --with-obsidian-restarts` drives the real panel with made-up key events, never shown, and checks the notes in `test-vault`. 17 of 17 checks pass:

- Tasks with every field, stacks, edits to stacked tasks and list lines land once each and in order.
- App killed while typing: the draft and stack are there when it opens again.
- App killed at 8 moments during sending (0 to 120 ms in): exactly one copy each time.
- Obsidian closed: tasks wait on disk, the app starts the test Obsidian, and each lands once.
- App and Obsidian both killed during sending (3 times): one copy in the vault each time, and listed under Needs attention because nothing could confirm it. Never sent again by itself.

**Not checked, because it needs the screen and keyboard:** the global shortcut, the panel over full-screen apps and other Spaces, opening within 150 ms, the suggestion list's position, notifications, and that starting Obsidian does not keep the focus. These are batched for when Nathan says the Mac is free.

| Part | Choice |
|---|---|
| Shortcut | The dev build uses ⌃⌥⌘Space and refuses ⌘⇧Space |
| Changes switch | On in the dev build, which can only reach the test vault. Off in the real one. While off, tasks wait in the queue |
| ⌘W | Hides the panel and keeps the draft |
| Dates | Worked out when typed, so "tomorrow" does not move if the task waits past midnight |
| Old tasks | One that has waited 29 days goes to Needs attention instead of being sent |

## Stage 4 and 5 results (2026-12-28)

Built and tested together, because the sidebar, inspector and undo are shared.

`scripts/window-test.mjs --offline` drives a real main window with made-up key events, never shown, on its own notes in `test-vault`. 75 of 75 checks pass. Each looks at the notes on disk after an action, then presses ⌘Z and compares **every note in the vault byte for byte**.

- **Tasks:** complete, reopen, cancel, delete, flag, all dates, repeat, title, note, move, drag, nest, new tasks above, below and beside subtasks, several at once, two quick changes in a row.
- **Rows stay put:** finished, moved and edited tasks keep their row until ⌘K.
- **Projects:** create beside or inside an area, rename with links, drag onto a project, an area or between siblings, due date.
- **Offline:** lists can be read, a completion waits and lands once Obsidian is back, and other changes say why they can't be made.
- 61 unit tests pass.

**Not checked:** real mouse dragging (the test calls what a drop calls), menus, and how it looks and feels in front. Pop-ups were watched for in stage 1 for the same calls, not again here.

| Part | Choice |
|---|---|
| ⌘N | New task, as the spec's key table says, so Quick Add in the File menu has no key of its own |
| ↑ ↓ | The only main-window keys that can't be changed |
| New project | Purist sorts it by name. It is not given an order number, because that would mean writing numbers into its siblings too |
| Text that could not be saved | A title, note or new task that Purist refuses goes to Needs attention. So does anything half-typed when the app was cut off |
| Unreadable date | The field keeps the keyboard until it is fixed or Esc is pressed |
| Undo | One list for the whole app, quick adds included. The Edit menu names what is next |

## Tools

| Script | Does |
|---|---|
| Plugin repo `scripts/test-obsidian.sh` | Starts the test Obsidian with its own profile and `HOME` |
| Plugin repo `scripts/test-cli.sh` | The only way to call the CLI in development |
| Plugin repo `scripts/e2e-bridge.mjs` | Tests every new API write and its undo in `test-vault` |
| Plugin repo `scripts/test-env.sh` | Shared checks. Both scripts refuse the real `HOME`, the real profile, any vault that is not a test one, and socket paths that are too long |
| `scripts/make-synthetic-vault.mjs` | Builds `.synthetic/` (git-ignored): 80 invented projects, 1,140 open tasks, 1,500 other notes |
| `scripts/synthetic-env.sh` | Points the test scripts at the synthetic vault |
| `scripts/build.sh`, `scripts/b.sh` | Build the app into `.build/`. `b.sh` prints only errors |
| `scripts/configure-dev.sh` | Points "Purist Dev" at the test Obsidian. Without it the app makes no calls |
| `scripts/compare-views.mjs` | Compares every view in the app with Purist's screen |
| `scripts/quick-add-test.mjs` | Live quick-add test. `--with-obsidian-restarts` also quits and kills the test Obsidian |
| `scripts/window-test.mjs` | Live main-window test. `--offline` also quits the test Obsidian |
| `scripts/bridge-timing.mjs` | Times read-only calls with the window visible, covered, hidden and minimised. |

The refusals were tried, except the wrong-vault-in-profile check and the already-running check. 

## Choices

- Plugin work is on the local branch `mac-app-api`, not pushed.
- **CLI output:** the spec says to ignore it, but the panel must say why Purist can't be reached. The app will use the output only to word that reason, never to decide whether a request ran.
- **Launching Obsidian:** the test and real Obsidian are the same app, so the dev build will start the program directly with the test `HOME` and profile. It will never use the bundle ID or `obsidian://` links, which could open the real one.
