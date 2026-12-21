# Studio

How `open`, `start`, `up --studio`, and `restart` open Roblox Studio, how
`stop`, `down`, and `restart` close it, and what forge does with Studio's
auto-recovery files.

## WSL2

WSL runs the Linux CLI, reaper and workers; the packaged Windows helper drives
Windows Studio. Every Studio feature uses the same Windows operations, including
registry discovery, verified PID and start time, AutoSaves handling, menu saves,
visibility, the hidden snapshot desktop and both detached watchers. The session
supervisor remains a Linux process. Studio's `os` is `win32` in JSON.

Listeners use IPv4 loopback in NAT with localhost forwarding, or mirrored
networking. Projects on ext4 reach Studio through `\\wsl.localhost`; Windows
drives use drive paths. See [WSL requirements and repairs](../README.md#wsl2)
and the [packed-package release gate](./wsl-release-gate.md). WSL1 and native
Linux Studio are outside this support contract.

The helper uses a scoped breakaway job when the inherited Windows job only
accounts for processes. It preserves the host's limits. A host job that kills
members on close and forbids breakaway still refuses launch with the original
Windows error; forge never retries without breakaway.

## Opening Studio

`start` and `up --studio` start Rojo and wait until it listens before launching
a new Studio. If Rojo fails to listen, forge reports its failure and launches no
Studio. A Studio that already has the place open is attached as before.

`open`, `start`, and `up --studio` start the Studio executable directly. A new
session Studio uses `--task RunScript --localPlaceFile <place> --runScriptFile
<script>` to create a non-archivable `ROJO_OPEN_<UserId>` configuration under
`game`. Its attributes identify the session's Rojo host, port, session id, and
worktree project name, plus a temporary loopback readiness callback. Every
address Studio gets names `localhost`: Studio refuses plugin requests to
`127.0.0.1`, although the listeners bind it. Forge checks
that Rojo serves the generated wrapper before writing the script. The managed
plugin consumes the marker and connects without a confirmation dialog. A snapshot
opens with the place as its only argument, as a double-click on the place does.
Studio runs outside every process group and job of forge, so it outlives forge. The session
records the Studio process's PID and start time, so `stop` and `down` can verify
it later. forge finds the executable in this order:

1. `--studio-path <path>` (`open`, `start`, `up --studio`).
2. The `RBX_FORGE_STUDIO_PATH` environment variable (empty means unset).
3. Windows: the command that opens `roblox-studio:` links
   (`HKCU\Software\Classes\roblox-studio\shell\open\command`), then the command
   that opens `.rbxl` files (`HKCU\Software\Classes\Roblox.Place`).
4. macOS: `/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio`.

A path from 1 or 2 that is not a file fails with `studio_launch_failed`. On
Windows, a missing native addon fails with `native_missing`.

On native Windows, macOS and Linux, when forge finds no executable, or the
terminal's job forbids breakaway (Windows), it opens the place through the platform launcher (`start`, `open`,
`xdg-open`). The session then has no PID for Studio, and finds it only through
the place's lock file. The platform launcher passes no marker script. WSL requires direct helper
control and never uses this fallback for an uncertain launch.

`open` builds a snapshot, a copy of the place, into
`.forge/snapshots/<time>_<place>` and opens it, with no session and no Rojo. A
running session changes nothing: `open` never opens the session's place, so two
Studios never share one place file. `open` keeps the five newest snapshots, and
every snapshot that has a lock file (a Studio has it open). A snapshot is a
normal place file: `forge syncback --input <snapshot>` syncs changes made in it
back into the project.

`start` and `up --studio` attach a Studio that already has the place open, as
after Ctrl+C on `start`: when the place's lock file names a Studio that `stop`
would verify (see [Closing Studio](#closing-studio)), the session records that
Studio, builds nothing into the place, and opens no second Studio. Studio has
closed the place when the lock file goes or names another process, or when that
Studio exits (a Studio that exits can leave its lock file). For a Studio
that a `start` owns, nothing then stops; for a Studio with no owner, only its
Rojo stops. The end of `start` never closes Studio: a Studio it opened leaves
the session and stays open.

A Studio that the session attached this way is a found Studio:
`data.services.studio.origin` is `found` (`forge` for a Studio the session
opened), also after a `start` took it and gave it back. Only `stop --force` and
`restart --force` close a found Studio during cleanup. An explicit `show` or `hide` changes its visibility in place.
`down` and the idle timeout stop its
Rojo and let it go, open, and touch none of its auto-recovery files; `restart`
keeps it, and starts the compiler and Rojo again on the same port; `stop` fails
with `studio_found`.

## Hidden desktop

On Windows, `forge up --studio` opens a new session Studio on the user's desktop
with its windows hidden. It starts with `STARTF_USESHOWWINDOW` / `SW_HIDE`,
without taking focus, a taskbar button, or an Alt+Tab entry. A watcher hides new
top-level windows of that Studio while it is hidden, and ends when Studio exits
or is shown. It loads plugins and serves the Studio MCP while hidden.

`forge open` defaults to a visible snapshot on the user's desktop on every OS.
Use `forge open --desktop hidden` or set `studio.desktop: "hidden"` for a hidden
snapshot on Windows or macOS. Hidden Windows snapshots use a separate desktop;
all projects share one named desktop in the Windows user session. Forge opens
it or makes it and keeps it for later hidden snapshot launches. Even saves of
these hidden snapshots leave the user's screen and focus unchanged.

`forge start` opens Studio on the user's desktop by default. Set
`studio.desktop` in the config or pass `--desktop user` / `--desktop hidden` to
`start`, `up --studio`, or `open`; the flag wins. On native Linux the effective desktop
is always `user`; WSL uses Windows Studio placement through the helper. A found Studio stays on its existing desktop.

When `start` joins a running session and takes its hidden Studio, an effective
desktop of `user` shows that same Studio in place, without saving, closing, or
reopening it. An effective desktop of `hidden` preserves its visibility, and
`--no-open` leaves Studio untouched. Ctrl+C, a closed terminal, or a killed
`start` gives back a Studio it took without changing its visibility.

On macOS, the hidden desktop is no separate desktop: forge launches Studio through
LaunchServices without activating it, so it never takes focus, and hides it.
Studio shows itself a few times while it loads; a watcher hides it again each
time, until the place is open, so its windows can appear behind the front app
for a moment. `start` and `open` bring Studio to the front by default;
`--desktop user` explicitly requests this. When a hidden launch finds no Studio
app bundle, `open -g -j` opens the place in the background, and forge warns that
it cannot keep Studio hidden.

On Windows, `restart` reopens Studio with its previous visibility. When Windows cannot launch
a hidden Studio directly, forge uses the platform launcher on the user desktop
and emits a warning. Snapshot results and session status report this actual
placement.

`forge status` displays the placement; `forge status --json` records it as
`services.studio.desktop`. For Windows session Studios, `hidden` and `user`
record hidden and shown windows on the user's desktop. `stop` and `down` also
close hidden windows and end a Studio blocked by a modal dialog at once.

## Forge plugin

Before every direct Studio launch (sessions and `forge open` snapshots), forge
installs its own plugin, `ForgePlugin.rbxm`, in the same Plugins folder as the
managed Rojo plugin. Forge writes it atomically and leaves a byte-equal copy
alone, so an open Studio does not reload it. Found Studios, and launches through
the platform launcher, install nothing. The plugin loads in every Studio and
does nothing (no requests, no output, no UI) unless the place holds a forge
capture URL. A write failure fails the launch with `forge_plugin_write_failed`
(exit 8).

## Managed Rojo plugin

After a successful place build, immediately before attempting a new direct
session launch, forge prepares `RojoManagedPlugin.rbxm` in the Studio Plugins
folder. Windows uses `%USERPROFILE%\AppData\Local\Roblox\Plugins`; macOS uses
`~/Documents/Roblox/Plugins`. A missing managed plugin is installed with the
project's Rojo command. Forge supports Rojo 7.7 and later; the recognized stock
sources of 7.7.0, 7.7.1 and 7.8.0 share one patch, and 7.8.1 has its own.
Unknown or manually edited sources, and unreadable sources are preserved with
manual connection guidance. For unrecognized sources, forge compares the
plugin's `Rojo.Version` with the server's Rojo version: the warning names both
versions when they differ, reports hand-edited sources when they match, and
reports a plain mismatch when the plugin version is unreadable. Each warning
tells you to run the project's `rojo plugin install` and restart Studio. A newer
forge patch is preserved with a warning to update rbx-forge in the project.
Upstream launch-marker support is preserved too; its confirmation dialog may
still need accepting in Studio.

Both script sources are replaced atomically. A current coherent pair is left
alone, because writing the file can reload the plugin in an open Studio. The
patch connects only when the server's project name and initial session id match
the launch marker. It accepts that project's initial patch and renames `game`
to the wrapper name, as stock Rojo does. A plugin/server protocol mismatch fails with
`plugin_protocol_mismatch` (exit 7); an atomic write failure uses
`plugin_write_failed` (exit 8).

After an unexpected disconnect, the patch keeps the launch marker's host, port,
and worktree project name and polls that same address every second. A restarted
Rojo with the expected project name reconnects without a dialog, using its fresh
session id; initial synchronization includes edits made while Rojo was down. A
different project is refused before any data applies, with one notice per server
session id while polling continues. Editing the widget's address does not retarget
this reconnect. A manual Disconnect stops polling, including during downtime or
a pending request. So does Rojo 7.8.1's own disconnect when the place's id no
longer matches the project's `placeId` or `gameId`, for example after publishing
to another place: reconnecting would set the project's ids again.

The patch is on by default, with no config option or restore command. Run the
project's `rojo plugin install` to restore the stock plugin. Creator Store
plugins are outside this managed file and are not patched. Existing attached
Studios, `forge open` snapshots, and launches with no discoverable executable
do not prepare the plugin. If Windows denies breakaway after the direct launch
attempt, the plugin may already be prepared; the platform fallback receives no
marker and needs manual connection.

Sessions serve only their generated `.forge/sessions/<id>/rojo.project.json`
wrapper, which names the worktree and points at the original project with
`$path`. Changes to that project file reload while Rojo runs. The wrapper's name
and root serve fields stay frozen while Rojo runs and are regenerated when Rojo
starts again.

For a managed launch, Studio stays `opening` until its place lock names the
launched process and the plugin acknowledges both completed initial synchronization
and an open synchronization stream. The temporary callback uses a random launch
token and the expected Rojo identity. It closes on success, cancellation, Studio
close, failure, or the readiness deadline. `down` and `stop` remain responsive
while synchronization is pending. If synchronization is not acknowledged before
the deadline, forge reports the failure; a late callback cannot make Studio ready.
The callback certifies only the original launch session. If that connection fails
before acknowledgement, reconnecting to a fresh Rojo session cannot satisfy the
original readiness wait.

An unknown or upstream plugin, an existing Studio, and a platform fallback need
manual connection. Their `open` status confirms only the place lock. The managed
plugin leaves a Studio opened without a launch marker disconnected until a manual
Connect; saved edit-mode endpoints do not connect automatically. Manual controls
and playtest connections retain their stock behavior.

## Closing Studio

`down`, `stop`, and `restart` close Studio the same way. forge sends a close
request, as Studio gets when you close its window (`WM_CLOSE` to its main
windows; `SIGTERM` on macOS and Linux), then looks at Studio every 50 ms:

- When the place's lock file goes, Studio has closed the place: forge ends the
  process at once, instead of waiting for Studio's slow exit.
- When a modal dialog blocks Studio (Windows, or macOS with Accessibility
  access), forge ends it at once, without a
  save. A place fresh from `rojo build` always counts as changed in Studio, so
  "Save changes?" is the common case. Studio also shows a modal dialog while it
  opens a place.
- When Studio is still open after 15 seconds (1 second on macOS), forge ends it
  without a save. On macOS, Studio ignores `SIGTERM` after a playtest or when
  launched in the background. A quit request would raise its "Save changes?"
  dialog, which takes focus or unhides Studio, so forge does not send one.

After it ends Studio, forge deletes the place's lock file, because an ended
Studio cannot delete it.

forge closes only a Studio it can verify:

- The Studio the session started, when it still runs with its recorded start
  time. If the place has a lock file, the lock file must name the same process.
- Else the Studio that the place's lock file names, after forge verifies that
  the process is that Studio (this computer, the Studio executable, started
  before the lock file).

It never touches another Studio.

`stop` and `down` ask the running session to close its Studio; the session
closes it and stops its Rojo. `stop` falls back to the lock file of the
configured place (or of `--place <path>`) when the session has no Studio of that
place. With no `--place`, `stop` first closes every snapshot Studio: each
snapshot with a lock file, verified as above. When the session reports Studio as
`opening`, a managed synchronization wait does not delay closing a place already
locked by its Studio. While the place has no matching lock, the session waits up
to 60 seconds for the lock, then closes Studio. A session with no part left ends, once a
syncback run for a last save is done. A Studio that a `forge start` terminal
owns stays: `stop` fails with `studio_owned`, and `stop --force` closes it. A
found Studio stays too: `stop` fails with `studio_found`, and `stop --force`
closes it. `--force` does not change how Studio closes.

## Auto-recovery

Studio deletes its auto-recovery files only when it closes by itself. After
forge ends a Studio it verified (a dialog, the time limit, or the kill after the
lock file went), it handles that Studio's auto-recovery files, so the next
launch does not offer to recover a place forge builds anyway:

- `move` (the default): move them to `.forge/recovery/<time>_<file>`, and keep
  the 5 newest there. They are normal place files: open one in Studio to get
  back changes made in Studio.
- `delete`: delete them.
- `keep`: leave them.

Set the mode with [`studio.autoRecovery`](./config.md#studioautorecovery) in the
config, or `--recovery <mode>` on `stop`, `down`, and `restart`; the idle
timeout uses the config's mode. forge acts only when it ended a Studio, and only
on `<place>_AutoRecovery_<n>.rbxl` files (any case) for the place, written since
that Studio started (2 seconds of slack). It searches:

- Windows: `%LOCALAPPDATA%\Roblox\RobloxStudio\AutoSaves` and
  `%USERPROFILE%\Documents\ROBLOX\AutoSaves`.
- macOS: `~/Library/Application Support/Roblox/RobloxStudio/AutoSaves` and
  `~/Documents/ROBLOX/AutoSaves`.

forge tries a busy file again for 5 seconds (Windows can hold the file of a
killed process), and copies and deletes a file on another drive. A failure is a
warning in `recovery.warnings`; it never fails `stop` or `down`.

Limit: two projects with the same place file name, open at the same time, can
match each other's file. `move` keeps the file, so nothing is lost.

## Saving

`forge save` saves the session's Studio, whether forge opened it or found it
already open. `--timeout <s>` bounds the save (30 seconds by default). Session
saves run one at a time and count as activity for the idle timeout.
[`studio.saveMethod`](./config.md#studiosavemethod) selects the method;
`"menu"` is the default.

### Capture saves

Select capture in `rbx-forge.config.ts`:

```ts
import { defineConfig } from "rbx-forge";

export default defineConfig({
	projectType: "luau",
	studio: { saveMethod: "capture" },
});
```

Start the session with `forge up --studio --json`, then edit in Studio. Connect
Studio's Rojo plugin to the session's Rojo before capturing. `forge sync --json`
captures the current Studio and runs syncback with its hooks in one step.
`forge save --json` captures without running syncback; follow it with
`forge syncback --json` when needed. A found Studio can capture too, including
one kept open across sessions after its Rojo connection returns.

A capture carries persisted service children, readable serialized service
properties, service attributes, and service tags. It builds the current
syncback project as a base, retains every declared node with its declared
class, and atomically replaces the syncback input with the assembled place. A
declared node is a key in the project tree, including the tree of a nested
project; content under a `$path` is not declared, so an instance deleted in
Studio leaves the assembled place.
References across services remain intact. Capturing does not show Studio or
move focus; serialization blocks Studio for the duration of that operation.

Studio's runtime reflection determines which service properties are serialized.
The plugin attempts to read each one. Properties it cannot read, including
`UniqueId` and `HistoryId`, keep their base project values.

Reference attributes (`InstanceHandle`) are unsupported by the pinned native
and Rojo attribute codecs. Updating the public reflection database alone does
not add this decoding support. An unsupported service attribute fails with
`capture_rejected` and reason `serialize_failed`; one in captured content fails
with `capture_assembly_failed`. The diagnostic in `error.details.message` names
the service attribute or instance, and the previous place file stays unchanged.

Detected changes to unreadable service properties, collision groups, and
base-material overrides produce warnings naming the affected service and
property. Set those values in the project file. Each service/property pair is
reported once per forge session, including across repeated saves and syncs. See
[the structured warning fields](./json-output.md#the-save-result).

Studio's own syncback churn, including empty `SerializedOverrides` and defaults
of new engine properties, affects capture and menu saves equally.

Snapshots use the same selection. Run `forge open --json`, edit the snapshot,
then run `forge save --place <snapshot> --json` and
`forge syncback --input <snapshot> --json`. A snapshot needs no session or Rojo
connection. Keep it in `.forge/snapshots` until saved: its launch records the
private endpoint used by later captures. An occupied endpoint port returns
`capture_port_in_use`; release the port or open a new snapshot.

`capture_not_connected` means the session's Rojo connection is missing, or the
snapshot has no valid capture marker. `capture_rejected` names a Studio
rejection such as Play mode or a busy serializer. `capture_timeout` means the
capture exceeded its deadline, and `capture_assembly_failed` means the captured
place could not be assembled. The failed save leaves the previous output
intact. See [save errors](./json-output.md#the-save-result).

### Menu saves

With the default `studio.saveMethod: "menu"`, forge waits while Studio opens,
checks that the place is writable,
presses the English File > Save to File menu, and waits for the changed mtime
to settle.

On Windows, every save of a hidden session Studio briefly shows the File menu
and moves keyboard focus to Studio until the user clicks elsewhere. The save
result reports its physical desktop as `user`, even when session status records
its visibility as `hidden`. Saving a visible Studio also takes focus; saving
a snapshot on the separate hidden desktop leaves the user's focus unchanged.

On macOS, forge presses the menu through Accessibility (AX) without activating
Studio. It saves in the background, while minimized, and while the app is hidden;
Studio keeps its focus and visibility. Studio keeps Save to File disabled until
it has been the active app once, which a hidden launch never makes it. When the
item is disabled, forge activates Studio, waits until the item enables, hides
Studio again if it was hidden, gives focus back to the app that had it, and
then saves. Studio shows for about a second, once per Studio process; later
saves stay hidden. When the item stays disabled for a few seconds, for example
during Play mode or while Studio loads, forge restores Studio's visibility and
focus and fails the save with `menu_disabled`. Studio restores a window minimized to
the Dock when it saves, so forge minimizes that window again for up to two
seconds after the press; the window can show briefly. Saves fail with `timeout`
while the screen is locked. Grant Accessibility access to the terminal
running forge in System Settings > Privacy & Security > Accessibility, then
restart that terminal if needed. forge never prompts for this permission. Menu
names must be English. The writable check runs before any AX action, because a
read-only save can activate Studio and switch Space.

When the user asks for syncback after Studio edits, an agent runs
`forge save --json`, then `forge sync --json` through the session, or
`forge syncback --json` directly. Syncback reads the saved place on disk.

A Studio that is not open fails with `studio_not_open`; a modal before the
request fails with `studio_busy`. `save_failed` carries `details.reason`:
`timeout`, `studio_error`, `no_menu_item`, `menu_disabled` (macOS: Save to File
stayed disabled until the deadline), or `permission_denied`. The writable
check stops a read-only place before Studio can show a save error.

`forge save --place <snapshot>` saves the Studio that has that snapshot open,
without using a session. The snapshot's lock must identify a verified Studio
on this computer; a missing or stale lock returns `studio_not_open`. Paths are
relative to the project directory unless absolute. The result reports Studio's
actual desktop. Run `forge syncback --input <snapshot>` after the save to read
its edits back into the project.


A place with Compatibility lighting can show **Lighting Technology Migration**
after its lock file appears. On Windows, forge watches for that prompt during
startup in hidden session windows and on the separate hidden snapshot desktop,
and presses its exact **Continue** button.
Hidden snapshots use a bounded detached watcher, so `forge open` returns
without waiting for the delayed prompt and the watcher ends after Studio
exits, the prompt is dismissed, or its startup deadline expires;
save also checks for it before reporting `studio_busy`. Other dialogs still
require attention, including a hidden modal reported as `studio_busy`. Saves on
the separate hidden snapshot desktop leave the user's focus unchanged; hidden
session saves have the menu and focus cost described above.

Set `Lighting.Technology` explicitly in the Rojo project (for example,
`Voxel`, `ShadowMap`, or `Future`) to avoid the migration prompt. forge keeps
the place as the project builds it and never changes that property.

## Showing and hiding Studio on Windows

`forge show` reveals every top-level window of the session Studio, including
hidden modal dialogs, and activates it. `forge hide` hides those windows
without moving keyboard focus. A re-hide watcher hides new windows while Studio
is hidden and stops when Studio is shown.

Both commands change the same Studio in place: its PID, undo history, open
script tabs, owner, origin, and Rojo stay intact. They never save, close, reopen,
or run syncback, so unsaved edits remain in Studio. They also work on owned and
found session Studios; snapshot Studios are outside these commands.

Requests run in order with session saves and lifecycle changes. Showing an
already shown Studio or hiding an already hidden Studio succeeds without a
change. Neither command takes `--timeout` or `--studio-path`.

The result contains `from`, `to`, `pid`, and `durationMs`; `from` and `to` use
`hidden` and `user` for visibility. `forge status` reports the new visibility
in `services.studio.desktop`.

## Showing and hiding Studio on macOS

`forge hide` hides the session Studio app without moving focus. `forge show`
unhides and activates it, bringing its window to the front. Both change the
same app in place without saving or running syncback, retaining its PID,
undo history, script tabs, owner, origin, and Rojo.

The commands read the app's current hidden state, including a manual Cmd+H.
Their result uses `from` and `to` as app visibility: `hidden` means app-hidden,
`user` means shown. `services.studio.desktop` records the last successful forge
visibility command. Manual Cmd+H or Dock changes do not update this status
marker; the next show or hide reads their actual effect. A restart can open a
visible Studio again; retaining visibility across a restart applies to Windows.

Showing an already shown app or hiding an already hidden app succeeds without
a change. Snapshot Studios are outside these commands. Each place has its own
Studio process, so other open places stay as they are.
