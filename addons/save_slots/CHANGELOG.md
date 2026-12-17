# Changelog

## 1.0 — first release

The first public release of Savestead Lite, for Godot 4.4.1 and newer.

Included:

- One save slot, one profile and one rotating backup
- Save points, checkpoints and respawn (`SavePoint2D` / `SavePoint3D`)
- Autosave, quicksave/quickload and save on quit
- Node state with `SaveProperties`, flags, counters and custom data
- Ready-made save slot and settings menus with thumbnails
- Save Inspector editor panel for reading and editing a save
- AES-256 encryption, HMAC signing, checksums and crash recovery
- Deleted saves go to a per-profile trash folder first
- The Sunny Vale demo game in `savestead_demo/`

Lite saves open in the Full edition unchanged, so upgrading later does
not touch your game code or your players' saves. The Full edition adds
unlimited slots and profiles, rotating backups, world state, cloud and
Steam sync, delta saves, and the live editor and debugger:
https://www.savestead.tech/

Platforms: Windows and Linux are tested, Android was tested on a real
phone. macOS has not been tested on a real Mac yet, and iOS and web are
not verified.
