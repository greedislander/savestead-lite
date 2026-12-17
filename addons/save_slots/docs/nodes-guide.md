# Savestead 1.0 — pictured guide: install, first save, and every node
> **Lite edition — read this first.** This pictured guide shows the Full
> edition (three demo slots, profiles, the Live tab connected). In Lite the
> same demo runs with one slot (slots 2-3 locked), one profile and one
> backup, and Live editing shows a Full-only notice. Every node below
> exists in Lite; the limits and refusals are in `README-LITE.md` at the
> root of the Lite package, which is the authority on the cuts.

A practical reference, no filler. Every picture below is a capture
of this build: the editor pictures show the node selected in the
Inspector with the setup described next to it, and the demo pictures
are the included Sunny Vale demo (`savestead_demo/`, outside the
addon — delete that folder when you are done with it).

Requires Godot 4.4.1 or newer. Full edition $15 on itch.io
(https://gon44.itch.io/savestead); Lite is free and MIT-licensed. Support:
support@savestead.tech. Online docs: https://www.savestead.tech/docs

The demo genuinely uses 9 of the 13 nodes: `SaveProperties`,
`SaveFlagWatcher`, `SaveTrigger`, `SaveFlagSetter`, `SaveAction`,
`SaveSlot`, `SaveSlotList`, `SaveSettingControl` and
`SaveFolderButton`. The other four — `SavePoint2D`, `SavePoint3D`,
`SaveSpawned`, `SaveOneShot` — have no genuine job in that demo, for
the honest reasons given under each node below and in
`savestead_demo/README.md`. They are still documented and pictured
here from a real editor scene.

## 1. Install and enable

1. Copy `addons/save_slots` into your project's `addons` folder
   (the demo, if you want it, is the separate `savestead_demo/`
   folder next to it — nothing in the addon depends on it).
2. **Project > Project Settings > Plugins** — tick Savestead on.
3. Restart the editor when Godot asks. Enabling adds the
   `SaveManager` autoload, creates the F5/F9 quick-save/quick-load
   actions if they do not exist, and creates your protection keys on
   first open. Back the keys up before release
   (**Project > Tools > Savestead > Back up protection keys…**) and
   never publish `project.godot` publicly: it holds the keys.
4. The Setup Wizard opens once on a fresh project. Press
   **Apply setup**, then **Close** — the defaults already work.
   Reopen it any time from **Project > Tools > Savestead >
   Setup Wizard…** (Lite offers the platformer preset only).

![Setup Wizard on first run](images/setup-wizard.webp)

After the restart the Savestead bottom panel is there, next to
Output and Debugger: **Save Inspector | Live | Logs | Project
Check** (in Lite, Live and the live Logs timings show a Full-only
notice — live editing is a Full feature).

![Save Inspector tab with slot 1 selected](images/save-inspector.webp)

![Live tab connected to a running game (Full edition)](images/live-tab.webp)

## 2. First save and load (five minutes)

1. In a menu scene, add a `SaveAction` under a button:
   **What To Do** = *Start a new game in this slot*,
   **Slot Number** = 1. Connect its `succeeded` signal to a script
   that changes to your first scene (Savestead never changes scenes
   for New Game). A second button with **What To Do** =
   *Continue (load the last save)* and **Visible Only If** =
   *A save exists* is the whole Continue button.
2. Add a `SaveProperties` node to the player and add `position` to
   its **Properties** list. Give it its UUID: save the scene, close
   its tab, run **Project > Tools > Savestead > Generate missing
   UUIDs**. A `SaveProperties` without a UUID is never registered,
   so none of its data is saved — the Scene dock shows a warning
   triangle on it.
3. Set the menu as Main Scene, press Play, press New Game, press
   **F5** (quicksave).
4. Open the **Save Inspector** bottom panel and select slot 1: its
   contents show in the data table, with time and size in the
   status strip. (There is no thumbnail in the panel; the thumbnail
   is the `slot_1.png` file, shown in-game on a `SaveSlot` card. It
   always shows the last gameplay frame, never an open pause or
   save menu.)
5. Quit and press **Continue**: you are back where you saved.

The same flow, playable, is the demo: open
`savestead_demo/demo.tscn` and press **F6**. Warning: the demo uses
your real save slots in that project (slots 1–3 and profiles in
Full, slot 1 in Lite) and asks before overwriting.

![Sunny Vale main menu](images/demo-main-menu.png)

![Sunny Vale gameplay — health is hearts only](images/demo-gameplay.png)

![Save-slot cards with a gameplay thumbnail](images/demo-save-slot.png)

![Pause menu — Save Now is a SaveAction node](images/demo-pause.png)

![Settings — each control carries a SaveSettingControl](images/demo-settings.png)

## 3. The 13 nodes

All nodes are in the **Add Node** dialog under their own names.
Nodes that need something specific show a yellow warning in the
editor until it is set up. In Lite every node below exists; the
edition limits (one slot, one profile, one backup, no world
persistence, no live editing…) live in the manager, and cut calls
refuse with an explicit error. `README-LITE.md` in the Lite package
is the authority on the cuts.

### SaveProperties — remember properties of an authored node

**When:** a node that exists in your scene should come back as it
was — player position, a crate you pushed, a cherry already
collected (`visible = false`).

**Setup:** add it as a child of the node, list the properties
(**Properties** dropdown offers the target's whole property names,
children included, e.g. `Weapon/position`; a single component such
as `position:x` is typed by hand), then make sure it has a **UUID**
(step 2 above). **Target** defaults to the parent. **Save Id** is an
optional stable name. **Global Scope** on means the same data in
every level (player health, coins) and needs a unique Save Id.
It saves values, not nodes: save an id or a path. It has no signals
and cannot re-create a node that no longer exists — that is
`SaveSpawned`.

**In the demo:** the player (`position`), 8 cherries (`visible`)
and 3 crates (`position`), each with its own UUID, added per
instance in the level — the pattern to copy for repeated objects.

![SaveProperties on the player, position listed](images/editor-save-properties.webp)

### SaveSpawned — remember objects created while the game runs

**When:** enemies, dropped items or placed blocks are created at
runtime and must be re-created on load. `SaveProperties` cannot do
this: there is no authored node to attach to.

**Setup:** add `SaveSpawned` as a **direct child of the root node**
of the scene you spawn (`Enemy.tscn > Enemy > SaveSpawned`), list
the properties (`global_position` is there by default, or tick
**Save All Properties**). Save and load: the objects are created
again in the same level with their saved values. An object removed
with `queue_free()` is forgotten automatically; otherwise call
`forget()` or set **Forget On Signal** (e.g. `died`).

**In the demo:** not used — nothing is created at runtime there, so
any placement would be fake.

![SaveSpawned on a dropped item](images/editor-save-spawned.webp)

### SaveOneShot — this parent is done forever

**When:** a one-time thing — a collected item, a defeated boss, an
opened door — must stay done after save/load, with zero
configuration.

**Setup:** add it under the parent. **Flag Id** empty means a
unique name made from the scene and node path. **Action** is what
happens to the parent when the flag is already set: *Free Parent*,
*Hide Parent* or *Disable Parent*. **Parent Signal** (e.g. `died`)
marks it done, or call `mark()` yourself; **Also Set Flags** sets
extra story flags at the same time. Honest limit: it checks the
flag when the scene enters, so a flag set externally while the
scene is live applies on re-entry — a `SaveFlagWatcher` reacts
immediately. It is the one-node preset of setter + watcher.

**In the demo:** not used — cherries use the `SaveProperties`
`visible` pattern consistently; swapping one would be decoration.

![SaveOneShot on a chest](images/editor-save-one-shot.webp)

### SaveFlagSetter — write story state on an event, no code

**When:** an event should record story state: a key taken, a boss
dead, a death counted, a level unlocked for every slot.

**Setup:** set **Flag**, then either **Value** or **Add To
Counter** (non-zero means the flag is a counter and that amount is
added). **Parent Signal** triggers it (or connect any signal to
`apply()`). **Only Once** fires at most once per slot (or once
globally with **Shared** on), across sessions and loads.
**Shared** keeps the flag for all slots — right for unlocks and
achievements.

**In the demo:** `SaveDeathsCounter` on the level root counts
deaths (`parent_signal = "died"`, `add_to_counter = 1`). The
conditional flag writes (key in inventory, 3 gems) stay in code,
because a plain setter cannot express them.

![SaveFlagSetter writing the chest_open flag](images/editor-save-flag-setter.webp)

### SaveFlagWatcher — react to story state

**When:** the world should follow a flag other scenes or systems
set: a door opens when `boss_dead` is set, a wall disappears when
`keys` is at least 3. Unlike `SaveProperties` saving `visible`, the
watcher derives state from the flag, works across scenes and
reacts the moment the flag changes.

**Setup:** set **Flag**, **Source** (this slot, or shared across
all slots), **At Least** (0 = just set; above 0 = counter
threshold), and **When Met** / **When Not Met**: *Nothing*, *Show*,
*Hide*, *Enable*, *Disable* or *Free* the parent. It emits
`condition_changed(met)` for animations.

**In the demo:** chest lid, tower door, castle-gate sockets and
portcullis, checkpoint flag, the 5 gems, and the main menu's
shared-source "Gate opener" badge.

![SaveFlagWatcher hiding the door when the flag is set](images/editor-save-flag-watcher.webp)

### SaveAction — make any button run a slot operation

**When:** menu and pause buttons: save, continue, load, new game,
load-or-new, delete, rename, end session, end run, reload last.

**Setup:** put it under the button (it runs on the parent's
`pressed` by default; **Run When** picks another node/signal).
Pick **What To Do** and **Slot Number** (`-1` = the slot being
played; inside a slot card the card's slot is used). **Ask Before
Doing It** emits `confirm_requested` instead of acting — show your
own "Are you sure?" and call `confirm()` on Yes. **Visible Only
If** *A save exists* / *No save exists* shows, hides or disables
the button — that is the Continue button. Signals: `succeeded`,
`failed(error)`, `done(ok)`, `confirm_requested`. It does not
change scenes; connect `succeeded` to your scene change.

**In the demo:** pause **Save Now** and each card's **Delete
save** (with the confirm flow). Continue/New Game stay in code
there because they also own slot selection, profiles, fades and
the overwrite confirm — more than one slot operation.

![SaveAction under the New Game button](images/editor-save-action.webp)

### SaveSlot — show one slot on a card of your design

**When:** your slot screen has its own card look and needs the
slot's title, thumbnail, playtime, date, summary or state filled
in.

**Setup:** put `SaveSlot` inside the card, set **Slot Number**
(a `SaveSlotList` sets it for you), and either drag your labels
into **Show This Slot's Info In** or name them `Title`,
`Location`, `Playtime`, `Completion`, `Date`, `Summary`,
`Thumbnail` and leave the fields empty. **Show Parts Depending On
The Slot** shows different parts for a used, empty or corrupted
slot; **Wording** sets the text for each state. Signals:
`refreshed(info)`, `state_changed(state)`.

**In the demo:** inside `slot_card.tscn`, filling title and
thumbnail from the real file.

![SaveSlot inside a slot card](images/editor-save-slot.webp)

### SaveSlotList — build the card list for you

**When:** a slot screen should generate one card per slot and
rebuild itself when saves change.

**Setup:** point **Put The Cards Inside** at your container, set
**Card Design** to a card scene containing a `SaveSlot`, set
**Number Of Slots**. **Also Show Other Saves** includes saves
outside the numbered range; **Custom Slot Numbers** lists exact
numbers; **Select First Card** gives keyboard/gamepad focus. It
emits `rebuilt(slot_numbers)`.

**In the demo:** `slots_screen.tscn` instances the card 3 times
(Lite shows slots 2–3 locked).

![SaveSlotList pointing at its container](images/editor-save-slot-list.webp)

### SavePoint2D and SavePoint3D — a physical place to save

**When:** saving happens at places in the world — a shrine, a
bonfire, a checkpoint flag the player walks into. In Save Points
Only mode these are the only legal save places.

**Setup:** it *is* an `Area2D`/`Area3D`: give it a
`CollisionShape` child or nothing can trigger it. **Trigger**:
*On Button* (press **Interact Action** while inside, `ui_accept`
by default) or *On Enter*. **Save Behavior**: *Checkpoint* also
updates the respawn point (**Respawn Offset**, **Checkpoint
Data**); *Save Point* only records progress. **Who Can Use** is
the `player` group by default — only bodies in that group trigger
it (`"*"` lets any body, enemies included, so think twice with
*On Enter*). **Prompt** is your "Press E to save" node, shown only
while an accepted body is inside. Signals:
`accepted_body_entered/exited`, `saved_here`; `save_here()` from
code.

**In the demo:** not used, honestly — the fox is a plain `Node2D`,
not a physics body, so an area could never fire; the checkpoint
uses a `SaveTrigger` instead. `SavePoint3D` has no place in a 2D
demo. The Setup Wizard can add a save point to your scene for you.

![SavePoint2D shrine with prompt](images/editor-save-point-2d.webp)

![SavePoint3D, same fields in 3D](images/editor-save-point-3d.webp)

### SaveTrigger — save/load/checkpoint on any event

**When:** the trigger is an event, not a place: a boss dying, a
key press, a timer, walking into an area you already have — or, as
in the demo, a checkpoint with no physics body involved.

**Setup:** **Trigger Mode** *MANUAL* (connect any signal to
`trigger()`), *INPUT_ACTION*, *TIMER* (**Interval Seconds**) or
*BODY_ENTERED* (under an existing area). **Trigger Action**
*SAVE*, *LOAD* or *CHECKPOINT*; **Slot** `-1` is the slot being
played. **Checkpoint Position/Data** travel with the save and come
back through `checkpoint_restored` — your code moves the player.
**Cooldown Seconds**, **One Shot** and an optional condition limit
it, and *SAVE* works even in Save Points Only mode. It emits
`triggered(action, slot, err)`.

**In the demo:** the checkpoint flag (MANUAL + CHECKPOINT).

![SaveTrigger set to checkpoint on a manual signal](images/editor-save-trigger.webp)

### SaveSettingControl — remember an options-menu value

**When:** a slider, checkbox or dropdown in your options menu
should keep its value between runs, outside all save slots.

**Setup:** add it as a child of the control (`Slider`, `SpinBox`,
`CheckBox`, `OptionButton`, `TabBar`, `LineEdit`, `TextEdit`,
`ColorPickerButton`), set **Key** and the *First time* default.
It restores the value at startup and stores changes automatically.
It only stores: applying volume/fullscreen/language stays your
game's job — connect `value_changed(key, value)` and apply it, or
read `SaveManager.get_user_setting("key")`. (The ready-made
options menu under `settings/` is the other, bigger option; this
node is for your own menu.)

**In the demo:** volume slider, screen-shake and fullscreen
checkboxes in Settings.

![SaveSettingControl under the volume slider](images/editor-save-setting-control.webp)

### SaveFolderButton — let the player choose the save folder

**When:** players should keep saves in a folder they sync
themselves (OneDrive, Dropbox, Google Drive…), or reset to the
default folder.

**Setup:** it *is* a `Button` — place and theme it like your other
buttons. **Reset Instead** makes it return to the normal folder.
Existing saves are copied into the new folder, nothing there is
overwritten, and the tooltip shows the current folder. It hides
itself on web and phones.

**In the demo:** the save-folder row in Settings (choose / use
default), no code.

![SaveFolderButton in the settings panel](images/editor-save-folder-button.webp)

## 4. Worked examples

**Continue button that only appears with a save.** Button +
`SaveAction` (What To Do = *Continue*, Visible Only If = *A save
exists*), `succeeded` connected to your scene change. No code
checks anything.

**Slot screen.** `SaveSlotList` + a card scene holding `SaveSlot`
(labels named `Title`/`Thumbnail`/`Playtime`) + a `SaveAction`
inside the card (*Load it if it exists or else start a new game*;
the slot comes from the card) + a Delete button whose `SaveAction`
has **Ask Before Doing It** ticked. That is exactly the demo's
slot screen pictured above.

**Checkpoint shrine.** `SavePoint2D` + `CollisionShape2D` +
Prompt label, Trigger = *On Button*, Save Behavior =
*Checkpoint*. On load, handle `checkpoint_restored(position,
data)` and move the player there. For the player's exact saved
position instead, that is `SaveProperties` with `position` — the
README's "Checkpoint vs SaveProperties" section says which to use
when.

**Door that stays open.** Chest: `SaveFlagSetter`
(flag `chest_open`, Only Once) fired by your interact signal.
Door: `SaveFlagWatcher` (flag `chest_open`, When Met = *Hide*).
Save, quit, Continue: the door is still open, in every scene that
watches the flag. Add **Shared** / Source = *Shared all slots* and
it stays open in every playthrough.

**Options menu.** One `SaveSettingControl` per control, one
`SaveFolderButton` row — the demo's Settings screen pictured
above. Your code only applies the values.

## 5. Platforms, licence, support

- Godot 4.4.1 or newer. Windows and Linux are tested, and Android
  was tested by the author on a real phone; macOS has not been
  tested on a real Mac, and real Steam / iOS are
  experimental/untested, never guaranteed. The Steam Cloud bridge
  is mock-tested only.
- Full: $15, one purchase, for individual developers — one licence
  per person who uses it, no studio/team tier, updates for 1.x
  included, no royalties. Lite is free and MIT-licensed; see
  `LICENSE` in the Lite package. The Full edition stays under its
  commercial licence.
- No performance numbers are quoted: what a save costs depends on
  your game and the player's hardware; `get_stage_report()` shows
  the timings in your own game.
- Support: support@savestead.tech. Docs:
  https://www.savestead.tech/docs
