# Progress

| Stage | State |
|---|---|
| 0. Checks | **Stopped, waiting for Nathan** (below) |
| 1-7 | Not started |

## Needs Nathan now (stage 0 STOP)

1. Install Xcode 16.4 from developer.apple.com/download/all, open it once, and sign in under Settings > Accounts. On 2026-12-28 there was no Xcode and no signing identity on this Mac.
2. Quit Obsidian (⌘Q).
3. Say whether the real Obsidian may be reopened later in stage 0, to confirm calls still reach only the test one.

## Stage 0: known so far

No Obsidian has been launched and no call has reached one. From reading Obsidian's code (1.15.1 and 1.16.2) and running the CLI with an empty test `HOME`:

| Question | Answer |
|---|---|
| Where is the socket? | CLI and app both use `$HOME/.obsidian-cli.sock`, so a separate `HOME` should isolate them. **Still to prove live.** |
| Does a CLI call launch Obsidian? | **No.** It prints "The CLI is unable to find Obsidian" and exits 1 in about 60 ms. No process starts |
| Is it safe to start the test Obsidian with the normal `HOME`? | **No.** Obsidian deletes whatever socket is there when it starts and again when it quits. It would take over the real one. `scripts/test-obsidian.sh` did this until now |
| Does a socket mean the CLI is on? | **No.** The socket always exists; the setting is checked on each call |

### When Nathan has done the above

1. Start the test Obsidian. Check with `lsof` that its socket is in `~/.purist-test-home` and that `~/.obsidian-cli.sock` was not created.
2. Through `test-cli.sh`, confirm the open vault is `test-vault`.
3. With permission, open the real Obsidian and repeat step 2.
4. Quit the test Obsidian. The real socket must survive, and a `test-cli.sh` call must fail rather than reach the real one.
5. Run `bridge-timing.mjs` on `test-vault`, then on the synthetic vault. Record the results here, with the Obsidian version (the test profile has 1.15.1, the real one 1.16.2).

A changed `HOME` may make macOS show "Keychain Not Found" on first launch. Choose Cancel, never "Reset To Defaults", then try `--use-mock-keychain`.

## Tools

| Script | Does |
|---|---|
| Plugin repo `scripts/test-obsidian.sh` | Starts the test Obsidian with its own profile and `HOME` |
| Plugin repo `scripts/test-cli.sh` | The only way to call the CLI in development |
| Plugin repo `scripts/test-env.sh` | Shared checks. Both scripts refuse the real `HOME`, the real profile, any vault that is not a test one, and socket paths that are too long |
| `scripts/make-synthetic-vault.mjs` | Builds `.synthetic/` (git-ignored): 80 invented projects, 1,140 open tasks, 1,500 other notes |
| `scripts/synthetic-env.sh` | Points the test scripts at the synthetic vault |
| `scripts/bridge-timing.mjs` | Times read-only calls with the window visible, covered, hidden and minimised. **Not run yet** |

The refusals were tried, except the wrong-vault-in-profile check and the already-running check. Plugin tests (342) and build pass.

## Choices

- Plugin work is on the local branch `mac-app-api`, not pushed.
- **CLI output:** the spec says to ignore it, but the panel must say why Purist can't be reached. The app will use the output only to word that reason, never to decide whether a request ran.
- **Launching Obsidian:** the test and real Obsidian are the same app, so the dev build will start the program directly with the test `HOME` and profile. It will never use the bundle ID or `obsidian://` links, which could open the real one.
