# Savestead from C#

Savestead is GDScript. This folder adds a typed C# wrapper,
`Savestead.cs`. It forwards calls to the `SaveManager` autoload.
No saving logic lives in C#.

In Lite, calls for Full-only features return an error.
That includes profiles, cloud and Steam sync, and custom
migrations. See `README-LITE.md` at the package root.

## Install

1. Use a Godot C# (.NET) project. Enable the Savestead plugin.
2. Keep this `csharp/` folder in the project.
   Your `.csproj` picks up the `.cs` file on its own.
3. Rebuild once, so the `Savestead.SaveManager` type exists.

## Example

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
        saves.SaveFailed += (slot, err) => GD.Print("failed: ", err);
    }

    private void OnNewGamePressed()
    {
        saves.NewGame(1);
        GetTree().ChangeSceneToFile("res://level_1.tscn");
    }

    private async void OnSavePressed()
    {
        var err = await saves.SaveGameAsync();
        if (err != Error.Ok) GD.Print("save failed: ", err);
        else GD.Print("saved!");
    }

    private void OnContinuePressed() => saves.ContinueGame();
}
```

## Saving and loading

`SaveGame()` only queues the write. `Error.Ok` means accepted,
not on disk. The `Saved` signal fires when the write finishes.

`SaveGameAsync()` waits for the real result. Use it before
showing "Saved!", quitting, or changing scenes.

Loads report through signals. `LoadGame` and `ContinueGame`
return `Error.Ok` when the load starts. The end result comes
on `Loaded` or `SaveFailed`. Check the return value too.
A refused load emits no signal.

## What is wrapped

- New game, save, load, continue, end session
- Flags and counters: `SetFlag`, `GetFlag`, `AddToCounter`
- Custom data: `SetCustom`, `GetCustom`
- Shared data: `SetGlobal`, `GetGlobal`
- Slots: `HasSave`, `GetSlotInfo`, `DeleteSlot`, `RestoreBackup`
- Save folder: `GetSaveFolder`, `SetSaveFolder`, `ResetSaveFolder`
- Signals, in PascalCase: `Saved`, `Loaded`, `SaveFailed`,
  `NewGameStarted`, `CheckpointRestored`, `FlagChanged` and more

The full method list is in `Savestead.cs`. It is one file.
Read it when you need an exact name.

## What is not wrapped

- Editor tools. They live in the editor, in either language.
- Nodes like `SaveProperties` and `SavePoint2D`.
  You set those up in the editor. No code needed.
- A few GDScript-only calls. Reach them with `Call(...)`
  on the autoload if you ever need one.

## Migrations

Custom migrations are a Full-edition feature.
In Lite they are refused, and a load restores the save as is.
The built-in format migration still runs.
