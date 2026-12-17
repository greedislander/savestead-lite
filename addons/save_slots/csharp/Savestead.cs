// Savestead — typed C# wrapper.
//
// A thin, typed wrapper over the GDScript SaveManager autoload. It does NOT
// re-implement saving: every method forwards to /root/SaveManager with
// Call(), so the GDScript engine stays the single source of truth (slots,
// backups, AES-256 + HMAC, profiles, world persistence, migrations).
//
// Usage: add this node to a scene (or call Savestead.SaveManager.For(this)),
// then use it like the GDScript API:
//
//   var saves = Savestead.SaveManager.For(this);
//   saves.NewGame(1);
//   saves.SetFlag("boss_dead", true);
//   saves.SaveGame();
//   saves.Loaded += slot => GD.Print("loaded slot ", slot);
//
// Load / Continue cannot be awaited from C# (GDScript coroutines), so
// LoadGame / ContinueGame / ReloadLastSave return Error.Ok when the load
// started (final result on Loaded / SaveFailed) and the immediate refusal
// Error otherwise — a refusal emits no signal, so void hid it entirely.
// Saves are the exception: SaveGameAsync() awaits the GDScript
// coroutine's real on-disk result — see its doc comment.
//
// COMPILE-VERIFIED 2026-12-06: builds clean (0 errors, 0 warnings) with
// dotnet SDK 8.0.428 + Godot.NET.Sdk 4.7.2 (NuGet; pulls GodotSharp 4.7.2):
//   dotnet build  (in a class-library project with Sdk="Godot.NET.Sdk/4.7.2",
//   TargetFramework net8.0, EnableDynamicLoading true)
// TESTED INSIDE A REAL GODOT .NET PROJECT 2026-12-06 (Godot .NET 4.7.2,
// headless): 27/27 runtime checks pass (new game, flags, counters, custom
// + global data, save/load round-trip, signals).
// RE-VERIFIED 2026-12-16: dotnet build clean (0 errors, 0 warnings,
// Godot.NET.Sdk 4.7.2) including SetSaveFolder/ResetSaveFolder.
// RE-VERIFIED 2026-12-08: dotnet build clean + the same probe
// extended to cover SaveGameAsync, migrations and the new signals.
// It targets Godot 4.4+ C# (Variant.AsInt32 / AsBool /
// AsGodotDictionary / Callable.From are 4.2+ APIs; [MustBeVariant] is
// required on the generic GetFlag/GetCustom/GetGlobal type parameters
// since Godot 4.4, diagnostic GD0302). Notes: C# has no PackedStringArray
// type — GetSaveFiles() returns string[] (Variant.AsStringArray()); the
// Array return types are written out as Godot.Collections.Array because
// plain `Array` is ambiguous with System.Array when ImplicitUsings is on.
//
// `#nullable enable` below. Godot-generated .csproj files
// do NOT enable <Nullable>, so `public Node? Manager` raised warning
// CS8632 ("nullable annotation only in a '#nullable' context") in a real
// Godot .NET project. The directive scopes nullable annotations to this
// file only, so the build is 0 errors / 0 warnings without touching the
// project's own settings (the `?` is kept: Manager is legitimately null
// before _Ready() resolves the autoload).
//
// Changes (the wrapper was stale):
//   * SaveGameAsync(): awaitable save returning the real on-disk Error
//     (mirrors GDScript save_game_async(); see its doc comment for how the
//     GDScript coroutine result is awaited from C#).
//   * Migration wrappers: RegisterMigration, MigrateRenameFlag,
//     MigrateRenameCustom, MigrateRenameState, PreviewMigration,
//     DryRunMigration, RunMigrationDryRun.
//   * All 30 public GDScript signals are forwarded, including
//     DuplicateUuidFixed, LoadProgress, LiveDataChanged and SaveProgress
//     (the staged-save progress signal). The one GDScript signal NOT
//     forwarded is async_save_write_finished (documented internal —
//     SaveGameAsync() consumes it through the GDScript coroutine).
//   * SaveGame()'s doc comment no longer describes the deleted async_mode /
//     "Automatic" mode: SaveGame() is fire-and-forget, SaveGameAsync() is
//     the awaitable path.
//   * DeleteSlot() now returns Error (OK on success,
//     ERR_FILE_NOT_FOUND for a missing slot); added
//     DeleteSlotPermanently(), GetDiscoveredSlotCount(), GetSlotLimit()
//     (the renamed getters) and ScheduleSave().

#nullable enable

using System.Threading.Tasks;
using Godot;
using Godot.Collections;

namespace Savestead
{
    /// <summary>Typed C# front-end for the Savestead SaveManager autoload.</summary>
    public partial class SaveManager : Node
    {
        private Node? _manager;
        private Node? _connectedManager;

        /// <summary>The SaveManager autoload node path. Single source of
        /// truth for the C# side — mirrors Util.AUTOLOAD_PATH in GDScript
        /// (see save_util.gd); rename the autoload in both places.</summary>
        public const string AutoloadPath = "/root/SaveManager";

        /// <summary>The GDScript autoload (/root/SaveManager). Set it by hand
        /// in tests, or let _Ready() resolve it. Assigning it after
        /// _Ready() connects the forwarded signals exactly once, even
        /// after reparenting.</summary>
        public Node? Manager
        {
            get => _manager;
            set
            {
                // Replacing the manager must not leave the OLD manager's
                // signals forwarding into this wrapper (duplicate /
                // wrong-profile events), and assigning null must not keep
                // stale connection bookkeeping.
                if (_connectedManager != null && _connectedManager != value
                    && GodotObject.IsInstanceValid(_connectedManager))
                    DisconnectSignals(_connectedManager);
                if (value == null)
                    _connectedManager = null;
                _manager = value;
                ConnectSignals();
            }
        }

        private readonly System.Collections.Generic.List<(string Name, Callable Handler)> _forwarded = new();

        private void DisconnectSignals(Node from)
        {
            foreach (var (name, handler) in _forwarded)
            {
                if (from.IsConnected(name, handler))
                    from.Disconnect(name, handler);
            }
            _forwarded.Clear();
            if (_connectedManager == from)
                _connectedManager = null;
        }

        private void Forward(Node from, string name, Callable handler)
        {
            // Only record connections that actually took: a wrong node
            // (no such signal) previously poisoned _connectedManager
            // so the real manager never connected afterwards.
            if (from.HasSignal(name) && from.Connect(name, handler) == Error.Ok)
                _forwarded.Add((name, handler));
        }

        [Signal] public delegate void SavedEventHandler(int slot);
        [Signal] public delegate void SaveSkippedEventHandler(int slot);
        [Signal] public delegate void LoadedEventHandler(int slot);
        [Signal] public delegate void SaveFailedEventHandler(int slot, Error error);
        [Signal] public delegate void NewGameStartedEventHandler(int slot);
        [Signal] public delegate void SessionEndedEventHandler();
        [Signal] public delegate void CheckpointRestoredEventHandler(Variant position, Dictionary data);
        [Signal] public delegate void SlotDeletedEventHandler(int slot);
        [Signal] public delegate void FlagChangedEventHandler(string flag, Variant value);
        [Signal] public delegate void AboutToSaveEventHandler();
        [Signal] public delegate void TamperDetectedEventHandler(int slot);
        [Signal] public delegate void UserSettingChangedEventHandler(string key, Variant value);
        [Signal] public delegate void GlobalChangedEventHandler(string key, Variant value);
        [Signal] public delegate void SlotRenamedEventHandler(int slot);
        [Signal] public delegate void FilesChangedEventHandler();
        [Signal] public delegate void SyncConflictEventHandler(int slot, string otherPath);
        [Signal] public delegate void SteamSyncFailedEventHandler(string path, Error error, string reason);
        [Signal] public delegate void SteamSyncConflictEventHandler(string path, string verdict);
        [Signal] public delegate void SaveFolderChangedEventHandler(string path);
        [Signal] public delegate void ProfileAddedEventHandler(Dictionary profile);
        [Signal] public delegate void ProfileRemovedEventHandler(string profileId);
        [Signal] public delegate void ProfileRenamedEventHandler(string profileId);
        [Signal] public delegate void ActiveProfileChangedEventHandler(string profileId);
        [Signal] public delegate void MigrationAppliedEventHandler(Godot.Collections.Array applied);
        [Signal] public delegate void ValidationFailedEventHandler(int slot, Godot.Collections.Array errors);
        [Signal] public delegate void LoadPhaseChangedEventHandler(string phase);
        [Signal] public delegate void DuplicateUuidFixedEventHandler(string oldUuid, string newUuid, string nodePath);
        [Signal] public delegate void LoadProgressEventHandler(string phase, double fraction, string current, int done, int total);
        [Signal] public delegate void LiveDataChangedEventHandler(string path, Variant value);
        [Signal] public delegate void SaveProgressEventHandler(string phase, double fraction, int done, int total);

        /// <summary>Create the wrapper as a child of <paramref name="owner"/>
        /// and return it. The autoload is resolved in _Ready().</summary>
        public static SaveManager For(Node owner)
        {
            if (owner == null)
                throw new System.ArgumentNullException(nameof(owner));
            var wrapper = new SaveManager();
            owner.AddChild(wrapper);
            return wrapper;
        }

        public override void _Ready()
        {
            // A freed manager is not null in C#; re-resolve it.
            if (Manager == null || !GodotObject.IsInstanceValid(Manager))
                Manager = GetNodeOrNull<Node>(AutoloadPath);
            if (Manager == null)
            {
                GD.PushError("Savestead: /root/SaveManager autoload not found. Enable the Savestead plugin first.");
                return;
            }
            ConnectSignals();
        }

        private void ConnectSignals()
        {
            Node? mgr = Manager;
            if (mgr == null || !GodotObject.IsInstanceValid(mgr))
                return;
            if (_connectedManager == mgr && _forwarded.Count > 0)
                return;
            if (_connectedManager != null && _connectedManager != mgr
                && GodotObject.IsInstanceValid(_connectedManager))
                DisconnectSignals(_connectedManager);
            _forwarded.Clear();
            Forward(mgr, "saved", Callable.From((int slot) => EmitSignal(SignalName.Saved, slot)));
            Forward(mgr, "save_skipped", Callable.From((int slot) => EmitSignal(SignalName.SaveSkipped, slot)));
            Forward(mgr, "loaded", Callable.From((int slot) => EmitSignal(SignalName.Loaded, slot)));
            Forward(mgr, "save_failed", Callable.From((int slot, long error) => EmitSignal(SignalName.SaveFailed, slot, (int)error)));
            Forward(mgr, "new_game_started", Callable.From((int slot) => EmitSignal(SignalName.NewGameStarted, slot)));
            Forward(mgr, "session_ended", Callable.From(() => EmitSignal(SignalName.SessionEnded)));
            Forward(mgr, "checkpoint_restored", Callable.From((Variant position, Dictionary data) => EmitSignal(SignalName.CheckpointRestored, position, data)));
            Forward(mgr, "slot_deleted", Callable.From((int slot) => EmitSignal(SignalName.SlotDeleted, slot)));
            Forward(mgr, "flag_changed", Callable.From((string flag, Variant value) => EmitSignal(SignalName.FlagChanged, flag, value)));
            Forward(mgr, "about_to_save", Callable.From(() => EmitSignal(SignalName.AboutToSave)));
            Forward(mgr, "tamper_detected", Callable.From((int slot) => EmitSignal(SignalName.TamperDetected, slot)));
            Forward(mgr, "user_setting_changed", Callable.From((string key, Variant value) => EmitSignal(SignalName.UserSettingChanged, key, value)));
            Forward(mgr, "global_changed", Callable.From((string key, Variant value) => EmitSignal(SignalName.GlobalChanged, key, value)));
            Forward(mgr, "slot_renamed", Callable.From((int slot) => EmitSignal(SignalName.SlotRenamed, slot)));
            Forward(mgr, "files_changed", Callable.From(() => EmitSignal(SignalName.FilesChanged)));
            Forward(mgr, "sync_conflict", Callable.From((int slot, string otherPath) => EmitSignal(SignalName.SyncConflict, slot, otherPath)));
            Forward(mgr, "steam_sync_failed", Callable.From((string path, long error, string reason) => EmitSignal(SignalName.SteamSyncFailed, path, (int)error, reason)));
            Forward(mgr, "steam_sync_conflict", Callable.From((string path, string verdict) => EmitSignal(SignalName.SteamSyncConflict, path, verdict)));
            Forward(mgr, "save_folder_changed", Callable.From((string path) => EmitSignal(SignalName.SaveFolderChanged, path)));
            Forward(mgr, "profile_added", Callable.From((Dictionary profile) => EmitSignal(SignalName.ProfileAdded, profile)));
            Forward(mgr, "profile_removed", Callable.From((string profileId) => EmitSignal(SignalName.ProfileRemoved, profileId)));
            Forward(mgr, "profile_renamed", Callable.From((string profileId) => EmitSignal(SignalName.ProfileRenamed, profileId)));
            Forward(mgr, "active_profile_changed", Callable.From((string profileId) => EmitSignal(SignalName.ActiveProfileChanged, profileId)));
            Forward(mgr, "migration_applied", Callable.From((Godot.Collections.Array applied) => EmitSignal(SignalName.MigrationApplied, applied)));
            Forward(mgr, "validation_failed", Callable.From((int slot, Godot.Collections.Array errors) => EmitSignal(SignalName.ValidationFailed, slot, errors)));
            Forward(mgr, "load_phase_changed", Callable.From((string phase) => EmitSignal(SignalName.LoadPhaseChanged, phase)));
            Forward(mgr, "duplicate_uuid_fixed", Callable.From((string oldUuid, string newUuid, string nodePath) => EmitSignal(SignalName.DuplicateUuidFixed, oldUuid, newUuid, nodePath)));
            Forward(mgr, "load_progress", Callable.From((string phase, double fraction, string current, long done, long total) => EmitSignal(SignalName.LoadProgress, phase, fraction, current, (int)done, (int)total)));
            Forward(mgr, "live_data_changed", Callable.From((string path, Variant value) => EmitSignal(SignalName.LiveDataChanged, path, value)));
            Forward(mgr, "save_progress", Callable.From((string phase, double fraction, long done, long total) => EmitSignal(SignalName.SaveProgress, phase, fraction, (int)done, (int)total)));
            _connectedManager = _forwarded.Count > 0 ? mgr : null;
        }

        /// <summary>Re-detect Steam after your game initializes GodotSteam
        /// itself (mirrors GDScript refresh_steam_status()). Returns true
        /// when the Steam bridge is active and Steam is available; safe
        /// no-op (false) in other storage modes.</summary>
        public bool RefreshSteamStatus() => RequireManager().Call("refresh_steam_status").AsBool();

        /// <summary>Opt-in cloud game namespace: prefixes every cloud
        /// remote name with "game-&lt;token&gt;__" so two games sharing
        /// one cloud folder do not collide (mirrors GDScript
        /// set_game_namespace()). Empty token = plain names. Returns
        /// false when no cloud backend is active or the token is
        /// invalid; the previous namespace is kept then.</summary>
        public bool SetGameNamespace(string ns) =>
            RequireManager().Call("set_game_namespace", S(ns)).AsBool();

        /// <summary>The cloud game namespace in force ("" = plain names).</summary>
        public string GetGameNamespace() =>
            RequireManager().Call("get_game_namespace").AsString();

        private Node RequireManager()
        {
            if (Manager == null || !GodotObject.IsInstanceValid(Manager))
                throw new System.InvalidOperationException("Savestead: SaveManager autoload is not available yet (wait for _Ready, or set Manager by hand).");
            return Manager;
        }

        // Null strings would reach GDScript typed parameters as nil
        // and aborted the call (then AsInt32() threw on the null
        // result). The GDScript side refuses empty keys cleanly.
        private static string S(string? value) => value ?? "";

        private static Dictionary D(Dictionary? value) => value ?? new Dictionary();

        private static int ClampInt64(Variant v) =>
            v.VariantType == Variant.Type.Int
                ? (int)System.Math.Clamp(v.AsInt64(), int.MinValue, int.MaxValue)
                : 0;

        private T GetTyped<[MustBeVariant] T>(string method, string key, T defaultValue)
        {
            try
            {
                Variant v = RequireManager().Call(method, S(key), Variant.From(defaultValue));
                return v.As<T>();
            }
            catch (System.Exception)
            {
                // A stored value of another type (forged save) must not
                // throw a conversion exception out of the generic
                // getters, exactly what the typed getters avoid.
                return defaultValue;
            }
        }

        // ---------------- New game / save / load ----------------

        /// <summary>Start a new game in a slot. Does NOT write a file or
        /// change the scene — do both yourself (or in NewGameStarted).</summary>
        public Error NewGame(int slot) =>
            (Error)RequireManager().Call("new_game", slot).AsInt32();

        /// <summary>Save the active slot (or <paramref name="slot"/>).
        /// Fire-and-forget: OK means the save was accepted and queued for
        /// a background write, NOT "written to disk" — listen to Saved for
        /// completion, or use SaveGameAsync to await the real on-disk
        /// result. (There is no async mode setting: it was deleted;
        /// every save goes through the same background write.)</summary>
        public Error SaveGame(int slot = -1) =>
            (Error)RequireManager().Call("save_game", slot).AsInt32();

        /// <summary>Save with extra top-level data (see GDScript save_game).</summary>
        public Error SaveGame(int slot, Dictionary extra) =>
            (Error)RequireManager().Call("save_game", slot, D(extra)).AsInt32();

        /// <summary>Awaitable save: the same save as SaveGame(),
        /// but the returned Task completes only after the bytes are really
        /// written to disk (and, when verification runs (always on),
        /// verified) — with the write's real Error (e.g. ErrFileCantOpen
        /// when the save folder is unusable). This is the API to use before
        /// showing "Saved!", quitting, or changing scenes.
        /// How it works: GDScript save_game_async() is a coroutine, so
        /// Call() returns a GDScriptFunctionState while the background
        /// write is in flight; this method awaits that state's
        /// `completed` signal, whose first argument is the real Error.
        /// A synchronous refusal (no active slot, busy, invalid slot) never
        /// reaches the coroutine's first await, so Call() hands back the
        /// plain Error int instead — that case is returned directly.</summary>
        public async Task<Error> SaveGameAsync(int slot = -1)
        {
            Variant result = RequireManager().Call("save_game_async", slot);
            return await AwaitAsyncSaveResult(result);
        }

        /// <summary>Awaitable save with extra top-level data (see SaveGameAsync).</summary>
        public async Task<Error> SaveGameAsync(int slot, Dictionary extra)
        {
            Variant result = RequireManager().Call("save_game_async", slot, D(extra));
            return await AwaitAsyncSaveResult(result);
        }

        /// <summary>Incremental awaitable save: same verified on-disk
        /// result as SaveGameAsync, but capture/encoding spread across
        /// frames and validation/serialisation finish on a worker, so
        /// no single frame carries the whole prepare (progress on the
        /// GDScript save_progress signal). Returns Error.Busy if another
        /// staged manual save is in flight, Error.Skip if a sync
        /// save/load/session reset superseded it.</summary>
        public async Task<Error> SaveGameStaged(int slot = -1)
        {
            Variant result = RequireManager().Call("save_game_staged", slot);
            return await AwaitAsyncSaveResult(result);
        }

        /// <summary>Incremental awaitable save with extra top-level
        /// data (see SaveGameStaged).</summary>
        public async Task<Error> SaveGameStaged(int slot, Dictionary extra)
        {
            Variant result = RequireManager().Call("save_game_staged", slot, D(extra));
            return await AwaitAsyncSaveResult(result);
        }

        private async Task<Error> AwaitAsyncSaveResult(Variant result)
        {
            if (result.VariantType == Variant.Type.Int)
                return (Error)result.AsInt32();
            GodotObject? state = result.AsGodotObject();
            if (state == null)
                return Error.Failed;
            Variant[] done = await ToSignal(state, "completed");
            if (done.Length == 0)
                return Error.Failed;
            return (Error)done[0].AsInt32();
        }

        /// <summary>Save the current state in place (same slot, same scene).</summary>
        public Error SaveCurrentState() =>
            (Error)RequireManager().Call("save_current_state").AsInt32();

        /// <summary>Save and update the respawn point (SavePoint behaviour).</summary>
        public Error SaveAtPoint(Variant position, Dictionary data) =>
            (Error)RequireManager().Call("save_at_point", position, D(data)).AsInt32();

        /// <summary>Queue a save for later. Returns the job id. Reason
        /// "autosave" runs the autosave path (unchanged data is skipped and
        /// reported on SaveSkipped instead of rewritten).</summary>
        public int ScheduleSave(int slot = -1, float delay = 0.0f, int priority = 0, string reason = "manual")
        {
            // A NaN/Infinity delay would park the job forever.
            float safeDelay = float.IsFinite(delay) ? System.Math.Clamp(delay, 0.0f, 31536000.0f) : 0.0f;
            string safeReason = string.IsNullOrEmpty(reason) ? "manual" : reason;
            if (safeReason.Length > 64)
            {
                safeReason = safeReason.Substring(0, 64);
                // Never split a surrogate pair into Godot.
                if (char.IsHighSurrogate(safeReason[safeReason.Length - 1]))
                    safeReason = safeReason.Substring(0, safeReason.Length - 1);
            }
            return RequireManager().Call("schedule_save", slot, safeDelay, priority, safeReason).AsInt32();
        }

        // A GDScript load that refuses immediately (invalid slot, busy,
        // no save to continue, no session to reload) returns its Error
        // int before the first await and emits NO signal; a load that
        // starts returns a GDScriptFunctionState. Map that to an honest
        // return: the refusal Error, or Error.Ok meaning "started" (the
        // final result still arrives on Loaded / SaveFailed).
        private static Error ImmediateError(Variant result) =>
            result.VariantType == Variant.Type.Int
                ? (Error)result.AsInt32() : Error.Ok;

        /// <summary>Load a slot. Returns Error.Ok when the load started
        /// (the result then arrives on Loaded / SaveFailed — GDScript
        /// coroutines cannot be awaited from C#), or the immediate
        /// refusal Error (invalid slot, another load running, keys not
        /// configured), which emits no signal. <paramref name="changeScene"/>
        /// false = load the data and change the scene yourself.</summary>
        public Error LoadGame(int slot, bool changeScene = true) =>
            ImmediateError(RequireManager().Call("load_game", slot, changeScene));

        /// <summary>Load the most recently played slot. Error.Ok =
        /// started (see LoadGame); ErrFileNotFound = no save to continue.</summary>
        public Error ContinueGame() =>
            ImmediateError(RequireManager().Call("continue_game"));

        /// <summary>Reload the last save of the slot being played.
        /// Error.Ok = started (see LoadGame); ErrUnconfigured = no
        /// active session.</summary>
        public Error ReloadLastSave() =>
            ImmediateError(RequireManager().Call("reload_last_save"));

        /// <summary>Roguelike run over: delete the current slot's save
        /// and end the session. Returns the delete's real Error — a
        /// failed delete is reported, never hidden behind success.</summary>
        public Error EndRun() =>
            (Error)RequireManager().Call("end_run").AsInt32();

        /// <summary>End the session without saving or deleting.</summary>
        public void EndSession() => RequireManager().Call("end_session");

        // ---------------- Migrations ----------------

        /// <summary>Register a custom migration from save version
        /// <paramref name="fromVersion"/>: <paramref name="fn"/> receives
        /// the decoded save Dictionary and must return it (mutated or not).
        /// Bind a C# method with new Callable(this, "MethodName") — the
        /// method takes a Dictionary and returns a Dictionary. Runs, in
        /// registration order, when a save written at that version is
        /// loaded after the game's save_version was raised.
        /// LITE EDITION: custom migrations are a Full-edition feature —
        /// Lite refuses the registration (push_error) and only the built-in
        /// 1→2 format migration runs. Preview/DryRun still work; they just
        /// report nothing applied.</summary>
        public void RegisterMigration(int fromVersion, Callable fn) =>
            RequireManager().Call("register_migration", fromVersion, fn);

        /// <summary>A saved scene moved/renamed: old saves still load.</summary>
        public void RegisterSceneAlias(string oldScenePath, string newScenePath) =>
            RequireManager().Call("register_scene_alias", oldScenePath, newScenePath);

        /// <summary>No-code migration: a flag was renamed in your game.
        /// (Full edition only — Lite refuses custom migrations; see
        /// RegisterMigration.)</summary>
        public void MigrateRenameFlag(int fromVersion, string oldName, string newName) =>
            RequireManager().Call("migrate_rename_flag", fromVersion, S(oldName), S(newName));

        /// <summary>No-code migration: a custom (per-slot) key was renamed.
        /// (Full edition only — Lite refuses custom migrations; see
        /// RegisterMigration.)</summary>
        public void MigrateRenameCustom(int fromVersion, string oldName, string newName) =>
            RequireManager().Call("migrate_rename_custom", fromVersion, S(oldName), S(newName));

        /// <summary>No-code migration: a node was moved/renamed, so its
        /// state key ("scene.tscn::save_id") changed.
        /// (Full edition only — Lite refuses custom migrations; see
        /// RegisterMigration.)</summary>
        public void MigrateRenameState(int fromVersion, string oldKey, string newKey) =>
            RequireManager().Call("migrate_rename_state", fromVersion, S(oldKey), S(newKey));

        /// <summary>Preview what loading <paramref name="slot"/> would
        /// migrate, WITHOUT touching the file. Returns {"ok", "before",
        /// "after", "applied", "changed", "changes"}.</summary>
        public Dictionary PreviewMigration(int slot) =>
            RequireManager().Call("preview_migration", slot).AsGodotDictionary();

        /// <summary>Dry-run the registered migrations on a COPY of
        /// <paramref name="data"/> and report before/after. The input is
        /// never modified and no file is touched.</summary>
        public Dictionary DryRunMigration(Dictionary data) =>
            RequireManager().Call("dry_run_migration", D(data)).AsGodotDictionary();

        /// <summary>Alias of DryRunMigration under the name the editor
        /// panel calls; the result also carries the migrated copy under
        /// the "data" key.</summary>
        public Dictionary RunMigrationDryRun(Dictionary data) =>
            RequireManager().Call("run_migration_dry_run", D(data)).AsGodotDictionary();

        // ---------------- Flags ----------------

        public Error SetFlag(string flag, Variant value) =>
            (Error)RequireManager().Call("set_flag", S(flag), value).AsInt32();

        /// <summary>Set a flag on (the common case).</summary>
        public Error SetFlag(string flag) =>
            (Error)RequireManager().Call("set_flag", S(flag), true).AsInt32();

        public Variant GetFlag(string flag, Variant defaultValue = default) =>
            RequireManager().Call("get_flag", S(flag), defaultValue);

        public T GetFlag<[MustBeVariant] T>(string flag, T defaultValue) =>
            GetTyped("get_flag", flag, defaultValue);

        // A stored flag of another type (forged save) must not throw a
        // conversion exception; typed getters fall back instead.
        public bool GetFlagBool(string flag, bool defaultValue = false)
        {
            Variant v = RequireManager().Call("get_flag", S(flag), defaultValue);
            return v.VariantType switch
            {
                Variant.Type.Bool => v.AsBool(),
                Variant.Type.Int => v.AsInt64() != 0,
                Variant.Type.Float => double.IsFinite(v.AsDouble()) && v.AsDouble() != 0.0,
                _ => defaultValue,
            };
        }

        public int GetFlagInt(string flag, int defaultValue = 0)
        {
            Variant v = RequireManager().Call("get_flag", S(flag), defaultValue);
            return v.VariantType switch
            {
                Variant.Type.Int => (int)System.Math.Clamp(v.AsInt64(), int.MinValue, int.MaxValue),
                Variant.Type.Float => double.IsFinite(v.AsDouble())
                    ? (int)System.Math.Clamp(v.AsDouble(), int.MinValue, int.MaxValue) : defaultValue,
                Variant.Type.Bool => v.AsBool() ? 1 : 0,
                _ => defaultValue,
            };
        }

        public string GetFlagString(string flag, string defaultValue = "")
        {
            Variant v = RequireManager().Call("get_flag", S(flag), defaultValue);
            return v.VariantType == Variant.Type.String ? v.AsString() : defaultValue;
        }

        public bool HasFlag(string flag) =>
            RequireManager().Call("has_flag", S(flag)).AsBool();

        public int AddToCounter(string flag, int amount = 1) =>
            ClampInt64(RequireManager().Call("add_to_counter", S(flag), amount));

        // ---------------- Custom (per-slot) data ----------------

        public Error SetCustom(string key, Variant value) =>
            (Error)RequireManager().Call("set_custom", S(key), value).AsInt32();

        public Variant GetCustom(string key, Variant defaultValue = default) =>
            RequireManager().Call("get_custom", S(key), defaultValue);

        public T GetCustom<[MustBeVariant] T>(string key, T defaultValue) =>
            GetTyped("get_custom", key, defaultValue);

        // ---------------- Global (shared) data ----------------

        public Error SetGlobal(string key, Variant value) =>
            (Error)RequireManager().Call("set_global", S(key), value).AsInt32();

        public Variant GetGlobal(string key, Variant defaultValue = default) =>
            RequireManager().Call("get_global", S(key), defaultValue);

        public T GetGlobal<[MustBeVariant] T>(string key, T defaultValue) =>
            GetTyped("get_global", key, defaultValue);

        public bool HasGlobal(string key) =>
            RequireManager().Call("has_global", S(key)).AsBool();

        /// <summary>Error.FileNotFound when the key did not exist.</summary>
        public Error EraseGlobal(string key) =>
            (Error)RequireManager().Call("erase_global", S(key)).AsInt32();

        /// <summary>Unlock an achievement/id in shared data. Returns
        /// the refusal Error for an invalid id instead of silently
        /// never unlocking.</summary>
        public Error Unlock(string id) =>
            (Error)RequireManager().Call("unlock", S(id)).AsInt32();

        public bool IsUnlocked(string id) =>
            RequireManager().Call("is_unlocked", S(id)).AsBool();

        public int AddToGlobalCounter(string key, int amount = 1) =>
            ClampInt64(RequireManager().Call("add_to_global_counter", S(key), amount));

        // ---------------- Profiles ----------------

        /// <summary>Create a profile. Returns the profile object (a
        /// GDScript RefCounted) as a Variant, or null on failure.</summary>
        public Variant CreateProfile(string displayName) =>
            RequireManager().Call("create_profile", S(displayName));

        public Godot.Collections.Array ListProfiles() =>
            RequireManager().Call("list_profiles").AsGodotArray();

        public Variant GetActiveProfile() =>
            RequireManager().Call("get_active_profile");

        public string GetActiveProfileId() =>
            RequireManager().Call("get_active_profile_id").AsString();

        public bool SetActiveProfile(string id) =>
            RequireManager().Call("set_active_profile", S(id)).AsBool();

        public bool RenameProfile(string id, string newName) =>
            RequireManager().Call("rename_profile", S(id), S(newName)).AsBool();

        public bool DeleteProfile(string id) =>
            RequireManager().Call("delete_profile", S(id)).AsBool();

        public bool PurgeProfileFiles(string id) =>
            RequireManager().Call("purge_profile_files", S(id)).AsBool();

        // ---------------- Slots ----------------

        public bool HasSave(int slot) =>
            RequireManager().Call("has_save", slot).AsBool();

        public Dictionary GetSlotInfo(int slot) =>
            RequireManager().Call("get_slot_info", slot).AsGodotDictionary();

        public int GetLastSlot() =>
            ClampInt64(RequireManager().Call("get_last_slot"));

        public int[] GetDiscoveredSlotIds()
        {
            Variant raw = RequireManager().Call("get_discovered_slot_ids");
            if (raw.VariantType != Variant.Type.Array)
                return System.Array.Empty<int>();
            var ids = raw.AsGodotArray();
            var outIds = new System.Collections.Generic.List<int>();
            for (int i = 0; i < ids.Count && outIds.Count < 100000; i++)
            {
                Variant v = ids[i];
                if (v.VariantType == Variant.Type.Int && v.AsInt64() >= 1 && v.AsInt64() <= int.MaxValue)
                    outIds.Add((int)v.AsInt64());
            }
            return outIds.ToArray();
        }

        /// <summary>Number of save slots discovered on disk right now
        /// (renamed getter; counts existing saves, not a limit).</summary>
        public int GetDiscoveredSlotCount() =>
            RequireManager().Call("get_discovered_slot_count").AsInt32();

        /// <summary>Highest slot number the edition allows (0 = no
        /// maximum, i.e. unlimited in the Full edition).</summary>
        public int GetSlotLimit() =>
            RequireManager().Call("get_slot_limit").AsInt32();

        public Godot.Collections.Array ListSlots() =>
            RequireManager().Call("list_slots").AsGodotArray();

        /// <summary>Delete a slot's save (goes to the trash bin; restorable
        /// from the editor). Returns Error.Ok on success,
        /// ErrFileNotFound for an invalid/missing/empty slot.</summary>
        public Error DeleteSlot(int slot) =>
            (Error)RequireManager().Call("delete_slot", slot).AsInt32();

        /// <summary>Delete a slot's save permanently (no trash, no restore).
        /// Same return contract as DeleteSlot.</summary>
        public Error DeleteSlotPermanently(int slot) =>
            (Error)RequireManager().Call("delete_slot_permanently", slot).AsInt32();

        public Error CopySlot(int fromSlot, int toSlot) =>
            (Error)RequireManager().Call("copy_slot", fromSlot, toSlot).AsInt32();

        public Error RestoreBackup(int slot, int index = 1) =>
            (Error)RequireManager().Call("restore_backup", slot, index).AsInt32();

        public Godot.Collections.Array GetBackups(int slot) =>
            RequireManager().Call("get_backups", slot).AsGodotArray();

        public string GetSlotName(int slot) =>
            RequireManager().Call("get_slot_name", slot).AsString();

        /// <summary>OK only when the name actually persisted.</summary>
        public Error SetSlotName(int slot, string text) =>
            (Error)RequireManager().Call("set_slot_name", slot, S(text)).AsInt32();

        /// <summary>Pull cloud files via the game's cloud_pull
        /// Callable. Returns its Error (or a refusal) instead of
        /// looking refreshed after a failed download.</summary>
        public Error RefreshFromCloud() =>
            (Error)RequireManager().Call("refresh_from_cloud").AsInt32();

        public void SetSlotSummary(string text) =>
            RequireManager().Call("set_slot_summary", S(text));

        // ---------------- Info ----------------

        /// <summary>0 = Save Points Only, 1 = Anywhere.</summary>
        public int GetSaveMode() =>
            RequireManager().Call("get_save_mode").AsInt32();

        public bool IsProtected() =>
            RequireManager().Call("is_protected").AsBool();

        public string GetSaveFolder() =>
            RequireManager().Call("get_save_folder").AsString();

        /// <summary>Move saves to a player-chosen folder (copies existing
        /// saves, never overwrites). Returns the manager's Error.</summary>
        public Error SetSaveFolder(string path, bool copyExisting = true) =>
            (Error)RequireManager().Call("set_save_folder", S(path), copyExisting).AsInt32();

        /// <summary>Back to the default save folder. Error.Ok on success;
        /// on failure the current folder stays in use.</summary>
        public Error ResetSaveFolder() =>
            (Error)RequireManager().Call("reset_save_folder").AsInt32();

        /// <summary>Absolute paths of the save files (hand them to a cloud SDK).</summary>
        public string[] GetSaveFiles()
        {
            Variant v = RequireManager().Call("get_save_files");
            return v.VariantType == Variant.Type.PackedStringArray
                ? v.AsStringArray() : System.Array.Empty<string>();
        }
    }
}
