# Purist for iOS: progress

The spec is `SPEC-iOS.md`. Work is on the branch `ios-app` here and `ios-routes` in `Purist-backend`. Nothing has been pushed.

## Stages

| Stage | State |
|---|---|
| 0. Checks | Done, except what needs a phone (see "Needs Nathan") |
| 1. Server routes | Done |
| 2. Portable Core and HTTP transport | Done |
| 3. Reading | |
| 4. Capture | |
| 5. Task work | |
| 6. Projects, Process Inbox, perspectives, favorites, search | |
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

## Needs Nathan

1. **Signing:** add your Apple account in Xcode (Settings, Accounts) on the Mac that will install the app. Then check that the share extension can add a task: that proves App Groups and the shared Keychain work with free signing.
2. **Installing:** from the MacBook Air, with an Xcode that supports the phone's iOS.
3. **Stage 7:** see the spec.
