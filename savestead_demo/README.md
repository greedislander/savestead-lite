# Sunny Vale demo

A small playable platformer. It shows Savestead in a real game:
menu, continue, pause, settings, autosave and checkpoints.

The demo lives in `savestead_demo/`, outside the addon.
Delete the folder when you are done. Nothing else needs it.

In Lite it runs with one slot. Slots 2 and 3 show locked.

## Run it

1. Enable Savestead in **Project > Project Settings > Plugins**.
2. Open `savestead_demo/demo.tscn`. Press **F6**.

Careful: the demo uses your real save slots in this project.
Do not run it where you care about the saves.

## Play it

- Move: A/D or arrow keys. Jump: Space, W or Up.
- Interact: E. Pause: Esc.
- Quick save: F5. Quick load: F9.

Collect cherries and gems. Open the chest for the Brass Key.
Unlock the tower door. Cross the checkpoint flag.
Push crates where you like. Open the castle gate.

Then quit and press Continue. Your position, health, cherries,
inventory, gems, chest, door, checkpoint, gate and crates
all come back.

The banner at the top always says what to do next.

## What to look at

Open the level scene and select things. Each save node has a
note at the top of the Inspector.

- The player has a `SaveProperties` node saving `position`.
- Each crate and cherry has its own, added in the level.
  That is the pattern for repeated objects. A save node inside
  the base scene would copy the same UUID into every instance.
- Gems, chest, doors and gate use flags with
  `SaveFlagWatcher` nodes.
- The checkpoint flag uses a `SaveTrigger`.
- Deaths are counted by a `SaveFlagSetter`.
- Health, cherries and inventory are custom data, set with
  `SaveManager.set_custom(...)`.
- Slot cards are a `SaveSlotList` with a `SaveSlot` in each card.
- Pause Save Now and card Delete are `SaveAction` nodes.
- Settings controls each carry a `SaveSettingControl`.
  The save-folder row is two `SaveFolderButton` nodes.

Continue and New Game stay in code. They also handle fades
and the overwrite question, so one node cannot own them.

Three nodes have no job here, so they are absent on purpose.
`SavePoint2D` and `SavePoint3D` need a physics body, and the
fox is a plain `Node2D`. `SaveSpawned` needs objects created
at runtime, and none are. `SaveOneShot` is not needed because
cherries already use `SaveProperties`.

## Where saves go

Slot 1 saves to `user://saves/profiles/default/slot_1.sav`.
Thumbnails, the backup and the trash folder sit next to it.

## Art, font and licences

- World art is a subset of **SunnyLand** by ansimuz (Luis Zuno),
  **CC0 1.0**. See `ASSETS-CREDITS.txt`.
- A few icons are from Kenney's **New Platformer Pack**,
  also CC0 1.0. See `ASSETS-CREDITS.txt`.
- The UI font is **Pixelify Sans**, SIL Open Font License 1.1.
  The licence ships at `assets/fonts/PixelifySans-OFL.txt`.
- The small white UI icons were drawn for this demo.
  The castle, tower, chest, checkpoint flag and plant are
  scene nodes, not external assets.
- No Nintendo or Mario assets are used.

You may use and modify this demo's code and scenes in your
own games. See the Savestead `LICENSE`.

## Links

- Docs: https://www.savestead.tech/docs
- Full edition, $15: https://www.savestead.tech/
- Support: support@savestead.tech
