# Progress

| Stage | State |
|---|---|
| 0. Checks | **Done** |
| 1. Plugin API | In progress |
| 2-7 | Not started |

## Needs Nathan now

1. Sign in to Xcode (Settings > Accounts) with the free Personal Team. Xcode 16.4 is installed, but no account or signing identity was found on 2026-12-28. Needed before the first signed build in stage 2.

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

## Tools

| Script | Does |
|---|---|
| Plugin repo `scripts/test-obsidian.sh` | Starts the test Obsidian with its own profile and `HOME` |
| Plugin repo `scripts/test-cli.sh` | The only way to call the CLI in development |
| Plugin repo `scripts/test-env.sh` | Shared checks. Both scripts refuse the real `HOME`, the real profile, any vault that is not a test one, and socket paths that are too long |
| `scripts/make-synthetic-vault.mjs` | Builds `.synthetic/` (git-ignored): 80 invented projects, 1,140 open tasks, 1,500 other notes |
| `scripts/synthetic-env.sh` | Points the test scripts at the synthetic vault |
| `scripts/bridge-timing.mjs` | Times read-only calls with the window visible, covered, hidden and minimised. |

The refusals were tried, except the wrong-vault-in-profile check and the already-running check. Plugin tests (342) and build pass.

## Choices

- Plugin work is on the local branch `mac-app-api`, not pushed.
- **CLI output:** the spec says to ignore it, but the panel must say why Purist can't be reached. The app will use the output only to word that reason, never to decide whether a request ran.
- **Launching Obsidian:** the test and real Obsidian are the same app, so the dev build will start the program directly with the test `HOME` and profile. It will never use the bundle ID or `obsidian://` links, which could open the real one.
