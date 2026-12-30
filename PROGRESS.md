# Progress

| Stage | State |
|---|---|
| 0. Checks | **Done** |
| 1. Plugin API | **Done** |
| 2. Transport and reading | **Done** |
| 3. Quick add | **Done**, and tried on screen |
| 4. Task work | **Done**, and tried on screen |
| 5. Projects | **Done**, and tried on screen |
| 6. Parity | **Done**, and tried on screen |
| 7. Real vault | **Waits for Nathan.** See the list below |

## Needs Nathan now

Everything that can be done without him is done, including the checks on screen (below). In this order:

1. ~~Merge and release the plugin.~~ Done: 0.2.0, installed on the Mac Studio. The other Macs still need the update.
2. **Turn on Obsidian's command line on each Mac.** It is on on the Mac Studio now.
3. ~~Change the project template and turn on its setting.~~ Done.
4. ~~The app reads the real vault with changes off, compared with Purist.~~ Done 2026-12-28, below.
5. ~~Turn on changes~~ (on since 2026-12-28), retire the macro, and record ⌘⇧Space for quick add in Settings. It is set to none until then, so the macro and the app never both answer.
6. **Three things to look at then**, because they could not be tried here: allow notifications when the real app asks, and see that one appears; quit Obsidian, add a task, and see that Obsidian starts without coming to the front; turn on Open at login and log in again.

### The project template change

**Done by Nathan in the real vault, 2026-12-28**, and checked line by line. His template asked its questions inside the `status` and `area` lines, not in a block at the top as an earlier version of this file said. Both questions now sit in a `<%*` block above the properties and use the app's answers when there are any. Made by hand, a project should still ask its questions as before; not yet tried in the real vault. "Project template accepts answers from the API" is still off.

### A bug in Purist itself

In Upcoming in Obsidian, clicking a due project's triangle does nothing (0.1.11, not fixed), though the README says it lists the project's tasks. `ViewState.content` never passes `isKeyOpen`, so it always stays closed. The Mac app does what the README says.

## Updates with Sparkle (2026-12-28)

- The Release build checks `appcast.xml` on the latest GitHub release. "Check for Updates…" is in the app menu. Purist Dev never updates.
- **Release with `scripts/release.sh <version>`** from a clean `main`, on the Mac Studio. It raises the build number, signs, zips, writes the signed appcast, then publishes if `gh` is signed in and otherwise says what to upload.
- **The private key is in the Mac Studio's login Keychain** and nowhere else. Without it installed copies cannot be updated. Never put it in the repo.
- Releases are signed with the free Apple Development certificate and are not notarized, so a downloaded first install needs Open Anyway.
- **Not tried yet:** an installed copy updating itself.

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
- **Older scripts, run later the same day on this branch:** `e2e.mjs` 63 of 63, `e2e-api` 27, `e2e-perspectives` 15, `e2e-project` 4 with the setting off and 31 with it on, `e2e-crash` 10. The server ones used a temporary copy of the backend that could only reach the test Obsidian. `e2e.mjs` first failed 4 checks, and failed the same 4 on the released 0.1.11: it read the task's title from before that became a text box, so the script was corrected.
- **Not run:** `ui.open` (it takes the focus) and `e2e-crash-obsidian.mjs`, which refuses to run while the real Obsidian is open.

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

## Stage 6 results (2026-12-28)

The Release build compiles, and holds none of the test code. It was not signed or opened.

`scripts/window-test.mjs --offline` now has 100 checks and all pass. `compare-views.mjs` still matches 168 of 168 views and the sidebar. 64 unit tests pass. Perspectives and favorites live in the plugin's settings, and the test left those exactly as they were.

**A bug found on the way:** shortcuts went by key position, and this Mac uses Colemak DHm, so D acted as S and so on. Letters now go by what they type, in any layout. The tests had the same mistake, and now press the key that really types each letter.

### Every README feature

| README feature | In the app | Checked by |
|---|---|---|
| Inbox, Upcoming and its red and yellow pills, perspectives, tags, projects by area | Sidebar | Comparison with Purist's screen |
| Stalled dot, on hold, not started, due soon and late | Sidebar | Comparison |
| Project order by number, then name | Purist's order | Comparison |
| Project status, start, due and sequential | Inspector, plus name, area and parent | Live test for name, due and drags. Status, start, sequential and area in the plugin's own test |
| Projects due in Upcoming, with their tasks | Upcoming. The triangle works here | Comparison |
| Subtasks, breadcrumbs, triangles, notes | Lists | Comparison |
| Inherited dates in italics, warning marker, dimming | Lists | Comparison |
| Completing and cancelling with subtasks, one undo, the setting that turns the question off | Space, X | Live test, with the setting on and off |
| Recurring tasks | Space | Live test |
| Select several, complete, move, cancel, delete, edit, add, open in Obsidian, undo | Keys, menus, right-click | Live test, except opening in Obsidian, which was checked in the plugin's test |
| Changing keys, with a warning when two clash | Settings, Shortcuts | On screen: recording, refusing, clearing and the warning |
| Process Inbox: all eight actions, title box, what is under a task, skipping, linked project first | Z, or the toolbar | Live test |
| Turn into project, new project from the move list | Process Inbox, right-click, M | Live test in Process Inbox and from M. Right-click does the same as M |
| Warning when other tasks depend on one | Before turning it into a project | Live test |
| Perspectives: query, group by, only available, live preview, errors | Editor window | Live test |
| Favorites: add, remove, reorder | Star, right-click, drag | Live test, and dragged on screen |
| Command: Move task at cursor | Not in the app. It is for the Obsidian editor | |

Beyond the README: search (/), jump (⌘O), menu bar item, open at login and notifications. Search and jump are in the live test. The other three were tried on screen, below.

| Part | Choice |
|---|---|
| Process Inbox | The next task shows at once while the last change is made. A task that can't be moved comes back with what was typed |
| Edit Details (⌘↩) | Goes to the date fields in the same window, instead of the Tasks pop-up. ↩ then saves and moves |
| Changes and turning into a project | Dates are saved to the task first. The title becomes the project's name |
| Perspective changed elsewhere | Nothing is replaced until Save is pressed a second time |
| Favorites | The app sends the whole list. The plugin keeps any it did not show because the note is missing |
| Show on start day | In the View menu. The plugin gained `settings.update` for it, which can change nothing else |

## On-screen results (2026-12-28)

Real key presses and mouse movements, with the dev app and `test-vault`. Times are from the key press to the panel being on screen and having the keyboard.

| Check | Result |
|---|---|
| Quick add from another app | 38 to 62 ms over ten opens. 62 to 96 ms for the first open after the app starts |
| With Obsidian closed, or frozen | 62 and 67 ms, with a note saying why. Both tasks were saved once |
| Over a full-screen app | Works. Not tried: a second ordinary desktop |
| Focus | The other app stays in front, and typing goes back to it after adding or closing. Nothing typed leaked into it |
| Obsidian starting | The test one was left in front. Fixed, below |
| Dragging | Tasks reorder, nest and move to a project. A project moves under another. Favorites reorder. Reordering and nesting a task, and moving a project, were undone, the project's note byte for byte |
| Recording a shortcut | A plain letter is refused, the new one works from another app and the old one stops |
| Menu bar item | Its menu is right, and a jump opens the app there |
| Open at login | macOS confirmed it was added, and it was turned off again. Not tried: logging in |
| A refused change | It waits in Needs Attention with the reason. **The notification and Dock badge were not seen**, because notifications are off for Purist Dev on this Mac |
| Right-click, Process Inbox, perspective editor, Settings | Opened and looked at |

What it found, all fixed:

- **Obsidian came to the front** when the dev app started it. macOS ignores a background app that asks to put another in front. The app now reopens what was there, for the first 5 seconds only. Obsidian still shows for about 0.15 s, twice. The real Obsidian is started another way, in the background, with the same safeguard, and **that way has not been tried**. If Obsidian itself was in front, nothing is reopened, so the dev build can never open the real one. That rule has a unit test.
- **With notifications off, a refused task could go unnoticed.** Needs Attention now opens by itself, over full-screen apps too, without taking the keyboard, and Settings says notifications are off.
- **After a crash, macOS asked whether to reopen windows,** and quick add did not work until that was answered. It no longer asks.
- **The + beside Perspectives moved away from the mouse,** so clicking it folded the section. It now follows the name.
- **Looks:** the suggestion list cut off its first row and the area names, the sidebar was too narrow for "Upcoming", and the perspective editor hid its last option.

## Stage 7, read-only (2026-12-28)

The Release build is in `/Applications/Purist.app` on the Mac Studio, signed, with the real vault chosen, changes off and no quick-add shortcut.

- **194 of 194 lists match Purist** (97 views, closed and fully opened, 484 rows), and so do the sidebar's counts, tags and projects.
- **How:** Purist's own view code worked out each list inside the real Obsidian, through one read-only call to `obsidian-cli`, without touching the open tab. The app's side is what it lays out from its saved snapshot. Titles, order, depth, dimming, notes and headings were compared, not how rows are drawn. That was checked in the test vault.
- **No file in the vault changed,** by checksum of all 440 files before and after.
- **Changed in the app for this:** the real build no longer refuses every call and uses the vault chosen in Settings. Changing the vault needs the app to be opened again, and it says so. Each change also carries "read only" if changes are off at that moment, as well as not being sent. The Core tests pass. The live tests in `test-vault` were not run again, because starting the test Obsidian takes the focus.

## Toolbar search, clickable links, quick add while hidden (2026-12-29)

- **Quick add brought up the main window** when the app was hidden with ⌘H: macOS brings a hidden app back when it shows any window that can hide. Quick add, its suggestions and Needs Attention now can't be hidden, so the app stays hidden. `"Purist Dev" --hidden` checks it, and shows windows for a moment.
- **Links did nothing** for two reasons. The table kept every click on a title to itself. And `ui.open` needs a note's whole path, while a link has only its name. The app now finds the file by looking through the names in the vault (`NoteFinder`), taking a note beside the task first, then the one with the shortest path.
- **Search** is in the toolbar. In a narrow window it is an icon, and / opens it out. The old search box is only used if the toolbar has no room for either. Not looked at on screen: where the results appear, and the pointing hand over links.
- Links in the inspector's note field are still plain text.
- **A project's name** is selected on arriving and whenever none of its tasks are, until an empty place is clicked. The inspector shows the project exactly while it is selected.
- **Upcoming** lists scheduled days. That is the plugin's rule (`upcomingSections`), so it needs plugin 0.2.1. A task due later is listed on both days. Once the scheduled day has passed, the task is under Today.

## Tools

| Script | Does |
|---|---|
| Plugin repo `scripts/test-obsidian.sh` | Starts the test Obsidian with its own profile and `HOME` |
| Plugin repo `scripts/test-cli.sh` | The only way to call the CLI in development |
| Plugin repo `scripts/e2e-bridge.mjs` | Tests every new API write and its undo in `test-vault` |
| Plugin repo `scripts/test-env.sh` | Shared checks. Both scripts refuse the real `HOME`, the real profile, any vault that is not a test one, and socket paths that are too long |
| `scripts/make-synthetic-vault.mjs` | Builds `.synthetic/` (git-ignored): 80 invented projects, 1,140 open tasks, 1,500 other notes |
| `scripts/synthetic-env.sh` | Points the test scripts at the synthetic vault |
| `scripts/release.sh` | Builds, signs and publishes a new version |
| `scripts/build.sh`, `scripts/b.sh` | Build the app into `.build/`. `b.sh` prints only errors |
| `scripts/make-icon.swift` | Makes every size of the app icon from `icons/purist-icon-v1.png`. Purist Dev keeps the plain icon |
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
