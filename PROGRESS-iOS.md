# Purist for iOS: progress

The spec is `SPEC-iOS.md`. Work is on the branch `ios-app` here and `ios-routes` in `Purist-backend`. Nothing has been pushed.

## Stages

| Stage | State |
|---|---|
| 0. Checks | Done, except what needs a phone (see "Needs Nathan") |
| 1. Server routes | Done |
| 2. Portable Core and HTTP transport | Done |
| 3. Reading | Done |
| 4. Capture | Done, except on a real phone |
| 5. Task work | Done |
| 6. Projects, Process Inbox, perspectives, favorites, search | Done. Opening in Obsidian is checked only in part: see the table below |
| 7. Real vault | **STOP.** Nathan's |

## Stage 0: checks (2027-01-01)

| Question | Answer |
|---|---|
| Xcode 16.4 and the iPhone | The iPhone (iOS 27.3) is newer than Xcode 16.4 supports, so development is in the simulator (iOS 18.5) and installing is from the MacBook Air. Installing has **not been tried**: the phone was not connected |
| iPad | None was connected, so its version is **not known** |
| App Groups and shared Keychain with free signing | **Not tested.** Xcode on the Mac Studio has no Apple account, so it can't make a profile. Both work in the simulator |
| Free signing limits | Three sideloaded apps per device, and each install runs for 7 days |
| Server on the Mac mini | The Mac mini is on Tailscale, but nothing answers on HTTPS yet. That is stage 7 |

None of these changes the plan, so there was no stop.

## Stage 1: server routes

In `Purist-backend`. `go test -race ./...` passes, `scripts/check-openapi.rb` finds 0 problems in 18 real responses, `scripts/e2e-routes.mjs` passes 66 of 66 with the vault byte for byte as before, and the plugin's own `e2e-api`, `e2e-perspectives` and `e2e-project` still pass.

| Part | Choice |
|---|---|
| Checking a body | The server checks the names and kinds of fields and passes the body on as it came, so "missing" and "null" still mean different things to Purist |
| Size of a request | 1 MiB for routes that take several tasks, 64 KB for the rest |
| `scripts/dev-server.sh` | Runs the server against the test Obsidian only. Changes are off unless `--writes` is given |

## Stage 2: Core and transport

`swift test` passes 97 tests. The Mac app still passes its live tests: 12 of 12 for quick add and 134 of 134 for the main window.

| Part | Choice |
|---|---|
| Shape | `Transport` is a protocol with two implementations: `Bridge` (Mac only) and `HTTPClient`. `Outbox` and `Store` know only the protocol |
| One key per action | The key is saved with the change and used for every automatic try. "Try Again" in Needs Attention is a new action with a new key |
| No answer | A lost connection or a timeout is not "it never ran". The same change is sent again with its key until the server says. A change that can't wait is tried for 90 seconds and then goes to Needs Attention as unknown |
| `read_only`, `unauthorized` and 503 after a lost answer | They don't prove the earlier try never ran, because the server says them before it looks the key up. So the change stays open |
| Another token or address | The server remembers keys per token, so a change whose answer was lost is not sent again under another one. It goes to Needs Attention |
| Completing | A completion that can't be sent now keeps its place in the queue, and its key. Before, a second item was made. This is also how the Mac app works now |
| Redirects | Not followed, so the token only ever goes to the address in Settings |
| Development builds | Refuse any server whose vault is not `test-vault` |

## Stages 3 to 6: the app

### Checks

| Check | Result |
|---|---|
| `node scripts/compare-views.mjs --ios` | 168 of 168 lists, closed and with everything opened, and the sidebar's 73 items, read the same as in Purist's own screen in the test Obsidian. The Mac app is held to the same comparison |
| `node scripts/ios-test.mjs` | 40 of 40 in one run. Two tests and part of a third were added after it, and passed on their own with the other perspective test. The vault was as before each time |
| `node scripts/ios-test.mjs --ipad` | 39 of 39 in one run, with the same additions after it. The iPhone's tab bar test is skipped |
| `swift test` in `Core` | 102 of 102 |
| Mac app in Release | Builds and is signed. `release.sh` is unchanged and finds what it needs, but only its build step was run |
| `--dark Looks/testAudit`, iPhone and iPad | Passes. Home, a list, details and quick add were also looked at in dark mode |
| Mac app after the shared changes | 12 of 12 for quick add and 134 of 134 for the main window |

`scripts/ios-test.mjs` taps through the real app in simulators (iOS 18.5) and reads the notes in `test-vault`. Each group of tests has its own made-up notes, simulator and proxy, so the groups run side by side. Undo is checked byte for byte. To run it: the test Obsidian open, `Purist-backend/scripts/dev-server.sh --writes`, `scripts/ios.sh build-for-testing`.

Nothing lost and nothing doubled was tested with the server off and the app then killed, with the answer lost after the change was made (the same key was sent again), with the app killed 0, 0.15 and 0.6 seconds into sending, with changes turned off on the server, and sharing with the server off.

### Every README feature, on the phone

| Feature | Where | Checked by |
|---|---|---|
| Inbox, Upcoming and its pills, perspectives, tags, projects by area | Home, or the iPad's sidebar | Comparison |
| Stalled dot, on hold, not started, due soon and late | Home | Comparison |
| Project order | Home, and Reorder in its menu | Comparison, live test |
| Project name, status, start, due, sequential, area, parent | Project Details | Live test |
| Projects due in Upcoming, with their tasks | Upcoming | Comparison |
| Subtasks, breadcrumbs, triangles, notes | Lists | Comparison, live test |
| Inherited dates, warning marker, dimming | Lists | Comparison |
| Completing with subtasks, one undo, the setting that turns the question off | Circle | Live test, with the setting on and off |
| Recurring tasks, and skipping | Circle, long press | Live test |
| Select several: complete, move, cancel, delete, dates, undo | Select in the list's menu | Live test, each undone byte for byte |
| Add in the list, move under, reorder | Long press, drag | Live test |
| Open in Obsidian | Long press, details | **In part.** The simulator has no Obsidian, so only the message for that was seen |
| Process Inbox: all eight actions, title box, what is under a task, linked project first | Long press on Inbox, or its menu | Live test |
| Turn into project, new project from the move list | Long press, Move | Live test |
| Warning when other tasks depend on one | Before turning it into a project | Live test |
| Perspectives: query, group by, only available, live preview, errors | New menu, list menu | Live test for all of them |
| Favorites: add, remove, reorder | List menu, and Reorder in Home's menu | Live test |
| Search and jump | Home | Live test |
| Quick add: every field, tags, stacking, list notes, drafts | Add button | Live test |
| Sharing from another app | Share sheet | Live test from Safari, with the server on and off |
| New Purist Task | Shortcuts, Action button, Siri | Live test from Shortcuts |

### Choices

| Part | Choice |
|---|---|
| What the two apps share | Wording of questions, search, icons, where a drop lands and what a list shows moved from the Mac app into `Core`, so they can't drift apart |
| List notes | There is no file panel on the phone, so the note's path is typed and the server checks it |
| Move Under | Offers tasks in the same note, and every open task once something is typed |
| Add button in a project | Starts in that project, as OmniFocus does |
| Process Inbox | Changes typed for a task and then left are saved as an edit |
| Closing quick add by swiping down | Keeps the draft. Close asks |
| New project and perspective | In the menu at the top of Home, with Reorder. A long press opens a row's menu, so dragging has handles. A button beside the heading could not be reached with VoiceOver |
| iPad held upright | The sidebar hides once a place is chosen, so the list and details have room. Before that, the empty details column is narrow |
| Turning a large iPhone | The layout changes a third of a second after the turn. Changing it during the turn stopped the app on iOS 18.5 when VoiceOver or similar was on |
| Wide iPhones on their side | Get the iPad's columns, because iOS calls that width regular |
| A slot for a project that was renamed | Followed when it was renamed here, when a project of the same name turned up in another folder, or when exactly one project went and one alike came |
| Cursor in quick add | SwiftUI's text selection stops the app on iOS 18.5 when the text is replaced, so it is not used. Tags are completed where typing last happened |

### UIKit

SwiftUI had nothing for these: asking a question above any sheet (`UIAlertController`), shake to undo (`UIWindow.motionEnded`), finishing a send after leaving the app (background task), opening links with an answer (`UIApplication.open`), hiding the keyboard, VoiceOver announcements, the clipboard, checking that a symbol exists, and the share extension's first view controller.

### Turning on Tailscale by itself

On the phone: open Tailscale, tap your profile picture, then **VPN On Demand**, turn it on, and choose **Always** for Wi-Fi and for Cellular. Only one VPN app can do this at a time. The same steps are in the app, in Settings, Keeping Tailscale On. They follow [Tailscale's guide](https://tailscale.com/kb/1291/ios-vpn-on-demand) and were not tried on a phone.

### Not tested

Anything on a real iPhone or iPad, shaking to undo, VoiceOver by ear, iOS 26 and later, and building with an Xcode newer than 16.4.

## Needs Nathan

1. **Signing:** add your Apple account in Xcode (Settings, Accounts) on the Mac that will install the app. Then check that the share extension can add a task: that proves App Groups and the shared Keychain work with free signing.
2. **Installing:** from the MacBook Air, with an Xcode that supports the phone's iOS.
3. **On the phone:** try Open in Obsidian, shake to undo, the Action button and VPN On Demand.
4. **Stage 7:** see the spec. Release builds accept any vault; only development builds are held to `test-vault`.
