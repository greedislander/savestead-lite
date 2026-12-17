# Nodes guide

Every Savestead node, in short. Each one says what it does,
when to use it, and the least setup it needs.

This is the Lite edition. One slot, one profile, one backup.
Every node below exists in Lite. Calls for Full-only features
return a clear error. The exact cuts are in `README-LITE.md`
at the root of the package.

Requires Godot 4.4.1 or newer. Support: support@savestead.tech.
Docs: https://www.savestead.tech/docs

## Install

1. Copy `addons/save_slots` into your project's `addons` folder.
2. Enable Savestead in **Project > Project Settings > Plugins**.
3. Press **Apply setup** in the wizard that opens once.

![Setup Wizard on first run](images/setup-wizard.webp)

The Savestead panel appears at the bottom of the editor:
Save Inspector, Live, Logs, Project Check.
In Lite, Live shows a Full-only notice.

![Save Inspector tab with slot 1 selected](images/save-inspector.webp)

![Live tab connected to a running game (Full edition)](images/live-tab.webp)

## The demo

Sunny Vale is a small playable game in `savestead_demo/`.
Open `savestead_demo/demo.tscn` and press F6.
It uses your real save slots, so do not run it in a project
whose saves you care about. In Lite, slots 2 and 3 show locked.

![Sunny Vale main menu](images/demo-main-menu.png)

![Sunny Vale gameplay — health is hearts only](images/demo-gameplay.png)

![Save-slot cards with a gameplay thumbnail](images/demo-save-slot.png)

![Pause menu — Save Now is a SaveAction node](images/demo-pause.png)

![Settings — each control carries a SaveSettingControl](images/demo-settings.png)

## The nodes

### SaveProperties

Remembers properties of a node in your scene.
Player position. A crate you pushed. A cherry already collected.

Setup: add it as a child of the node. List the properties.
Give it a UUID with **Project > Tools > Savestead >
Generate missing UUIDs**. Without a UUID it saves nothing.

Turn on **Global Scope** for data shared by every level,
like health or coins. That needs a unique **Save Id**.

![SaveProperties on the player, position listed](images/editor-save-properties.webp)

### SaveSpawned

Remembers objects created while the game runs.
Enemies, dropped items, placed blocks.

Setup: add it as a direct child of the root node of the scene
you spawn. List the properties to keep.
On load, the objects are created again with their saved values.
An object removed with `queue_free()` is forgotten.

![SaveSpawned on a dropped item](images/editor-save-spawned.webp)

### SaveOneShot

Marks its parent done forever. A collected item. A beaten boss.

Setup: add it under the parent. Set **Parent Signal**,
for example `died`, or call `mark()` yourself.
**Action** picks what happens next time: free, hide or disable
the parent.

![SaveOneShot on a chest](images/editor-save-one-shot.webp)

### SaveFlagSetter

Writes story state when something happens. No code needed.
A key taken. A boss dead. A death counted.

Setup: set **Flag** and **Value**, or **Add To Counter**
to count instead. Set **Parent Signal** to trigger it.
**Only Once** fires at most once. **Shared** keeps the flag
across all slots.

![SaveFlagSetter writing the chest_open flag](images/editor-save-flag-setter.webp)

### SaveFlagWatcher

Makes the world follow a flag. A door opens when `boss_dead`
is set. A wall goes away when `keys` reaches 3.

Setup: set **Flag**, **Source** and **At Least**.
Pick **When Met** and **When Not Met**: show, hide, enable,
disable or free the parent.

![SaveFlagWatcher hiding the door when the flag is set](images/editor-save-flag-watcher.webp)

### SaveAction

Makes a button run a save operation. Save, continue, load,
new game, delete, rename.

Setup: put it under the button. Pick **What To Do** and
**Slot Number**. Slot `-1` means the slot being played.

It does not change scenes. Connect `succeeded` to your
scene change. **Visible Only If** can hide a Continue button
until a save exists.

![SaveAction under the New Game button](images/editor-save-action.webp)

### SaveSlot

Fills one slot card with real data. Title, thumbnail,
playtime, date, summary.

Setup: put it inside your card. Set **Slot Number**.
Name your labels `Title`, `Thumbnail`, `Playtime` and so on,
or drag them into **Show This Slot's Info In**.

![SaveSlot inside a slot card](images/editor-save-slot.webp)

### SaveSlotList

Builds the card list for you. One card per slot.
It rebuilds when saves change.

Setup: point **Put The Cards Inside** at your container.
Set **Card Design** to a card scene that holds a `SaveSlot`.
Set **Number Of Slots**. In Lite only slot 1 is usable.

![SaveSlotList pointing at its container](images/editor-save-slot-list.webp)

### SavePoint2D and SavePoint3D

A place in the world where the player saves.
A shrine. A bonfire. A checkpoint flag.

Setup: it is an `Area2D` or `Area3D`, so it needs a
`CollisionShape` child. **Trigger** is a button press or
walking in. **Save Behavior** can also set the respawn point.
Only bodies in the `player` group trigger it by default.

![SavePoint2D shrine with prompt](images/editor-save-point-2d.webp)

![SavePoint3D, same fields in 3D](images/editor-save-point-3d.webp)

### SaveTrigger

Saves, loads or sets a checkpoint on any event.
A boss dying. A key press. A timer.

Setup: pick **Trigger Mode** and **Trigger Action**.
In MANUAL mode, connect any signal to `trigger()`.
Checkpoint data comes back through `checkpoint_restored`.
Your code moves the player.

![SaveTrigger set to checkpoint on a manual signal](images/editor-save-trigger.webp)

### SaveSettingControl

Remembers one options-menu value between runs.
A volume slider. A fullscreen checkbox.

Setup: add it as a child of the control. Set **Key** and
the first-time default. It restores and stores the value.
Applying it, like setting the volume, is still your job.
Connect `value_changed(key, value)` for that.

![SaveSettingControl under the volume slider](images/editor-save-setting-control.webp)

### SaveFolderButton

Lets the player pick the save folder, for example one they
sync themselves. Or reset to the default folder.

Setup: it is a `Button`. Place it like your other buttons.
**Reset Instead** makes it return to the normal folder.
Existing saves are copied over. Nothing is overwritten.
It hides itself on web and phones.

![SaveFolderButton in the settings panel](images/editor-save-folder-button.webp)

## Platforms and licence

Windows and Linux are tested. Android was tested on a real
phone. macOS has not been tested on a real Mac.
iOS and web are not verified.

Lite is free and MIT-licensed. See `LICENSE` in the package.
The Full edition is $15 at https://www.savestead.tech/
and stays under its own commercial licence.

Support: support@savestead.tech
