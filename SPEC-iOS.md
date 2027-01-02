# Purist for iOS: build spec

Version 1. Owner: Nathan. Written 2027-01-01 against plugin 0.2.4, Mac app 0.2.4 and the current `Purist-backend` main.

**For Claude Code:** build in the stage order in section 11. Stop only at the points marked **STOP**. Read `SPEC.md` and `PROGRESS.md` (the Mac app) and `Purist-backend/docs/client-rules.md` first. If code contradicts this spec, record it in `PROGRESS-iOS.md`, choose the sensible option and carry on, unless the choice risks Nathan's notes. Then stop and ask.

## 1. What this is

A native iOS app with everything the Mac app does that makes sense on a phone, plus a share extension and a customizable bottom bar. OmniFocus is the reference: **when this spec is silent, do what the Mac app does for behaviour and what OmniFocus does for iPhone interaction.**

```
Purist iOS (SwiftUI) -> HTTPS over Tailscale -> purist-server (Mac mini) -> Obsidian CLI -> Purist plugin -> Tasks -> vault
```

## 2. Rules that must always hold

1. **Purist (the plugin) owns every task rule.** Neither app nor server parses task Markdown, runs a query or decides what is in a list.
2. The app never reads or writes vault files.
3. **Never do a change twice.** One `Idempotency-Key` per user action, kept across automatic retries.
4. **Never lose typed text.** Anything queued or half-typed is on disk until saved or deliberately discarded.
5. **No failure is silent.**
6. Development uses the test vault only, never the real one.
7. Nothing from the real vault, and no server address or token, goes in a public repo.
8. Only Nathan releases the plugin and turns on real-vault writes.

## 3. Platform and code

- **Minimum iOS 18**, so older phones work. iPhone and iPad.
- Starts on the **Mac Studio with Xcode 16.4**. Later builds may use the newest Xcode on the MacBook Air. The code must build with both.
- Lives in `purist-mac` as a **separate Xcode project** (`iOS/`), sharing `Core/`. The Mac app and its release script must keep working.
- Free Personal Team signing for now. Installs expire after 7 days. Nathan pays for membership only if that becomes a problem.
- **SwiftUI for everything possible.** UIKit only where SwiftUI cannot do the job; note each case in `PROGRESS-iOS.md`.

### Making `Core` portable

- Add `.iOS(.v18)` to `Package.swift`.
- Put `Launcher`, `VaultWatcher`, `Instance`, `NoteFinder` and the CLI/spool parts of `Bridge` behind macOS-only code (or move them to a Mac target).
- `Store` and `Outbox` use `Bridge` directly. Extract a transport protocol (read, write, settle an unknown outcome) with two implementations: the existing CLI bridge and a new HTTP client.
- Reuse models, outbox, actions, date parsing, quick add, search ranking, rows-stay-put and process queue. Do not copy them.
- Mac tests must still pass on Xcode 16.4 after each change.

## 4. Looks and feels like iOS

- Standard SwiftUI navigation, lists, sheets, menus, swipe actions, toolbars and pickers.
- System colours only, SF Symbols, Dynamic Type, light and dark mode, VoiceOver labels.
- Overdue is system red; due soon is system orange or yellow, matching what the Mac app marks.
- No custom chrome, custom fonts or drawn-from-scratch controls. Standard components also pick up newer system styling when built with a newer SDK. A build from Xcode 16.4 shows the older design on iOS 26 and later; that is expected.

## 5. Navigation

### iPhone
- A `TabView`: **Home** (fixed, first) plus up to **four** slots.
- A slot holds Inbox, Upcoming, a perspective, a project or a tag.
- Home is the full sidebar: Inbox, Upcoming with overdue and today counts, favorites, perspectives, tags, projects by area with their markers, Needs Attention and Settings. Search and jump are here.
- **Settings > Tab Bar** adds, removes and reorders slots. Saved in `UserDefaults`, per device, never synced. Default: Inbox, Upcoming.
- A slot whose target no longer exists is hidden and flagged in that screen. A renamed project should follow if it can be matched.
- A floating add button sits above the bar on every list.

### iPad
- `NavigationSplitView`: sidebar, list, task details. It fills the screen and handles rotation and resizing. The tab bar setting does not apply at regular width.
- No extra keyboard shortcuts, drag and drop between columns or multiple windows.

## 6. Tasks and projects

Parity checklist is the table "Every README feature" in `PROGRESS.md`, minus menu bar, login item, global shortcut, custom key bindings and multiple windows.

- **Tap the circle** to complete or reopen. **Tap the row** for details (sheet on iPhone, third column on iPad).
- **Swipe leading:** due date, flag. **Swipe trailing:** move, delete. Long press for the full menu, including cancel, skip, turn into project, add below, move under, open in Obsidian.
- **Select** mode for several tasks: complete, cancel, move, delete, edit dates, with one undo.
- **Rows stay put:** finished and edited rows remain until Clean Up or leaving the view.
- Subtasks, notes, disclosure, inherited dates (italic, warning), dimming and crumbs as on Mac.
- Details edit title, project, priority, start, due, scheduled, repeat and note. Native date picker, plus the Mac's text date entry.
- Reorder within a project or Inbox with list reordering. Nesting uses "Move under...".
- Projects: create, rename, status, start, due, sequential, area, parent, order, favorite.
- Process Inbox: one task at a time with all eight actions and the Mac's order of fields.
- Perspective editor with live preview and errors. Confirm before deleting.
- Upcoming "show on start day" setting. Search and jump.
- Undo: a button after each change, plus shake to undo. Say why when it cannot.
- Confirmations for closing or deleting subtasks, as on Mac.
- "Open in Obsidian" uses an `obsidian://open` link to the vault on the phone. It opens the note, not the line.

## 7. Capture

### Quick add
A sheet with the Mac panel's fields and order: Task, Project, Start, Due, Scheduled, Repeat, Note, Priority, Flag. Task is focused. `#` completes context tags. Stacking several tasks and list notes work as on Mac (list notes are chosen in Settings). Drafts survive the app being killed.

An App Intent, **New Purist Task**, opens straight to it, for the Action button, Shortcuts and Siri.

### Share extension
- Accepts text, URLs and web pages.
- A small sheet: editable title (from the page title or text), the link or remaining text as the note, **Save** and Cancel. Always the Inbox.
- Save writes one file per item to an App Group folder **first**, then tries one send with that item's key, with a short timeout. Anything unsent is imported into the outbox when the app next opens. The key stops duplicates.
- The token is shared through a Keychain access group.
- Failures appear in the app under Needs Attention.

## 8. Connection and offline

- Settings: server address (`https://<name>.<tailnet>.ts.net`) and token (Keychain). A "Test connection" button reads `/v1/status` and explains what is wrong.
- Follow `docs/client-rules.md` exactly: `ETag`/`If-None-Match`, ordered queue, retry rules, `outcome_unknown` never retried, 29-day limit, Needs Attention.
- Offline: saved lists are readable; **only adds and completions queue.** Everything else is disabled with the reason.
- Refresh on open and return, after each change, on pull and every 30 s while visible.
- Show the last snapshot at once with its read time. After midnight, mark it out of date.
- Writes off on the server (`writesEnabled: false`): say so, keep queued items waiting.
- Tell Nathan how to turn on Tailscale's VPN On Demand.
- A badge on Home shows items needing attention.

## 9. Server work (`Purist-backend`)

The plugin already has these methods; the server exposes only some. Keep the server thin, with the same auth, idempotency, journal, logging rules (no task text) and `openapi.yaml` updates.

| Missing | Plugin method |
|---|---|
| Reopen completed and cancelled | `tasks.uncomplete`, `tasks.uncancel` (pass back `closed`) |
| Skip a repeat | `tasks.skip` |
| Projects | `projects.create`, `projects.update`, `projects.rename` |
| List notes | `lists.headings` (read), `lists.append` |
| Favorites | `favorites.set` |
| View setting | `settings.update` |

Also widen the existing routes to match what the Mac app sends. Check each against the plugin's `apiTypes.ts` and `api.ts` and the Mac's `Actions.swift`:

- Several refs for complete, cancel, delete, move and edit, with one `changeId` and no partial result.
- Note lines on add and edit (`notesWere` on edit), and a position (before, after, under) on add and move.
- Move to the Inbox and to someday projects.
- `parent` and `sequential` on turn into project.
- `lists.headings` counts as a read. Give project creation the longer timeout.

The snapshot is passed through as is, so the Mac's `Models.swift` should decode it. Test that. No `ui.open` route.

## 10. Testing

- Unit tests in `Core` for the HTTP transport: every error code, retry, replay, unknown outcome, ETag, share import.
- Go tests for every new route. Extend the e2e scripts: each write and its undo on the test vault, compared byte for byte.
- UI checks in the simulator on iPhone and iPad sizes. A dev server on the Mac Studio pointed at the test vault. Never run a second Obsidian on the Mac mini.

## 11. Stages

Commit at the end of each. Keep `PROGRESS-iOS.md` with what is done, choices made and what needs Nathan.

**0. Checks.** Can Xcode 16.4 install and run on Nathan's current iPhone and iPad? (Record their iOS versions. If not, develop in the simulator and install from the MacBook Air.) Do App Groups and a shared Keychain work with free signing? Note the free limit of 3 sideloaded apps per device. Is the Mac mini server running and reachable? **STOP** if any answer changes the plan.

**1. Server routes** (section 9). *Done when:* new and old tests pass and `openapi.yaml` matches.

**2. Portable Core and HTTP transport.** *Done when:* the Mac app still passes its tests and the new transport passes its own.

**3. Reading.** Settings, snapshot, cache, Home, every view, tab bar, iPad layout. *Done when:* views match the Mac app on the test vault.

**4. Capture.** Quick add, offline queue, share extension, App Intent. *Done when:* nothing is lost or duplicated with the server off or the app killed mid-send.

**5. Task work.** Section 6 except projects, Process Inbox and perspectives.

**6. Projects, Process Inbox, perspectives, favorites, search.** *Done when:* every parity item is ticked in `PROGRESS-iOS.md`.

**7. Real vault.**
- **STOP.** Nathan updates the server on the Mac mini, with writes off, and makes a token.
- Compare views with Purist for a few days.
- **STOP.** Nathan turns on writes (and "Project template accepts answers from the API" if project creation needs it).
- Try every write on one throwaway task and one throwaway project.

## Not in version 1

Widgets, notifications, Apple Watch, iPad extras, App Store release, several vaults.
