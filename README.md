<h1 align="center">rbx-forge</h1>

<div align="center">

[![npm](https://raw.githubusercontent.com/maneetoo/Roblox-OSS-Badges/5959dc76990e4dc70d697f8b39db48da5a282837/Badges/Community/Package/link-npm.svg)](https://npmx.dev/package/rbx-forge)
[![Sponsor me](https://raw.githubusercontent.com/maneetoo/Roblox-OSS-Badges/b880ff3b8ca27e95914b12adcb784e29ef5c7222/Badges/Roblox-Styled/Original/sponsor-me-var2.svg)](https://github.com/sponsors/christopher-buss)

[![CI](https://github.com/christopher-buss/rbx-forge/actions/workflows/ci.yaml/badge.svg)](https://github.com/christopher-buss/rbx-forge/actions/workflows/ci.yaml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

</div>

forge runs the dev loop of a roblox-ts or Luau Rojo project: compile, build,
serve Rojo, open Studio, watch, and sync Studio edits back. It owns every
process it starts, so when the session stops, however it stops, every process
stops with it. Every command has `--json` output, so an AI agent can drive it.

## What forge does

One command, `forge start`, compiles the project, builds the place, serves Rojo,
and starts the watch-mode compiler. It opens Studio only once Rojo listens. With
syncback on, each save in Studio syncs the place back into the project and runs
your hooks, such as `eslint --fix`.

A Studio launched for a session connects to its own worktree's Rojo and
reconnects after a same-port restart. It refuses another worktree's project;
click Disconnect in the Rojo widget to stop reconnecting. See
[Studio sync](./docs/studio.md#managed-rojo-plugin) for supported plugins and
readiness behavior.

A session runs in its own supervisor process. A native reaper process starts
every worker (Rojo, the compiler, syncback, hooks) and owns it at OS level.
Ctrl+C, a closed terminal, or a killed `forge start` stops every worker that
`start` started. Studio stays open.

`forge down` closes the session's Studio too. forge ends Studio when a "Save
changes?" dialog blocks it, and moves the auto-recovery files out of Studio's
AutoSaves folder, so the next launch does not offer to recover a place forge
builds anyway. forge closes only a Studio that it can verify, never another one.
See [docs/studio.md](./docs/studio.md).

forge is a fork of [rbxts-build](https://github.com/osyrisrblx/rbxts-build) by
osyrisrblx, rewritten.

## Install

Requirements:

- Node.js 24.12 or later.
- Windows 10 1607 / Server 2016 or later, Linux (glibc or musl), or macOS; x64
  or arm64. forge installs a prebuilt native package for your platform
  (`@rbx-forge/native-<platform>`); a platform without one gets
  `native_missing`.
- [Rojo](https://rojo.space) on `PATH` or as a project dependency. Syncback
  needs Rojo 7.7 or later.
- For roblox-ts projects: `roblox-ts` as a project dependency (see
  [`rbxts.command`](./docs/config.md#rbxtscommand)).
- On Windows, to run `forge up` through pnpm (`pnpm exec`, `pnpm run`): pnpm 11
  or earlier, or 12.10 or later. pnpm 12.0 to 12.9 runs scripts in a job that
  `up` cannot leave, so `up` fails with `detach_unsupported`.

```bash
npm install --save-dev rbx-forge
npx forge init --type rbxts   # writes rbx-forge.config.ts, and nothing else
npx forge start               # compile, build, serve Rojo, watch, open Studio
```

Add `.forge/` to your `.gitignore`. forge keeps its session files and logs
there.

The bins `forge` and `rbx-forge` are the same. Run forge from the project root.

## WSL2

The [recorded packed-package gate](docs/validation/wsl-297.md) validates this
WSL Studio implementation. The published v2.3.0 predates this work. Both Windows
and WSL must use the first validated WSL release or newer for same-project
exclusion; its exact minimum version belongs in the release record before
publication. Until then, use the same dependency-complete WSL build on both
sides. An older forge does not read the side record and cannot exclude the other
side.

Run forge with **Linux Node.js 24.12 or later**, Linux project tools, and
Windows Studio installed and logged in. Check `node -p process.platform`: it
must print `linux`. WSL1 and native Linux Studio are unsupported. WSL interop
must run Windows executables; check `cmd.exe /c ver` from the distro. Keep npm
optional dependencies enabled: the Linux native package supplies a Windows
helper of the matching x64 or arm64 architecture, with executable permission. No
separate Windows Node or forge installation is needed to control Studio.

Use genuine Linux Rojo on `PATH` or in the project. Managed plugin installation
is verified for Linux Rojo 7.7.1, 7.8.0 and 7.8.1; an unverified installer needs
a manual connection when its plugin is missing. forge installs its own plugin
and the managed Rojo plugin into the Windows Plugins folder.
`forge build --plugin` also writes there; forge downloads no plugins.

Projects can live on either file system:

```bash
cd ~/projects/my-game        # ext4; Studio receives a \\wsl.localhost UNC path
forge up --studio
cd /mnt/d/projects/my-game   # Windows drive; Studio receives a drive path
forge up --studio
```

Studio discovery reads the Windows registry. `--studio-path` and
`RBX_FORGE_STUDIO_PATH` also accept an absolute Linux path, Windows drive path,
or UNC path. Quote Windows paths in the Linux shell. Paths must be reachable
through `wslpath`; a bad explicit path fails instead of using another Studio.

Windows must reach the distro's **IPv4 loopback** listeners. NAT needs
`localhostForwarding=true`; mirrored networking also works through `127.0.0.1`.
IPv6 `::1` is not used; Studio connects to `localhost` and falls back to IPv4.
Check the active mode with `wslinfo --networking-mode`, and check Windows
firewall rules. forge probes Rojo and captures from Windows before waiting for
Studio. It supplies no relay. Changing `.wslconfig` can require
`wsl --shutdown`, which stops every distro: save work and coordinate other WSL
and Docker workloads first.

| Error                              | Repair                                                                                                                              |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `wsl_interop_unavailable`          | Enable `[interop] enabled=true` in `/etc/wsl.conf`, restart WSL when safe, and verify `cmd.exe /c ver` works.                       |
| `windows_helper_unavailable`       | If the message says busy, wait for the current operation. Otherwise check optional dependencies, architecture, helper and protocol. |
| `wsl_network_unreachable`          | Enable NAT localhost forwarding or use mirrored networking; verify IPv4 loopback access and firewall rules.                         |
| `studio_launch_unknown`            | Check Studio and `forge status` before another launch: Studio may already be open. forge never repeats the lost launch.             |
| `identity_mismatch` (foreign side) | Run `forge down` on the Windows side or distro named in the error. `--force` does not override side ownership.                      |

A Windows host that forbids job breakaway and kills its members on close cannot
support detached Studio. A known launch failure preserves the Windows error.
When it names job breakaway and error 5, check the host's job policy and
executable permissions. forge does not retry the launch without breakaway.

Attach, stop, restart, saves, show/hide, Windows AutoSaves handling, hidden
session windows, and hidden snapshots use Windows process identities through the
helper. A found Studio stays open on stop or restart unless `--force` is set.
Hidden snapshots have a detached Lighting prompt watcher;
`forge save --place <snapshot>` saves them, and `forge open` prunes closed
snapshots beyond the newest five. Configuration follows Studio's Windows OS,
including `studio.desktop` and `studio.saveMethod`. See
[Studio](docs/studio.md).

Closing the terminal that ran `forge up` can interrupt the helper's channel. The
detached session continues and forge attempts bounded recovery, with a new
handshake, Windows lock and verified Studio pins. `status --json` reports
`services.studio.os: "win32"` and `control: "ready"`, `"recovering"`, or
`"unavailable"`. Never pass Studio's Windows PID to Linux `kill`.

Repair interop or the helper installation before retrying unavailable control. A
lost save needs its original completion proof; otherwise it returns
`save_failed` with reason `unknown`. Lost close and hide results require
verified exit and visibility respectively. forge never repeats an uncertain
mutation or kills Studio to resolve an uncertain close. A retained own-side
record can be removed by a later `forge down` only after fresh helper control
proves its Studio has exited. See [JSON output](docs/json-output.md).

## Commands

Session commands:

| Command                     | What it does                                                                                                                                                                                                                   |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `forge start`               | Run the session in this terminal, or join the running one, as the owner of its parts. Ctrl+C, a closed terminal, or a killed `start` stops the parts it started and gives back the rest. Studio stays open.                    |
| `forge up`                  | Start a session in the background with the watch-mode compiler. Returns when its first compile is done, or it failed. `--studio` also attaches Studio and Rojo. On a running session, starts only the missing or failed parts. |
| `forge status`              | Each part's state and owner, the Rojo port, the last compile with its diagnostics, and the last syncback run with its hooks. `--wait`: see below.                                                                              |
| `forge save`                | Save the session Studio to disk before syncback. `--place <snapshot>` saves a snapshot Studio. `--timeout <s>` controls the wait.                                                                                              |
| `forge show` / `forge hide` | Show or hide the same session Studio in place without saving or running syncback. Keeps its PID, undo history, script tabs, Rojo, and ownership.                                                                               |
| `forge sync`                | Capture Studio when configured, then run syncback and its hooks through the running session.                                                                                                                                   |
| `forge logs <name>`         | Print a full log: `compile`, `compiler`, `rojo`, `start`, `supervisor`, or `syncback`. `-f`/`--follow` keeps printing new lines.                                                                                               |
| `forge restart`             | Restart the session's parts that have no owner: the compiler, then a fresh Studio with Rojo on the same port. See below.                                                                                                       |
| `forge down`                | Stop the session's parts that have no owner (Studio first), and end the session when none is left. Reports `stopped` only when its supervisor and every process of it are gone.                                                |

`start` runs the compiler, Rojo, and Studio, and owns them: `down`, `stop`,
`restart`, and the idle timeout leave them alone. When a session runs (such as
an agent's `up`), `start` joins it instead: it takes every running part (with
`--no-open`, only the compiler), without a restart, and starts the missing ones.
When it takes a hidden Studio, it shows that same process in place by default,
without saving or reopening it. `--desktop hidden` or `studio.desktop: "hidden"`
keeps its visibility unchanged. `--no-open` leaves Studio untouched. On Ctrl+C
(or a closed terminal) it stops the parts it started and gives back the parts it
took, which run on with no owner; the session ends when no part is left. It
never closes Studio, and the close of its Studio stops nothing. Its flags:

- `--no-compiler`: no compile, no build, no watch-mode compiler: only Rojo and
  Studio. The open step still builds when `open.buildFirst` is on.
- `--no-open`: no Studio and no Rojo (Rojo runs only with Studio): only the
  compiler. A `start` that joins takes and adds only the compiler; a Studio and
  Rojo that run stay with no owner.
- `--syncback`: run syncback and its hooks each time the place file is saved
  (config `syncback.runOnStart`).
- `--force`: when a crashed earlier session still has processes after the wait,
  kill them, each verified as that session's own.
- `--desktop <user|hidden>`: where Studio opens on Windows and macOS. `start`
  and `open` default to `user`; `up --studio` defaults to `hidden`. On Windows,
  a hidden session Studio runs on the user's desktop with hidden windows; a
  hidden snapshot uses a separate desktop. Each save of a hidden session Studio
  briefly shows the File menu and moves keyboard focus. See
  [Hidden desktop](./docs/studio.md#hidden-desktop).
- `--studio-path <path>`: the Roblox Studio executable to start (see
  [Opening Studio](./docs/studio.md#opening-studio)).

`up` starts the watch-mode compiler, which does the first compile. A project
with no compiler (Luau with no `luau.watch.command`) gets a session with no
part. `up` takes `--syncback`, `--force`, and `--no-compiler` (start no part).
On a running session, `up` starts the parts it asks for that are missing or
failed, such as a compiler that crashed, or the Rojo of an attached Studio, and
names them in `data.added`; it never stops or restarts a part that runs. A first
build that does not end in 300 s fails the compiler and `up` with
`compile_timeout` (read `forge logs compiler`); the next `up` or `restart`
starts a new compiler. A part still starting after 300 s fails `up` with
`compile_timeout` (the compiler), `service_failed` (Rojo), or
`studio_launch_failed` (Studio).

`up --studio` also attaches Studio and Rojo, once the compiler's build is fresh:
it uses the Studio that has the place open (verified as `stop` does), or builds
the place and opens it (`--studio-path <path>` names the executable). Rojo
serves on the session's port (see [`rojoPort`](./docs/config.md#rojoport)) and
must listen before forge launches a new Studio. If Rojo fails to listen, forge
reports its failure and launches no Studio. A direct session launch runs a
marker script identifying that Rojo; see
[Opening Studio](./docs/studio.md#opening-studio). With the managed plugin, it
returns once Studio opens the place, completes its initial sync, and opens the
sync stream. Existing Studios and unsupported plugins need manual connection;
their open status confirms only the place lock. When Studio closes the place,
only its Rojo stops; the compiler runs on.

Before a new direct session launch, forge prepares the managed Rojo plugin by
default. Rojo 7.7.0 to 7.8.1 have supported stock sources; other versions are
preserved when their sources are unrecognized, with a warning that names the
plugin and server Rojo versions or reports hand edits. Restore the stock plugin
with the project's `rojo plugin install`, then restart Studio. See
[Managed Rojo plugin](./docs/studio.md#managed-rojo-plugin). Every direct Studio
launch also installs forge's own Studio plugin; it stays inert in a Studio forge
does not serve. See [Forge plugin](./docs/studio.md#forge-plugin).

Set [`studio.saveMethod`](./docs/config.md#studiosavemethod) to `"capture"` to
use the forge plugin for `forge save` and the capture before `forge sync`. It
captures Studio's content without showing or focusing Studio, builds a base from
the syncback project, and replaces the syncback input atomically. Connect Studio
to the session's Rojo first; a Studio kept open across sessions receives its new
capture URL when Rojo reconnects. Snapshot saves use capture too, without Rojo:
`forge open`, edit, `forge save --place <snapshot>`, then
`forge syncback --input <snapshot>`. Detected changes to unreadable service
properties, collision groups, and material overrides produce named warnings.
Unsupported reference attributes fail the capture with a named error and leave
the previous place unchanged. The default method is `"menu"`. See
[Saving](./docs/studio.md#saving) for capture limits and errors.

Captures include readable service properties, attributes, and tags. Service
properties that Studio prevents the plugin from reading keep their project
values.

A Studio that already had the place open when the session attached it is a found
Studio (`origin: "found"` in `status`; a Studio the session opened is `forge`).
Only `stop --force` and `restart --force` close it during cleanup. Explicit
`show` and `hide` change its visibility in place, keeping its owner and origin
without saving. `down` and the idle timeout stop its Rojo and leave it open,
`restart` keeps it, and `stop` fails with `studio_found` (exit 1).

`down` acts only on parts with no owner. A part that a `forge start` terminal
owns keeps running, and so does the session: `down` names it in
`data.parts.kept` and still succeeds. A found Studio stays open, also with
`--force`: `down` reports Studio `kept`, with `found: true`. `down` takes
`--timeout <seconds>` (default 15), `--force` (kill a supervisor that does not
stop, and what is left of its session, each verified), `--keep-studio` (leave
the session's Studio open), and `--recovery <mode>` (see
[Auto-recovery](./docs/studio.md#auto-recovery)).

`restart` restarts every part with no owner. It closes Studio without a save (as
`stop` does; a Studio it cannot close fails it before any part stops), stops
Rojo and the compiler, and waits until the reaper reports each old process tree
gone; when one is not, it fails with `cleanup_in_progress` and starts nothing.
Then it starts the compiler and, once its first build is done, builds the place,
opens it in a new Studio, and serves Rojo on the same port. So a deleted output
folder or a reinstalled `node_modules` recovers. A first build that does not end
in 300 s fails the compiler and the restart, and Studio does not open again; the
next `up` or `restart` starts a new compiler. A failed compiler starts again
too. It names the parts that a `forge start` terminal owns in `data.kept` and
leaves them alone; `--force` restarts them too, and they keep their owner. A
found Studio stays open (unless `--force`); the compiler and Rojo restart, and
Rojo keeps its port. It returns when no part is starting. It takes
`--recovery <mode>` and `--studio-path <path>`.

`status --wait` returns the status once the compiler's last build is fresh: a
compile started after the newest edit under the tsconfig's `rootDir` (see
`rbxts.project`), no compile runs, and none started for a short quiet window.
Run it after an edit. When the compiler starts no compile for that edit within
10 s, it fails with `edit_not_compiled`. `--timeout <seconds>` bounds the wait
(default 300), else it fails with `compile_timeout`. `--timeout 0` does not
wait: it returns the status now. With no roblox-ts compiler in the session, it
returns at once.

One session runs per project (per worktree and build output). A second `up`
joins the running session and adds its missing parts; a `start` joins it as its
owner, and fails with `session_running` while another `start` owns it. A new
session waits until every process of a crashed old one is gone. After 30 minutes
with no activity (a command that talks to the session, a compile start, or a
Studio save), a session stops its parts with no owner, as `down` does, and
leaves a found Studio open; set it with `session.idleTimeout`.

One-shot commands:

| Command          | What it does                                                                                                                    |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `forge init`     | Create `rbx-forge.config.ts`. `--type <rbxts\|luau>`, `--force` to replace.                                                     |
| `forge config`   | Print the resolved config.                                                                                                      |
| `forge build`    | Build the Rojo project. `-o, --output <path>`, or `--plugin <name>` for Studio's plugins folder.                                |
| `forge compile`  | Compile roblox-ts once and report errors (rbxts only). While a session runs: see below.                                         |
| `forge open`     | Build a snapshot of the place and open it in Studio, outside every session. `--studio-path <path>`, `--desktop <user\|hidden>`. |
| `forge stop`     | Close the session's Studio (and stop its Rojo) or the Studio of a place, after it verifies it. See below.                       |
| `forge syncback` | Sync the place back into the project once. `--input <path>`, `--project <path>`.                                                |
| `forge typegen`  | Write service types from the Rojo sourcemap. `-o`, `--include`, `--exclude`, `--max-depth` (rbxts only).                        |

`stop` closes the session's Studio and stops its Rojo; the compiler keeps
running, and an `up` session with no part left ends. A Studio that a
`forge start` terminal owns fails with `studio_owned` (exit 1), and a found
Studio with `studio_found` (exit 1); `--force` closes both. With no session
Studio, `stop` closes the Studio that the place's lock file names. It also
closes every snapshot Studio. `--place <path>` selects one place, and
`--recovery <mode>` handles the auto-recovery files.

`open` builds a snapshot of the place into `.forge/snapshots/` and opens it with
no session and no Rojo, the same with or without a running session. It keeps the
five newest snapshots, and every snapshot that a Studio has open. A snapshot is
a normal place file: `forge syncback --input <snapshot>` syncs changes made in
it back into the project.

While a session runs, `forge compile` starts no second compiler: it waits for
the session's fresh build (as `status --wait`), with its `compile` hooks around
the wait, and reports that build in the same result. A session with its compiler
off or stopped fails with `compiler_off`; run `forge up` to start it.

`forge --help` and `forge <command> --help` show every flag.

## Configuration

forge reads `rbx-forge.config.ts` from the project root. Hooks are shell
commands that run before or after `build`, `compile`, `open`, `syncback`, and
`typegen`:

```ts
import { defineConfig } from "rbx-forge";

export default defineConfig({
	hooks: {
		syncback: { post: ["pnpm eslint --fix src"] },
	},
	projectType: "rbxts",
	syncback: { runOnStart: true },
});
```

See [docs/config.md](./docs/config.md) for every option.

## For agents

forge is built for AI agents too. Every command has `--json` output, never
prompts when it cannot ask, and ends with a stable error code and exit code (see
[docs/json-output.md](./docs/json-output.md)).

The `rbx-forge` skill teaches an agent the dev loop. Install it in your project:

```bash
npx skills add christopher-buss/rbx-forge
```

With the skill, an agent:

- Starts a background session with only the compiler (`forge up`), and reads the
  build of each edit with `forge status --wait` instead of compiling itself.
- Opens Studio only to verify or debug: a snapshot with `forge open` for a
  one-time look, or `forge up --studio` to work in Studio with Rojo. It closes
  each Studio it opens.
- Runs `forge sync` after you save the place in Studio.
- Leaves the parts of your `forge start` terminal alone, and stops only the
  session it started.

A session that no one uses stops after `session.idleTimeout` minutes, so a
forgotten agent session does not stay open.

## Mixing Windows and WSL sessions

Both installations must use the release introducing WSL Windows-helper support
(spec #297) or later, including Side ownership (#311). Version 2.3.0 and earlier
cannot safely share a project between Windows and WSL. A session belongs to
Windows or the WSL distro that started it. Run `forge down` on that side before
starting it elsewhere, including when using `--force`. Keep the session files
until cleanup succeeds on their own side.

For projects on a Windows drive, WSL also holds the native Windows singleton
lock through its helper. Linux file system projects do not take a Windows lock.

## Contributing

Tools are pinned in `mise.toml`: `mise install`, then `pnpm install`. Read
[CONTRIBUTING.md](./CONTRIBUTING.md) for the scripts and checks, and
[AGENTS.md](./AGENTS.md) for the code layout and test rules.

## License

[MIT](./LICENSE) (c) Christopher Buss. Portions (c) osyrisrblx, from
rbxts-build.
