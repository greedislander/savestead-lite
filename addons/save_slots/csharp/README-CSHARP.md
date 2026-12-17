> Lite note: wrapper methods for Full-only features (profiles, Steam/cloud sync, transfer, world persistence) refuse on the GDScript side in Lite; see `README-LITE.md` for the exact cuts.

# Savestead from C# — typed wrapper

> **Status: verified to compile with dotnet 8.0.428 + Godot.NET.Sdk
> 4.7.2 (0 errors, 0 warnings) and to run inside a real Godot .NET
> 4.7.2 project (headless runtime checks pass). The latest wrapper
> changes were re-verified by a dotnet build; the runtime checks
> predate them, so if anything misbehaves in your project the
> `Call(...)` fallback in the main README always works.

Savestead itself is GDScript. This folder adds the typed wrapper:
`Savestead.cs` — one `Node` that forwards
to the `/root/SaveManager` autoload with typed methods and C# signals. It
is a **wrapper only, not a rewrite**: no saving logic lives in C#.

## Install

1. Use a Godot **C# (.NET)** project with the Savestead plugin enabled.
2. Copy this `csharp/` folder into your project (e.g. `res://addons/save_slots/csharp/`
   is already where it ships — your `.csproj` picks up `*.cs` automatically).
3. Rebuild the project once so the `Savestead.SaveManager` type exists.

## Use

```csharp
using Godot;
using Savestead;

public partial class Game : Node
{
    private Savestead.SaveManager saves;

    public override void _Ready()
    {
        saves = Savestead.SaveManager.For(this);
        saves.Loaded += slot => GD.Print("loaded slot ", slot);
        saves.SaveFailed += (slot, err) => GD.Print("save/load failed: ", err);
    }

    private void OnNewGamePressed()
    {
        saves.NewGame(1);
        GetTree().ChangeSceneToFile("res://level_1.tscn");
    }

    private async void OnSavePressed()
    {
        // Awaitable: returns the REAL on-disk result.
        var err = await saves.SaveGameAsync();
        if (err != Error.Ok) GD.Print("save failed: ", err);
        else GD.Print("saved!");
    }

    private void OnContinuePressed() => saves.ContinueGame();
}
```

## What is wrapped

| Area | Methods |
|---|---|
| New game / save / load | `NewGame`, `SaveGame`, `SaveGameAsync`, `SaveGameStaged`, `RefreshSteamStatus`, `SetGameNamespace`, `GetGameNamespace`, `SaveCurrentState`, `SaveAtPoint`, `ScheduleSave`, `LoadGame`, `ContinueGame`, `ReloadLastSave`, `EndRun`, `EndSession` |
| Migrations | `RegisterMigration`, `MigrateRenameFlag`, `MigrateRenameCustom`, `MigrateRenameState`, `PreviewMigration`, `DryRunMigration`, `RunMigrationDryRun` |
| Flags | `SetFlag`, `GetFlag` / `GetFlag<T>` / `GetFlagBool/Int/String`, `HasFlag`, `AddToCounter` |
| Custom (per-slot) | `SetCustom`, `GetCustom` / `GetCustom<T>` |
| Global (shared) | `SetGlobal`, `GetGlobal` / `GetGlobal<T>`, `HasGlobal`, `EraseGlobal`, `AddToGlobalCounter` |
| Profiles | `CreateProfile`, `ListProfiles`, `GetActiveProfile`, `GetActiveProfileId`, `SetActiveProfile`, `RenameProfile`, `DeleteProfile`, `PurgeProfileFiles` |
| Slots | `HasSave`, `GetSlotInfo`, `GetLastSlot`, `GetDiscoveredSlotIds`, `GetDiscoveredSlotCount`, `GetSlotLimit`, `ListSlots`, `DeleteSlot`, `DeleteSlotPermanently`, `CopySlot`, `RestoreBackup`, `GetBackups`, `GetSlotName`, `SetSlotName`, `SetSlotSummary` |
| Info | `GetSaveMode`, `IsProtected`, `GetSaveFolder`, `SetSaveFolder`, `ResetSaveFolder`, `GetSaveFiles`, `RegisterSceneAlias` |
| Signals | `Saved`, `SaveSkipped`, `Loaded`, `SaveFailed`, `NewGameStarted`, `SessionEnded`, `CheckpointRestored`, `SlotDeleted`, `FlagChanged`, `AboutToSave`, `TamperDetected`, `UserSettingChanged`, `GlobalChanged`, `SlotRenamed`, `FilesChanged`, `SyncConflict`, `SteamSyncFailed`, `SteamSyncConflict`, `SaveFolderChanged`, `ProfileAdded`, `ProfileRemoved`, `ProfileRenamed`, `ActiveProfileChanged`, `MigrationApplied`, `ValidationFailed`, `LoadPhaseChanged`, `DuplicateUuidFixed`, `LoadProgress`, `LiveDataChanged`, `SaveProgress` |

## Saving: fire-and-forget vs awaitable

`SaveGame()` is fire-and-forget: `Ok` means the save was accepted and
queued for a background write, NOT "written to disk" — `Saved` is the
completion signal. `SaveGameAsync()` is the
awaitable path: `await saves.SaveGameAsync()` completes only after the
bytes are really written and verified on disk (verify-after-save is always on),
returning the write's real `Error` — use it before showing "Saved!",
quitting, or changing scenes. A synchronous refusal (no active slot,
busy, invalid slot) returns its `Error` immediately, without awaiting.

## Load is fire-and-forget

`await` on a GDScript coroutine is not available from C#, so the final
load result arrives on `Loaded` (success) or `SaveFailed` (failure).
`LoadGame`, `ContinueGame` and `ReloadLastSave` return an `Error` for the
immediate outcome: `Error.Ok` means the load started, anything else is a
refusal that emits no signal (invalid slot, another load running, no save
to continue, no active session) — check it instead of waiting forever for
a signal that will never come. `EndRun()` likewise returns the delete's
real `Error`.

## Migrations from C#

Raise the game's `save_version` (Project Settings → Savestead → General),
register migrations, and they run automatically when an older save loads:

```csharp
// No code: a flag was renamed in v2.
saves.MigrateRenameFlag(1, "bossdead", "boss_dead");

// Custom code: the method takes the decoded save Dictionary and must
// return it. Bind it with new Callable(this, "MethodName").
saves.RegisterMigration(1, new Callable(this, "MigrateV1ToV2"));

private Godot.Collections.Dictionary MigrateV1ToV2(Godot.Collections.Dictionary d)
{
    var custom = (Godot.Collections.Dictionary)d["custom"];
    custom["gold"] = (int)custom["gold"] * 10;
    return d;
}
```

`PreviewMigration(slot)`, `DryRunMigration(data)` and
`RunMigrationDryRun(data)` preview the chain without touching any file;
when a load actually migrates a save, `MigrationApplied` fires with the
list of applied steps. Note: migrations cover slot saves only — the
shared `global.sav` migrates through GDScript `migrate_rename_global()` / `migrate_global()` (not wrapped; use the `Call(...)` fallback).

> **Lite edition:** custom migrations are a Full-edition feature. In Lite,
> `RegisterMigration` / `MigrateRename*` are refused by the GDScript side
> (a `push_error`; only the built-in 1→2 format migration runs), so
> `PreviewMigration` / `DryRunMigration` report nothing applied and a load
> restores the save unmigrated. The wrapper forwards the calls exactly as
> in Full — the refusal comes from Lite itself, not from C#.

## Signals

All 30 public GDScript signals are forwarded with the same names in
PascalCase, including `DuplicateUuidFixed`, `LoadProgress`,
`LiveDataChanged` and `SaveProgress` (staged-save progress).

- `Saved` / `SaveFailed` — save completion (use `SaveGameAsync` instead
  when you can await).
- `SaveSkipped` — an autosave was skipped because nothing changed since
  the last write (`SaveGame` still returns `Ok` for a skip).
- `Loaded` / `NewGameStarted` / `SessionEnded` / `CheckpointRestored` —
  session lifecycle.
- `SyncConflict` / `SteamSyncFailed` / `SteamSyncConflict` — cloud-sync
  outcomes. A Steam upload failure is never also a `SaveFailed`: the
  local save succeeded.
- `MigrationApplied` — a load migrated an old save (list of applied steps).
- `SlotDeleted`, `SlotRenamed`, `FilesChanged`, `SaveFolderChanged` —
  file bookkeeping.
- `ProfileAdded` / `ProfileRemoved` / `ProfileRenamed` /
  `ActiveProfileChanged` — profile events.
- `TamperDetected`, `ValidationFailed`, `AboutToSave`, `UserSettingChanged`,
  `GlobalChanged`, `FlagChanged`, `LoadPhaseChanged` — the rest.

One GDScript signal is NOT forwarded: `async_save_write_finished`
(documented internal — `SaveGameAsync()` consumes it through the
GDScript coroutine instead of exposing it).

## Not wrapped (by design)

World persistence, serialization providers, the load pipeline
and the editor tools stay GDScript-only: they are configured in the editor
or from GDScript, and a C# game uses them through the same save/load calls
above. Nodes such as `SaveProperties` and `SavePoint2D` work in the editor
and need no code in either language.

## Version history

- **1.0** — `SaveGameAsync()`, migration wrappers, all 30
  signals, `DeleteSlot()` returns `Error`, plus `DeleteSlotPermanently()`,
  `GetDiscoveredSlotCount()`, `GetSlotLimit()`, `ScheduleSave()`.
  Probe: 70/70 runtime checks in a real Godot .NET 4.7.2 project
  (first wrapper verified 27/27 on 2026-12-06).
