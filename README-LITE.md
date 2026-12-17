# Savestead Lite — what is cut

Lite is a complete save system for a small game. The limits are:

- One save slot, one profile, one backup
- No world state, cloud or Steam sync, delta saves, or live editor

Those features are not in this package at all. Calling them returns a
clear error instead of failing silently. There is no setting that
turns them on.

Everything else works as documented: save points, autosave, menus
with thumbnails, encryption, crash recovery, and the Save Inspector.

Lite saves open in the Full edition unchanged. Full is $15 at
https://www.savestead.tech/

Requires Godot 4.4.1 or newer. Windows and Linux are tested, Android
was tested on a real phone, macOS and iOS are not verified yet.

Support: support@savestead.tech
