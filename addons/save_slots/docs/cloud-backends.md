# Cloud backends (1.0)

> **Lite edition — read this first.** This document describes the Full
> edition's cloud sync. In **Lite**, the cloud/Steam sync implementation is
> not included in the package at all, and comparison and conflict
> resolution are refused in code: `compare_slot_with_file()` returns
> `"unknown"`, and `resolve_sync_conflict()` and `sync_slot()` return
> `ERR_UNAUTHORIZED` (4) before touching any file, and the sync-conflict
> menu does not ship. Do not build a Lite game flow on the compare /
> resolve / manual-sync API below — it is a Full-edition feature (see
> `README-LITE.md` at the root of the Lite package).

Savestead's cloud sync engine lives in `core/save_cloud_backend.gd`
(`SaveCloudBackend`), and each shipped cloud is a small **transport**
behind it. In 1.0 the manager itself selects the backend (Steam at
`storage_mode` 2, local otherwise) — there is no registration API for
a custom backend yet, so "Writing your own backend" below describes
the transport contract for a fork or a future registration point, not
a drop-in plugin slot.

> **What there is not.** There is no Savestead cloud service, no
> Savestead account system, and no cross-device sync provided by
> Savestead itself. "Cloud" in this addon always means somebody
> else's storage: Valve's Steam Remote Storage (through your game's
> own Steam account), or a folder the player's own sync service
> (Dropbox / Google Drive / OneDrive / Syncthing) moves between
> devices. If neither Steam nor a sync service moves the file, the
> save stays on the one device that wrote it. The Steam backend is
> additionally **experimental and mock-tested only** — it has never
> run against a real Steam client (see "Real-Steam status" below).

## Shipped backends

| Backend | File | `backend_id` | Transport | Selectable? |
|---|---|---|---|---|
| Steam Cloud | `core/save_steam_cloud.gd` (Full edition only — not shipped in Lite) | `steam` | GodotSteam Remote Storage. **EXPERIMENTAL — never tested against real Steam** (see below). Local mirror when Steam is absent. | Yes — `storage_mode` 2. |
| Local folder | `core/save_cloud_folder.gd` (Full edition only — not shipped in Lite) | `folder` | A player-chosen folder on this machine (Dropbox / Google Drive / OneDrive / Syncthing). Same sync rules as Steam; the sync service moves the files between devices. | **No — not wired to any `storage_mode`.** Complete and tested, code-only in 1.0. |
| (base class) | `core/save_cloud_backend.gd` | `base` | No transport: always local-only. The reference for writing your own. | — |

The folder backend is **not** storage_mode 1 ("Player's own cloud folder"):
mode 1 puts the saves *themselves* in the chosen folder. The folder backend
keeps the saves in `user://saves` and *mirrors* them to the folder, so the
game still works when the sync service is paused or the folder is unplugged
— the local mirror is always the truth, exactly like the Steam bridge's.

## How sync works (same for every backend)

- **Local mirror first.** Every write goes to the local `SaveStorage`
  (AES-256 + HMAC, atomic rotation, backups). The raw on-disk bytes — already
  encrypted — are then uploaded. A failed upload never fails the save; it is
  surfaced on `sync_failed` and the cloud copy is marked stale.
- **Compare before overwrite.** An explicit sync downloads the remote copy,
  stages it under the slot's own file name, decodes it through the local
  mirror's read path (vector clock, then embedded timestamp), and installs it
  **only when strictly newer**. A newer local save is kept and the cloud copy
  is re-pushed (heal); a diverged pair surfaces on `sync_conflict` and
  nothing is overwritten or uploaded.
- **Delta-aware.** A slot's cloud copy is its base file **plus** its delta
  sidecar (`<name>.delta`) when one exists. Each side is judged by its
  *effective* save (base merged with its delta), so a delta save converges
  instead of re-triggering a heal on every read. The sync record, by
  contrast, describes exactly the bytes that were uploaded — the base file's
  own clock/timestamp/hash, never a merged clock the uploaded bytes do not
  hold. Installing a remote base removes the local `.delta` sidecar and
  installs the remote delta alongside the base when the remote side has one.
  A delta pulled on its own goes through the same compare (routed through
  its base when the cloud has one; an orphan delta is compared by the
  effective save it would produce), so a diverged or local-newer save
  never loses its local delta to a remote one in the same pull.
- **Validated push.** Uploads are validated before they may replace a
  cloud copy: a `.sav` must decode (the exact file, never a backup
  fallback) to an envelope for its own slot/profile, a `.sav.delta`
  must decode and apply to the local base beside it, and a thumbnail
  must carry its image magic. A corrupt local file therefore cannot
  overwrite the last good cloud copy; the refusal surfaces on
  `sync_failed` and marks the cloud copy stale.
- **Thumbnail freshness.** A thumbnail pull compares against the
  last-synced record: the older agreed cloud picture never replaces a
  newer local one, and a picture cleared by a restore/import is
  deleted and tombstoned in the cloud instead of being pulled back.
- **Deletes delete the whole unit.** Permanently deleting a slot (or a
  `.sav` via `delete_file`) removes its base, delta sidecar and
  thumbnails (every extension) from the cloud too, and purging a
  profile removes its whole `profile-<id>__` namespace, so deleted
  saves cannot be pulled back.
- **Read-path purity.** `read()` / `read_with()` / `verify()`
  are **pure local reads**: they never download, install, or upload. Only an
  explicit sync operation may write. See "Manager call points" below.
- **Trash / restore.** Trash is local-only but records a tombstone, so a
  leftover cloud copy can never resurrect a trashed save. Restoring re-pushes
  (or marks the cloud copy stale and surfaces it when the push cannot happen). Emptying the trash is the permanent delete, so it removes the cloud copies of the trashed saves too (a slot live again with a new save keeps its copy); if a cloud delete cannot be verified, `empty_trash()` reports the failure and a delete tombstone keeps the copy from resurrecting here.
- **Backups are never synced** (`.bak*`, `.sha256` sidecars, transactions,
  staging and rotation files are local-only). Only real save files go to the
  cloud: `.sav` bases, `.sav.delta` sidecars, and thumbnails.
- **Remote storage is flat, namespaced by profile.** The default
  profile's remote names are plain file names (`slot_1.sav`,
  `global.sav`, `slot_1.png`); a non-default profile's files are
  prefixed (`profile-<id>__slot_1.sav`), so profiles never share
  one cloud copy. The shared `global.sav` (the default profile's
  file, `profiles/default/global.sav`) stays unprefixed
  (one shared file); with `global_per_profile` on, each profile's
  own global file is prefixed like its slots. Pulls only install
  the active profile's files, under their plain local names.
  Downloads are validated before install: a save envelope for a
  different slot/profile, a delta that does not decode as a delta,
  or thumbnail bytes without the image magic their extension
  claims are refused and the local copy is kept; a successful
  install first rotates the local backup chain, exactly like a
  local write, so the pre-download copy stays recoverable.
- **Two games, one folder: opt-in game namespace.** The default
  profile's plain names collide when two different games point a
  folder backend at the same synced folder. Call
  `set_game_namespace("mygame")` (token `[A-Za-z0-9_-]{1,64}`;
  invalid tokens are refused and the previous namespace kept,
  `""` clears) and every remote name gains a `game-mygame__`
  prefix, outside the profile prefix
  (`game-mygame__profile-aaa__slot_1.sav`, shared global
  included). Unset — the default — keeps plain names exactly, so
  existing cloud copies are untouched. A namespaced backend never
  pulls plain or other games' files, an un-namespaced backend
  never pulls `game-*` files, and profile purge stays inside the
  game namespace. Setting it after syncing plain names orphans
  the old plain cloud copies (local saves are the truth and
  re-upload namespaced); delete them by hand if unwanted.

## Public cloud API (the protocol)

On any `SaveCloudBackend` (inherited by both shipped backends):

| Member | Meaning |
|---|---|
| `backend_id: String` | `"steam"`, `"folder"`, or your own id. The manager selects by this id. |
| `display_name: String` | Human-readable name for menus / Project Check. |
| `cloud_available: bool` | True only when the transport answers right now. |
| `active_backend: String` | `backend_id` while the cloud answers, `"local"` otherwise. |
| `upload_file(path) -> Error` | Upload one local save/delta/thumbnail after validating it decodes as what its name claims (a corrupt local file never overwrites the cloud copy). OK when the cloud is unavailable (local copy is safe); `ERR_FILE_CORRUPT` on a validation refusal, other `ERR_*` when the backend answered and refused. Emits `sync_failed` on refusal. |
| `download_file(path) -> Error` | Download + compare + maybe-install for one local path. The protocol's "download" verb. |
| `sync_file(path) -> Error` | The explicit sync operation: same as `download_file`. **This is the one read-adjacent operation that may write.** |
| `sync_slot(slot) -> Error` | `sync_file` for a numbered slot. |
| `list_remote_files() -> Array` | Flat remote file names. `[]` without a cloud. |
| `remote_exists(name) -> bool` | Network read, not a write. |
| `delete_remote(name) -> bool` | Delete one remote file by flat name; true only when the cloud copy is verified gone (or the cloud is unavailable and a tombstone defers the delete). |
| `delete_remote_profile_files(profile_id) -> int` | Delete a non-default profile's whole cloud namespace; returns how many files were deleted, or -1 when the cloud answered but a delete could not be verified. The default profile's plain names are never bulk-deleted. |
| `set_game_namespace(token) -> bool` / `get_game_namespace() -> String` | Opt-in `game-<token>__` remote-name prefix for two games sharing one cloud folder (see above). `""` (default) = plain names. |
| `stage_remote_copy(local_path) -> String` | Download the remote twin to a staging file *without* installing it, for `resolve_sync_conflict(slot, staged, "theirs")`. `""` when unavailable / absent / failed. |
| `get_stale_files() -> Dictionary` | `{remote name: reason}` for cloud copies known stale. (`get_stale_cloud_files()` is an alias.) |
| `push_all_to_cloud() -> Error` | Upload every local save file. `ERR_UNAVAILABLE` without a cloud. |
| `pull_all_from_cloud() -> Error` | Download every remote file through the compare step. `ERR_UNAVAILABLE` without a cloud. |
| `refresh_status() -> void` | Re-detect the cloud; updates `cloud_available` / `active_backend`. |
| `sync_failed(path, error, reason)` | Signal: an upload failed after the backend answered. Local save unaffected. |
| `sync_conflict(path, verdict)` | Signal: a download was skipped. Verdict `a_newer` / `diverged` / `unknown` (see `SaveSync`). |

The Steam bridge additionally re-emits these as `steam_sync_failed` /
`steam_sync_conflict` (the older names the manager connects to); new code
should use the generic names. It also keeps the aliases
`push_all_to_steam()` / `pull_all_from_steam()`.

## Writing your own backend

Extend `SaveCloudBackend` (by path, as the shipped backends do — see
`core/save_cloud_folder.gd` (Full edition only — not shipped in Lite), the shortest complete example), set
`backend_id` (unique) and `display_name`, and implement **seven** transport
methods. The base class calls them only when the cloud is available, and
treats any failure as "cloud unreachable, local copy is the truth" — a
backend that leaves the defaults is simply local-only. Never throw from a
transport method; return `false` / empty instead.

```gdscript
class_name MyBackend
extends "res://addons/save_slots/core/save_cloud_backend.gd"

func _init(logger = null) -> void:
    backend_id = "mycloud"
    display_name = "My Cloud"
    super._init(logger)
    sync_state_path = "user://savestead_mycloud_sync.json"  # one record file per backend
    refresh_status()

func _transport_check_available() -> bool:
    # True when the cloud is reachable now. Set last_fallback_reason when false.
    ...

func _transport_upload(remote: String, bytes: PackedByteArray) -> bool:
    # Store `bytes` under the flat remote name `remote`. True on success.
    ...

func _transport_download(remote: String, size: int) -> PackedByteArray:
    # The bytes stored under `remote` (at most `size` bytes; empty on failure).
    ...

func _transport_size(remote: String) -> int:
    # Size in bytes (-1 when unknown, 0 when absent).
    ...

func _transport_exists(remote: String) -> bool:
    ...

func _transport_delete(remote: String) -> void:
    ...

func _transport_list() -> Array:
    # Flat remote file names: ["slot_1.sav", "global.sav", ...]
    ...
```

Rules a custom backend must follow:

- **Flat names only.** The remote name is a flat file name
  (`remote_name_for(path)`, profile-prefixed where applicable);
  never invent subfolders — the base class stages, compares, and
  installs by file name, and signatures are bound to the local name.
- **Bytes are opaque.** Upload exactly the bytes you are given; download
  exactly the bytes you stored. The base class handles encryption,
  checksums, and delta merging; the transport must not transform bytes.
- **One record file per backend.** Set `sync_state_path` to a distinct
  `user://savestead_<id>_sync.json` (the Steam bridge uses
  `user://savestead_steam_sync.json`).
  The record holds timestamps, clocks, and hashes only — never save content.
- **Availability is the transport's job.** `_transport_check_available()`
  is the only place that decides `cloud_available`. Everything else in the
  base class trusts it.

## How the manager wires a backend

> The backend files do **not** wire themselves into the manager —
> `save_manager.gd` picks the backend in `_ready()` (see below). This section
> documents that integration for anyone writing a custom backend.

**How the manager picks the backend.** In `_ready()` the manager
picks the storage backend:

```gdscript
if int(_setting("storage_mode", 0)) == SaveSteamCloud.STORAGE_MODE_PLATFORM_CLOUD:  # 2
    storage = SaveSteamCloud.new(logger)
else:
    storage = SaveStorage.new(logger)
```

and, only when `storage is SaveSteamCloud`, connects:

```gdscript
storage.steam_sync_failed.connect(func(p, e, r): steam_sync_failed.emit(p, e, r))
storage.steam_sync_conflict.connect(_on_steam_sync_conflict)
```

`_on_steam_sync_conflict` forwards `diverged`/`unknown` to the sync-conflict
UI via `stage_remote_copy()` and treats `a_newer` as informational (already
healed). That contract is **unchanged**: the Steam bridge still emits the
`steam_*` signals, and `stage_remote_copy()` / `push_all_to_steam()` /
`pull_all_from_steam()` still exist as aliases.

**How the manager syncs.** Since
`read()` / `read_with()` / `verify()` never sync, the manager calls the explicit
sync itself wherever it wants the cloud copy:

1. **Load path** — at the start of `_load_game_transaction()`, before `_read_save_file()`, the manager syncs:
   ```gdscript
   if storage is SaveCloudBackend and storage.cloud_available:
       storage.sync_file(_slot_path(slot))
   ```
   Guard with `has_method("sync_file")` (or `is SaveCloudBackend`) so plain
   `SaveStorage` keeps working. Do **not** put the sync inside
   `_read_save_file()` itself — that would reintroduce a hidden sync on the
   read path.
2. **Slot info / menus must NOT sync.** `get_slot_info()` and `verify_save()`
   intentionally stay pure reads now (opening a slot menu no longer triggers
   installs or heal uploads). Do not add sync calls there.
3. **A manager-level sync API** — `sync_slot(slot) -> Error` (delegating to `storage.sync_file`) lets
   a game can sync on demand (e.g. a "Sync now" button, or before showing the
   Continue screen), and call it from the title menu's Continue path if the
   game wants the freshest cloud copy before loading.
4. **Signal migration (optional, backwards-compatible):** the manager may
   connect to the generic `sync_failed` / `sync_conflict` signals instead of
   the `steam_*` ones — both fire on the Steam bridge. Keep the `steam_*`
   connections until the generic ones are wired, or connect both (they are
   the same events under two names; connecting both would double-emit the
   manager's own signals, so pick one).
5. **Folder backend selection:** the folder backend is complete and
   tested but **not wired to any `storage_mode` value in 1.0**, so there
   is no setting that selects it. If you wire it in your own fork, the
   selection rule should be: `storage_mode == 2` →
   Steam bridge; a new mode (or a folder path setting) → folder backend with
   `set_cloud_folder(player_chosen_path)` called before any save; anything
   else → `SaveStorage`. The backend's own `backend_id` (`"steam"` /
   `"folder"`) is the value to switch on — do not branch on the class again
   for each new backend; instantiate by id.

**Default selection rule (unchanged):** Steam when `storage_mode == 2`,
local (`SaveStorage`) otherwise. The folder backend has no mode yet and is
never selected by default.

## Real-Steam status

**Nothing here proves anything about real Steam.** The Steam bridge
has never run against a real Steam client, a real App ID, or a real
GodotSteam install. All Steam verification is against fake transports
(a fake GodotSteam singleton, a local folder, an in-memory backend).
Treat Steam sync as **experimental and unproven** until you have
tested it with your own Steam account and App ID; if Steam is absent
or init fails, saves stay local and nothing is lost.
