# Changelog

## 1.0 — first published release

Savestead 1.0 is the first public release. It requires Godot 4.4.1 or
newer. The Lite edition is the same 1.0 engine with the limits listed
in the README ("What Lite omits") and, in the Lite package,
`README-LITE.md`; a feature named here is Full-only where those lists
say so. Lite saves open in the Full edition as-is — same format, same
providers, same encryption.

### Save folder layout

- **Every profile keeps its saves in `saves/profiles/<id>/` — the
  default profile included** (`saves/profiles/default/`). Slot
  files, thumbnails, backups, checksums, delta sidecars and each
  profile's own `.trash/` live inside its folder; the shared
  `global.sav` is the default profile's file
  (`profiles/default/global.sav`), and with `global_per_profile`
  on each profile uses its own folder's `global.sav`. The
  `saves/` root holds only `profiles.json` (the profile index)
  and small bookkeeping files. The same layout applies inside a
  player-chosen save folder. Cloud remote names are unchanged:
  the default profile still syncs unprefixed, other profiles
  keep their `profile-<id>__` prefix.
- **Old flat trees migrate automatically and losslessly.** Saves
  an older build wrote directly in the root (`slot_*.sav`,
  `global.sav`, `.trash/`, `.cloud_tmp/`, `.cloud_conflict/`,
  with their companions) move into `profiles/default/` the first
  time the game or editor panel sees the folder. Nothing is
  overwritten or deleted: a name that already exists in
  `profiles/default/` is archived inside
  `profiles/default/.legacy_conflicts/` and the conflict is
  logged — no save stays loose in the root; a symlinked
  `profiles/` is never entered. Custom-template saves are
  recognised by their `.sav`/`.ssave` extension and move in too.
- **Trash, precisely:** `delete_slot()` moves every file of the
  slot into the active profile's `.trash/` as one entry
  (`slot_<n>_<unix>_<random>/`); `restore_from_trash()` moves it
  back (refusing to overwrite a live save), and `empty_trash()`
  permanently deletes the active profile's entries. There is
  **no automatic expiry and no size/count cap** — entries stay
  until you empty the trash (code or Save Inspector > More >
  Trash…), purge the profile, or delete the folder by hand, so
  a game that deletes slots often should call `empty_trash()`
  itself if disk use matters. Each profile's trash is separate:
  emptying one profile's trash never touches another's.

### Saving and loading

- Caller-chosen paths with Windows-alias spellings in any
  component — reserved device names (`nul.json`, `CON/`), ADS
  colons (`keep.ssave:stream`), trailing dot/space/tab
  components, and backslash scheme spellings (`USER:\\...`) —
  are refused by every writer, folder copy, share, panel/cloud/
  save-folder choice instead of reporting success for a file
  that aliases another (or the NUL device) on Windows; a share
  or folder-cloud mirror pointed at the `user://` root is
  refused; a cloud download onto (or upload from) the tree-root
  slot file while another profile is active is refused (only
  the shared global syncs at the root); a hand-edited panel
  export folder naming Savestead's own/chosen corners falls
  back in every reader; and the save folder cannot be placed
  inside the panel readable-export folder. The console devices
  (`CONIN$`, `CONOUT$`), superscript COM/LPT spellings and
  device stems hidden by extra dots or spaces (`nul..sav`,
  `con .sav` — in caller paths, slot/thumbnail templates and
  the global file name alike) are refused the same way, and a
  panel export folder that is a symlink into Savestead's own
  folders or the `user://` root falls back in every reader,
  and a share folder linked to the root or the share scratch
  is refused, instead of parking exports in that namespace.
  The Windows extended-length/device-namespace prefixes
  (`\\?\...`, `\\.\...`) and localhost admin-share spellings
  (`\\localhost\C$\...`) including the loopback spellings
  Windows resolves locally: `127.1`, `127.0.0.2`, and the
  octal/hex/integer forms, the WebDAV host suffixes
  (`\\localhost@SSL\C$\...`, `\\127.0.0.1@80\C$\...`),
  `*.localhost` subdomains, and extra leading/inner slashes
  (`\\\\localhost\\C$\\...`, `//localhost//C$/...`) are
  refused the same way (a plain UNC share stays usable), as are
  POSIX device and `/proc`/`/sys` caller paths (`/dev/null`,
  `/proc/self/cwd/...`; `/dev/shm` stays usable), Windows 8.3
  short-name alias components (`SAVEST~1`, `ABCDEF~1.sav` — in
  caller paths, templates and the global name alike; longer
  tilde names stay usable), Windows-illegal name characters,
  and symlink-plus-`..` spellings that resolve into the saves
  data through the link target's parent. A panel export folder
  naming a plain file, a folder under a plain file, a
  dangling/looping link, a FIFO, an overlong segment or an
  illegal-character/alias name falls back in every reader
  instead of being accepted while every readable export
  failed; a cloud folder naming one (or the filesystem root)
  is refused the same way instead of being stored while every
  sync failed against it. The same refusal covers device/proc/
  sys spellings behind `.`/`..`/extra slashes and every other
  `/dev` entry, the Windows `ipv6-literal.net` loopback
  admin-share spelling, leading-whitespace caller paths,
  symlinked folders into `/proc`/`/sys`/`/dev` or to the
  filesystem root / a user-root ancestor as a panel/cloud/
  save/share folder, and long-s (`ſaves`) spellings of
  Savestead's own folders; an `overwrite=false` export refuses
  a case-variant occupant, and cloud remote names that are 8.3
  aliases, Windows-illegal, overlong in bytes, or long-s/Kelvin
  spellings are refused instead of naming a different cloud
  file on Windows/macOS. The same refusal covers the loopback
  DNS admin-share spellings (`127.0.0.1.nip.io`, `lvh.me`,
  `vcap.me`, `127-0-0-1.traefik.me`, `127.0.0.1.xip.io`),
  trailing-dot and bracketed-IPv6 loopback hosts in every
  spelling (`[0000::0001]`, `[0:0:0:0:0:ffff:7f00:1]`, the
  matching `ipv6-literal.net` forms; a plain share through
  them stays usable), final-sigma/micro-sign and NFC/NFD
  spellings — the full canonical decomposition, Vietnamese,
  Greek-extended and combining-mark order included — of
  Savestead's own names and of an `overwrite=false` occupant,
  backslash spellings inside a `user://` caller path, and an
  `overwrite=false` export onto a dangling-symlink or FIFO
  occupant. The same refusal covers the remaining loopback
  admin-share spellings (0/8 hosts such as `0.0.0.1`,
  `ip6-localhost`, `local.gd`, inet_addr forms embedded in
  nip/sslip/xip names, IPv6 translated/NAT64/6to4/Teredo
  embeddings, unicode-dot and fullwidth hosts), the `CLOCK$`
  and superscript-zero COM/LPT devices, and long-s spellings
  in storage name judgements (folder-copy occupants and stale
  companions, companions a delete must retire,
  companion-shaped primary names); a folder copy onto a
  FIFO/socket/folder occupant is refused before
  anything is copied, and a backup restore pins the picked
  backup generation so a pending async write rotating the
  chain cannot silently change which backup is restored.
  The same refusal covers the `localho.st` wildcard loopback
  name, ISATAP IPv4-in-IPv6 embeddings, site-local `fec0::/10`
  hosts, host trailing-space/tab, userinfo and percent-encoded
  loopback hosts, the plain `COM0`/`LPT0` devices, and a
  FIFO/socket/directory occupant on the game/panel settings,
  wizard flag, cloud remote, save/global/checksum/backup-chain
  or folder-copy `profiles.json` name — each is refused with
  the occupant intact instead of being renamed over while the
  write reported success. The same refusal covers the
  `localhost.direct` wildcard loopback name, the
  `localhost4`/`localhost6.localdomain6` hosts names, multicast
  admin shares (`224.0.0.1`, `[ff02::1]`) and dot-segment UNC
  shares (`//localhost/./C$/...`,
  `//localhost/share/../C$/...`), and a FIFO/socket/directory
  occupant on the thumbnail, profiles list, UUID registry,
  user settings, install secret, setting guard, share scratch,
  cloud sync record or a storage stage/companion name.
  The same refusal covers IPv4 link-local (`169.254.1.1`) and
  IPv6 unique-local (`[fd00::1]`) admin shares, the `fuf.me` /
  `local.dev` loopback DNS names, dotless-ı and Greek
  symbol-variant (ϐ/ϑ/ϕ/ϖ/ϰ/ϱ/ϵ/ϲ/ϳ) spellings of
  Savestead's own names and of an `overwrite=false` occupant,
  APFS full-fold spellings (ß/ss, ﬀ/ff and the other ligatures)
  of the same names, wildcard-DNS admin shares in hex notation
  (`7f000001.nip.io`), dash-IPv6 form (`fe80--abcd.sslip.io`)
  and through the `local-ip.co` / `local-ip.sh` embedded-address
  services (a non-local dash-IPv6 admin share stays usable),
  a FIFO/socket occupant on a save's `.old` companion, the
  key-migration manifest/stage names or the UUID tool's
  `.gdignore`, a symlinked scene handed to the UUID tool, and
  a save-folder copy/switch into a destination already holding
  a different save tree's metadata (another `profiles.json`,
  profile/Trash contents or an extra save file). The same
  refusal covers percent-encoded admin-share names and dot
  segments (`//localhost/C%24/...`,
  `//localhost/share/%2e%2e/C$/...`), dash-prefixed hex
  wildcard-DNS admin shares (`app-7f000001.sslip.io`), the
  remaining APFS fold spellings (Greek ypogegrammeni ᾀ/ᾳ/ᾼ,
  U+1E9A, Cyrillic U+1C80-1C88) of Savestead's own names, an
  `overwrite=false` occupant, a template/global collision, a
  profile duplicate and a cloud remote name, `COM0`/`LPT0`
  profile ids from a hand-edited profile list, and a
  save-folder copy/switch into a destination holding only
  other tree metadata (a UUID registry, a preserved-corrupt
  profile list, cloud staging/conflict or key-quarantine
  contents, or another Savestead-owned root file). The same
  refusal covers the other Windows system shares on this
  machine (`//localhost/IPC$/...`, `print$`, `fax$`),
  percent-encoded trailing dot/space/tab admin shares
  (`//localhost/C$%20/...`), hex wildcard-DNS labels in
  suffix/middle position (`7f000001-app.sslip.io`), a numeric
  port on a loopback host (`//localhost:80/C$/...`) and
  percent-NUL UNC spellings; a trailing dot/space/tab occupant
  of an `overwrite=false` export; key-migration discovery of
  folded reserved/companion names (`SETTINGS.SAVE`,
  `hero.sav.TMP`) and reserved-device profile segments
  (`profiles/con/...`); a save-folder copy/switch into a
  destination holding only a reserved companion
  (`settings.save.sha256`, `profiles.json.tmp`), a tree-folder
  name held by a plain file (`.cloud_tmp`, `.trash`) or a
  reserved name held by a directory (`.install/`); and UUID
  backups through a symlinked backup folder. The same refusal
  covers percent-separator UNC hosts (`//localhost%5cC$/...`)
  and the NETLOGON/SYSVOL system shares, a save-folder
  copy/switch into a destination holding a reserved-companion
  directory (`settings.save.sha256/`), a trailing-space or ADS
  reserved occupant (`settings.save:stream`), a symlinked tree
  folder (`profiles`/`.trash` pointing elsewhere) or a symlinked
  `profiles.json`, an ADS-stream occupant of an
  `overwrite=false` export, and UUID backups behind a symlinked
  parent or into the user/project roots, the saves tree or
  Savestead's own folders. The same refusal covers
  double-percent and fullwidth-percent UNC admin-share spellings
  (`//localhost/C%2524/...`) and the `lcl.host` / `backloop.dev`
  loopback DNS names, a save-folder copy/switch into a
  destination holding a tree-folder or save-name directory
  under a trailing/ADS/case spelling (`profiles /`, `PROFILES/`,
  `slot_1.sav /`), cloud-remote capital Greek symbol fold
  spellings, key-migration candidate names carrying control
  characters, and UUID backups into a folder that is not
  dedicated to backups (an existing scene folder, an ancestor
  of the user root). The same refusal covers percent-encoded
  UTF-8 and overlong-UTF-8 UNC admin-share spellings
  (`//localhost/C%ef%bc%84/...`, `//localhost%c0%afC$/...`),
  deeper multiply-encoded spellings, the
  `host.docker.internal` / `localhost.localstack.cloud` /
  `*.ddev.site` / `*.lndo.site` loopback DNS names and
  percent-colon embedded-IPv6 wildcard-DNS names, a
  save-folder copy/switch into a destination holding an 8.3
  short-name alias of a tree/reserved/save entry
  (`PROFIL~1/`, `GLOBAL~1.SAV`), and UUID backups into a
  relative backup folder or one holding a non-file
  backup-shaped entry. The same refusal covers IIS `%uXXXX` and
  compatibility-spelling UNC admin shares (circled/mathematical
  host or share letters, invisible joiners inside `localhost`,
  Unicode-digit loopback addresses, small-dollar shares), the
  `host.orb.internal` / `gateway.containers.internal` /
  `host.lima.internal` / `host.rancher.internal` /
  `localhost.local` loopback names, key-migration discovery
  names carrying an invisible-joiner suffix, and slot/thumbnail
  templates or global names spelled with a compatibility
  character (invisible joiner, superscript digit). The same
  refusal covers enclosed/parenthesized/squared host or share
  letters, bidi/variation-selector/tag invisibles inside the
  host or share, small-dot host separators, the `ip6-*`
  hosts-file names and the `host.internal` /
  `gateway.internal` / `host.colima.internal` /
  `host.rancher-desktop.internal` / `desktop.docker.internal`
  loopback names; profile names that fold onto an existing one
  through an enclosed/superscript digit are refused as
  duplicates; and a folder copy whose destination holds an
  identical `profiles.json` hard link installs a real copy
  instead of leaving the alias. The same refusal covers
  modifier/small-cap/letterlike/fullwidth host or share letters,
  segmented and newer-script Unicode-digit loopback addresses,
  Mongolian/deprecated-format/interlinear invisibles and
  enclosing/keycap marks inside the host or share, fullwidth
  slot templates and global names, profile names folding onto an
  existing one through a fullwidth/modifier digit or letter, and
  device/8.3 names spelled with those folds (`COM` with a
  superscript four, a fullwidth `COM1`). The same refusal covers
  loopback addresses, device/8.3 names, slot templates and
  profile names spelled with NKo, Hanifi Rohingya, Sora
  Sompeng, Nag Mundari or Adlam digits, and host names carrying
  shorthand/musical format controls or other default-ignorable
  invisibles. The same refusal covers the Unicode 16/17/18
  decimal-digit blocks (Garay, Myanmar Extended-C, Sunuwar,
  Gurung Khema, Kirat Rai, Ol Onal, outlined, Tolong Siki,
  Chisoi), outlined capital letters, the remaining format
  controls, the `loopback`/`localdomain` host names, and
  admin-share spellings encoded as 5/6-byte overlong UTF-8,
  CESU-8 or `%u` surrogate pairs, or UTF-7. The same refusal
  covers the last format marks (Arabic pound/piastre), Ogham
  space and line/paragraph separators, tab/LF/CR and other
  control characters inside the host or share (raw or
  percent-encoded), UTF-7 sequences without the `-`
  terminator, and the `host.k3d.internal` loopback name.
  The same refusal covers internal Unicode space separators
  (no-break and other Zs spaces) inside the host, share,
  device name or profile name, slash/dot lookalikes naming
  the admin share, the WSL UNC namespace
  (`\\wsl.localhost\<distro>\...`, `\\wsl$\<distro>\...`),
  the `metadata.google.internal` and `vm.docker.internal`
  loopback names, punycode loopback hosts
  (`xn--localhost-`), and admin shares on shared/CGNAT,
  benchmarking or reserved IPv4 addresses. The same refusal
  covers percent-encoded UNC namespace hosts (`//%2e/C$/...`,
  `//%3f/UNC/...`, `//../C$/...`), the cloud metadata names
  (`instance-data`, `metadata`, `metadata.google`), the
  remaining slash/backslash lookalikes (set minus, solidus
  with overbar, reverse solidus with stroke), colon lookalikes
  in ADS position, and NTFS metadata/system names at a drive
  or share root (`C:/$MFT/...`, `C:/$Recycle.Bin/...`,
  `C:/System Volume Information/...`; the same name in a
  subfolder stays usable). Profile display names that differ
  only by a Greek/Cyrillic homoglyph (`hero1` vs the same name
  with a Greek omicron) are refused as duplicates on create,
  rename and in the panel, instead of making two profiles no
  list can tell apart. The same refusal covers the WSL namespace
  behind WebDAV userinfo/@SSL/port suffixes
  (`//wsl.localhost@SSL/...`, `//user@wsl.localhost/...`), UNC
  hosts with a malformed port spelling (`//localhost:abc/C$/...`;
  a real port and a bracketed IPv6 share stay usable), NTFS/system
  root names reached through dot segments or wider whitespace
  (`C:/x/../$MFT/...`, a no-break-space `System Volume
  Information`) and the remaining root system names (`$TxfLog`,
  `$SysReset`, `$Windows.~BT`, `pagefile.sys`, `Recovery`,
  `Config.Msi`, `MSOCache`, `PerfLogs`), and profile names that
  differ only by an Armenian, Cherokee or Greek omega/upsilon
  homoglyph.
- Scheme spellings that are not the exact lowercase `user://` /
  `res://` (`USER://...`, `user:/...`) are now refused by every
  caller-chosen path instead of resolving against the project
  folder; the readable-export names stay regenerable when the
  panel export folder is nested inside the default exports
  folder; panel diagnostic/readable exports refuse the chosen
  save folder's sibling-profile and Trash corners; and a cloud
  download destination or upload source in a save-tree corner,
  the share scratch or one of Savestead's own/panel folders is
  refused instead of parking the copy where a purge deletes it
  or overwriting the live save's cloud copy with a corner copy.

- A folder copy or folder-cloud mirror into another corner of a
  save tree — a sibling profile's folder or the Trash, in the
  default root or the chosen folder while a different
  profile/folder is active — is now refused instead of reporting
  success for a copy parked where a profile purge or emptying
  the Trash deletes it.

- Replacing a slot — copying another save over it, importing over
  it, resolving a sync conflict to the other copy, or restoring a
  backup over it — now retires the previous occupant's out-of-range
  backups and unique leftovers (quarantine / staged copies, including
  their stage/old/rotate/convert/checksum companions) instead of
  reporting success while a full copy of the replaced save stayed
  live beside the new one. Deleting, trashing, clearing a thumbnail
  and deleting the shared data retire those compound leftovers too
  — including the digitless first backup's own companions
  (`.bak.tmp`, `.bak.delta`, `.bak.restore.previous`), a backup's
  delta sidecar, unique leftovers carrying a backup tail or a
  second quarantine stamp, companions of companions at any depth
  (`.bak.delta.tmp`, `.tmp.tmp`, `.stage.tmp`,
  `.quarantine_..._....bak`), the main file's own staging copies
  (`.stage`, `.cloud_stage`, `.convert`, `.restore`) on every
  replacement (copy, import, backup restore, sync-conflict
  resolution and cloud download alike), and case-variant companion
  names (`SLOT_1.SAV.BAK`), single-stamp unique leftovers
  (`.quarantine_111`), and repeated `.previous` / `.copy` tails
  (`.restore.previous.previous`, `.rotate.copy.copy`), unique
  leftovers with extra stamp groups (`.quarantine_1_2_3`) or no
  stamp at all (`.savestead_tmp`, `.quarantine`, `.rotate`) —
  restoring from the Trash refuses while
  any live file of the slot remains, a name template or global name
  rendering any of those is refused, a no-overwrite import refuses
  while any live file of the slot remains, and a folder copy
  refuses when the destination already holds a stale companion of
  a save being copied instead of mixing two occupants.

- Caller-chosen write destinations must be `user://` or absolute
  paths: a relative folder-copy, export, share, cloud-folder or
  key-backup target resolved against the working directory (the
  project folder in the editor) and wrote there while reporting
  success. A folder copy into a folder that contains the saves
  folder itself (the `user://` root, a profile tree's root) is
  refused for the same reason copying inside it already was.
  The same rule now covers panel-settings and wizard-flag
  destinations, import and key-restore sources, and cloud
  upload/download paths; exports and settings writes also refuse
  every companion of Savestead's own `user://` files
  (`settings.save.bak2`, `.delta`, `.quarantine_1_2`,
  `.restore.previous`), a slot-name template or global name
  ending in a companion tail (`hero_%d.tmp`, `hero.stage`) is
  refused instead of being skipped as transient by folder
  copies, and `set_global()` / `erase_global()` refuse
  Savestead's own `_slot_names` / `_unlocked` shared entries
  instead of wiping slot names and unlocks.
  Panel-settings and wizard-probe reads refuse relative paths
  too, `register_save_section()` refuses the envelope's own
  `sync` / `data` / `__ss_sections` keys, a folder copy or chosen
  save folder inside the share scratch (or exports/settings/UUID)
  folder is refused, as is any export, key backup/export,
  panel/game-settings or wizard-flag write, share export or
  folder-cloud mirror parked inside the share scratch folder
  (the next share export/import deletes `slot_<n>.ssave` /
  `import.ssave` there), and cloud sync judges primary saves by the
  configured name templates — a custom-extension template
  (`hero_%d.dat`, `shared.dat`) uploads, downloads and pulls like
  `.sav`, while non-save bookkeeping never syncs.
  Direct `SaveTransfer.export_slot()` calls refuse the share
  scratch folder the same way (only the manager/share internal
  staging may write there), key/panel/game-settings and wizard
  writes refuse the regenerable export names directly inside
  `user://savestead_exports/` (`slot_<n>.ssave`,
  `slot_<n>_readable.json` and the global/backup variants — the
  next share or readable export overwrites them), exports refuse
  the readable-export names there, the panel readable-export
  folder setting refuses the share scratch folder, and
  `set_save_folder()` refuses a folder that contains the current
  save tree (its parent), which would leave the old tree inside
  the new save folder as a second copy. The readable-export names are regenerable in a custom panel export folder too (not only the default), an export parked under another slot's `slot_<n>.ssave` name in the exports folder is refused, a folder copy or folder-cloud mirror pointed exactly at Savestead's own exports/settings/UUID folders or at the panel export folder is refused, the panel export-folder setting falls back when it names the settings/UUID folder or a folder inside the chosen save folder, and `set_save_folder()` refuses the panel export folder itself or a folder containing it.

- Unique-suffix leftovers beside a save (restore quarantine copies,
  staged thumbnail/transfer copies) and out-of-range backups
  (`.bak0`, `.bak11`) are deleted and trashed with the slot instead
  of surviving a reported delete; an empty thumbnail copies and
  verifies instead of failing after the destination was replaced;
  thumbnail companions (`.bak`/`.sha256`/`.delta`) ride folder
  copies; Savestead's own `user://` names and the `_unverified_*`
  quarantine folder are reserved template/global names; the
  `user://` root is refused as a save folder; and caller-chosen
  game/panel-settings, wizard-flag and direct-export paths refuse
  targets inside the player's chosen save folder.

- The key-migration manifest (`.key_migration.json`) is a reserved
  saves-root name like `profiles.json`, key-migration stages
  (`.convert`/`.preconvert`) are deleted and trashed with the save
  they belong to instead of surviving a reported delete, a
  thumbnail template with text after the slot number
  (`slot_%d_thumb.png`) is recognised by folder copies and
  `get_save_files()` instead of being silently omitted, copying
  saves into the project folder is refused, copying through a
  symlink to the source folder is a no-op, and a folder switch
  copies Trash entries whole, staging companions included.

- Template/global name judging is now analytic (no sampled slot
  numbers) over the full companion set — collisions that only
  appear at large slot ids, a global name matching a backup's
  checksum or a key-migration stage, and the cloud staging
  folders are refused. Caller-chosen write targets (export,
  key backup/export, game/panel settings, wizard flag) refuse
  Savestead's own user:// files outside the saves root (device
  id, sync records, UUID registry…), a save folder spelled as
  the absolute project path is refused, an identical copy
  destination that is really a link alias is replaced with a
  real copy, and profile create/purge through a symlinked
  profiles/ folder is refused.

- Hard links alias a save exactly like symlinks for a truncating
  write, but no link check can see them: every staging, settings,
  profile-list, key-export and readable-export write now unlinks
  whatever plain file sits at its predictable path instead of
  writing through it, so a planted hard link can no longer destroy
  the save it aliases while reporting success. Name templates are
  judged with their companion files (delta, backups, checksum,
  staging leftovers) and across slot numbers, so a global name
  like `slot_1.sav.bak`, a slot template rendering the global
  file's backups, a thumbnail that is another slot's file, or a
  global name Savestead itself owns (`profiles.json`, `.install`,
  the setting guard) are refused. A folder-cloud mirror pointed
  anywhere inside the saves root — a sibling profile's folder
  included — is refused instead of overwriting that profile.

- More canonical-path doors closed: a readable export through a
  planted final symlink, `settings.save.` / alternate-stream
  spellings, a cloud mirror folder symlinked (or case-spelled) onto
  the saves, copy destinations with links inside them, a save
  folder chosen inside the existing save tree, game/panel settings
  written through a symlinked folder, and switching or purging
  through a linked profile folder are all refused instead of
  destroying or orphaning saves while reporting success. Key
  rotation now also converts a non-default profile's Trash, a
  cloud refresh adopts the downloaded user settings instead of
  overwriting them later, slot/thumbnail/global name templates
  that would render the same file are refused, and an autosave
  whose file was replaced or corrupted outside the game rewrites
  instead of skipping as "unchanged".

- Export targets are judged on canonical paths: a symlinked folder
  pointing into the saves data, a case variant, or the absolute
  spelling of a project file no longer bypasses the refusal that
  protects saves, settings and project files from `.ssave`,
  readable-JSON, diagnostic and protection-key exports. The Save
  Inspector's Undo is bound to the profile, folder and file state
  of its edit, pending edits block restore/import/repair/export
  instead of being silently discarded or overwriting the installed
  save, and choosing a save folder with `copy_existing` copies
  every profile's saves and the Trash, not only the active
  profile's folder.

- Save slots with thumbnails, slot summaries and metadata, player
  profiles, rotating backups with one-click restore, and a Trash with
  restore for deleted saves. Thumbnails show the gameplay, never an
  open save/pause menu: while a menu covers the screen (the ready-made
  menus and the demo mark themselves; add your own menu root to the
  `savestead_thumbnail_menu` group, or rely on the automatic
  full-screen-menu detection) the save uses the last cached gameplay
  frame, refreshed every `thumbnail_cache_interval_sec` (default 10 s,
  at most once a minute within the same scene) or on demand with
  `capture_thumbnail_frame()` right before opening your menu.
- Synchronous, asynchronous and staged (incremental) saves:
  `save_game()`, `save_game_async()` and `save_game_staged()` (plus
  `save_current_state_staged()` / `save_at_point_staged()`), all with
  the same verified on-disk result. The staged save spreads capture
  and encoding across frames under a small time budget, finishes
  validation and serialisation on a worker, and reports progress on
  the `save_progress` signal. Async loads likewise spread decode and
  restore across frames with progress. A single `_save_data()` /
  `_load_data()` callback can still exceed one slice.
  `SaveManager.prewarm()` (called automatically after startup) warms
  the first-save path without writing anything.
- Timed autosave, level-change autosave and SavePoint2D/3D
  checkpoints; quick-save/quick-load shortcuts; a save scheduler for
  delayed and prioritised save requests. A scheduled save belongs to
  the session that queued it: `new_game()`, `load_game()`,
  `end_session()`, a profile switch or a save-folder switch drops it
  instead of writing the next session's data into the old slot or
  reviving an ended session, and restoring a backup, resolving a sync
  conflict, applying a migration, restoring from the Trash, syncing a
  slot or refreshing from the cloud cancels queued/staged saves for
  the affected slot once it succeeds, so a stale write cannot
  overwrite the restored or synced file — a failed operation that
  replaced nothing (or a local-storage `sync_slot()` no-op)
  supersedes nothing and keeps the pending scheduled save, while
  one that installed the new file and only then reported failure
  (a cleanup step, a verify) still supersedes it, judged by the
  file bytes. Choosing the save folder already in use — or
  resetting to the default folder while already on it — is a
  no-op that keeps pending saves, however the path is spelled.
  In the editor Inspector, export and diagnostic targets inside
  the saves data are refused, a failed Undo keeps its entry for
  retry, an edit whose stale-delta cleanup fails is reported as
  applied, and delete-all reaches every slot id on disk and
  empties the Trash. The same rule covers the session
  boundary itself: a load that fails (missing or corrupt slot, a
  rejected migration or validator, a failed scene change) restores
  the old session together with its parked scheduled saves and its
  paused staged capture, a failed slot delete — the live slot
  included — keeps the slot's pending scheduled and staged saves,
  and a refused manual save (invalid slot, save-points mode,
  missing keys, failed validation, or a staged manual save whose
  `extra` cannot be serialized) keeps the staged autosave it would
  have superseded — only a successful load, delete or manual save
  drops them. Deleting the live slot before its first save file
  exists reports `OK` (no file, session ended, nothing can
  resurrect it), `end_run()` with no live slot ends and clears
  nothing, `schedule_save()` to a slot the edition refuses returns
  -1 instead of a job that would silently never land, and a cloud
  `sync_slot()` / `refresh_from_cloud()` that replaced no file
  (already up to date) keeps pending saves — only a sync or refresh
  that actually replaced, added or removed a file supersedes them.
  `export_slot_to_file()` refuses a target inside the saves data
  itself (another slot's file, `global.sav`, `profiles.json`, a
  backup or delta, the user settings, or `res://`) instead of
  destroying it and reporting success. A save that is skipped, fails validation
  or fails to write leaves the respawn point and the sync clock
  exactly as they were.
- Flags, counters, custom data and global (shared) data; completion
  percentage from a configured flag list; playtime tracking.
- Ironman, New Game+ and Roguelike modes; consume-on-load slots;
  respawn points. `on_player_death()`, `end_run()` (returns an
  `Error`) and consume-on-load report a failed delete instead of
  claiming success.
- Delta saves, save migrations between versions, import/export of
  `.ssave` files, and copy/move between slots and profiles. Share
  codes are protected (SV2): a legacy unprotected SV1 code is
  refused while protection is on — anyone can forge one — and
  imports through the same guarded path only with protection off.
  `copy_slot()` verifies the source backups and thumbnail before
  touching the destination — a corrupt source backup refuses the copy
  with the destination untouched — and retires every stale
  destination companion (extra backups, the delta sidecar and its
  companions, thumbnails in every extension), verifying each removal
  before reporting success. Restoring a backup or importing a slot
  clears the replaced save's thumbnail (and, on import, its name),
  and copying from an unnamed slot clears the destination name, so a
  slot card never shows the previous save's picture or title.
  Thumbnail writes are staged and verified before replacing the old
  picture, and clearing a slot name removes every stored form of it.
  Copying or exporting **from** the live session's slot saves the live
  progress first, so the copy/code is current; copying, importing,
  resolving a sync conflict or restoring a backup **onto** the live
  session's slot is refused with `ERR_BUSY` instead of reporting
  success and letting the next autosave silently overwrite the
  installed save — call `end_session()` first. Switching the save
  folder during a session onto a folder that already holds a
  different save in the live slot is refused the same way, and the
  editor Inspector's file-changing actions (and protection-key
  changes) refuse while a scene is playing, since the running
  game's next autosave would undo them.
- Deleting a slot, the shared data or a single file removes every
  companion (backups 1-10, delta, thumbnail, rotation and cloud
  staging files) in both editions, so nothing resurrects a deleted
  save; Lite still writes only one backup, it just cleans up all of
  them, including in a folder written by the Full edition. A delete
  that cannot be completed returns the error, `slot_deleted` does not
  fire, and the save remains so the game can surface the problem and
  retry. `delete_global()` returns an `Error` the same way. Restoring
  from the Trash refuses a trash entry with a missing/linked main
  save or foreign files intact rather than reporting a partial
  success, and `empty_trash()` reports failure if unlisted files
  remain.
- Restoring a backup works whatever state the main file is in and is
  never blocked by leftover `.restore.previous` files; the cleanup
  after a successful restore is verified (an unremovable leftover is
  quarantined under a unique name), and a failed install's rollback
  verifies every rename and the restored data+checksum pair, keeping
  the `.old` files as repair evidence when the pair cannot be
  proven. Restoring a backup, resolving a sync conflict or applying
  a migration reports failure when the stale delta sidecar cannot be
  removed.
- Crash recovery judges the main file and every backup before
  touching a verified leftover `.tmp`: when none of them is sound the
  tmp is rescued as the save; when one is sound the tmp is retired
  without silently promoting it over the main file. The game-settings
  file, the profile list, the UUID registry and the cloud sync record
  verify their staged write before finalizing it, so a truncated
  write cannot replace the good copy.
- A player-chosen save folder is honored on relaunch and across
  profile switches in every storage mode. Choosing a folder that
  already holds a different save under the same name refuses the copy
  (`ERR_ALREADY_EXISTS`) before copying anything; identical files are
  not a conflict.
- Cloud-folder sync installs a downloaded save and its checksum
  sidecar as one pair: a checksum, rotation or stale-delta removal
  that fails fails the install with the old local save intact, and no
  sync agreement is recorded for a copy that did not fully land.
  Cloud thumbnails follow the last-synced record: a pull never puts
  the older agreed cloud picture over a newer local one and never
  resurrects a picture cleared by a restore/import (the clear deletes
  and tombstones the cloud copies; on first contact the remote save
  installs with the local picture rotated to `.bak`). Deleting a
  file, a slot or a profile's cloud copies reports failure when the
  cloud delete cannot be verified. Cloud uploads stage under a unique
  name and verify before finalizing, so two devices sharing one
  synced folder cannot replace the good copy while reporting success.
- A slot/thumbnail name template that starts with a dot (a hidden
  file name) works everywhere it is accepted: discovery, save
  listing, trash, folder copy and cloud listing all see it.
- A saved scene that moved or was renamed keeps working:
  `register_scene_alias(old_path, new_path)` resolves the slot and
  respawn scene paths at load (and in `get_slot_info`), and
  `load_game(slot, false)` also accepts the saved scene instanced
  inside the running shell/container scene. The demo registers its
  old in-addon path, so saves made before it moved to
  `savestead_demo/` still Continue.
- Instancing one scene many times into a level (eight cherries, three
  crates) keeps save UUIDs unique: the editor writes a unique
  per-instance UUID override for each copy, and if a scene file still
  carries duplicates, each copy is re-keyed to a different
  deterministic UUID at runtime instead of all deriving the same
  replacement. The editor's startup UUID scan is spread across frames
  instead of loading every scene in one hitch.
- Enabling the plugin registers the `SaveManager` autoload in
  `project.godot` (and disabling removes it), so standalone runs and
  exports find it. An autoload you already have is never replaced.
- Per-stage profiling: `get_stage_report()` shows where save/load
  time went (duplicate scan, snapshot, encode, validate, worker
  serialise/write/verify, read, decode, restore), with a
  per-operation summary of frame and slice timings.

### World persistence

- Entities register once and save/restore automatically: identity by
  UUID, region and parent tracking, relationships, tombstones for
  removed entities, and spawned-object persistence.
- `SaveProperties` nodes save chosen properties of any node — the
  Properties dropdown offers the target node's whole property names
  (children included, e.g. `Weapon/position`), or type a name by
  hand; picking is undoable like any other edit.
- A duplicated node does not stop a save or load: the original
  keeps its UUID and saved data, each duplicate is re-keyed to a
  deterministic replacement UUID (the same replacement every run, so
  its saved data is found again), with a warning and a
  `duplicate_uuid_fixed(old_uuid, new_uuid, node_path)` signal. In
  the editor the copy is re-keyed on entry and the scene marked
  unsaved.
- Validated and optimized consistency modes, a budgeted dirty poll
  that discovers unannounced changes, and `mark_dirty()` for
  explicit change notification.

### Protection and reliability

- Atomic writes with rotating backups, checksums, and
  verify-after-save; crash recovery for interrupted writes.
- Optional AES-256 encryption and HMAC-SHA256 signing on slot save
  files and their rotating backups (thumbnails are not encrypted;
  player settings are HMAC-signed). Protection keys are created for
  the project on first editor open and can be rotated.
- Every save is validated before it is written and every load is
  validated before it is applied, with a rollback snapshot if a load
  fails part-way. Custom validation rules can be added from game
  code.
- Binary (default), `var_text` and JSON serialization providers, with
  optional compression; saves written in an earlier format of the same
  provider still load.
- Cloud-folder sync with conflict detection and resolution, and an
  optional game namespace for shared cloud folders. Steam Cloud
  support is experimental and mock-tested only — never verified
  against a real Steam client.

### Editor tools

- A Setup Wizard for first-run configuration, and a Savestead panel
  with Save Inspector (slots, profiles, backups, Trash), Live data
  editing with undo and change review, Logs, and Project Check.
- In the Save Inspector, saved nodes and world entities show their
  scene name (for example `Cherry1/SaveCherryCollected`) instead of
  a raw UUID, whatever the project names them. Your own data comes
  first (Node states / Flags / Custom data / World state / Spawned
  nodes, empty sections hidden); format, versions, time, profile
  and sync bookkeeping sit in one collapsed "Save info — managed
  by Savestead" group. Saved keys are unchanged, shown in row
  tooltips, and searching by UUID still finds the row.
- Right-click a profile in the Save Inspector to switch, rename or
  delete it, with the option to purge its save files.
- Settings grouped in Project Settings, the everyday ones shown by default and the rest behind
  Advanced Settings, each with a description in the panel and under
  Project > Tools > Savestead.
- UUID tools: generate missing UUIDs, find and fix duplicates.
- Panel settings (export folder, log limit, tab visibility) report a
  failed settings write and roll back instead of claiming the choice
  was saved when it would revert on the next editor start.

### Menus, demo and settings component

- Ready-made save, load, pause, profile, title and slot menus
  (`SSSaveMenu`, `SSLoadMenu`, `SSPauseMenu`, …) with themes, toasts
  and a slot-card list.
- **Sunny Vale**, a playable daytime platformer demo in its own folder outside the addon
  (`savestead_demo/`): menu with Continue, slot card, pause,
  autosave and state that visibly survives save/load, in both Lite
  and Full. Delete the `savestead_demo/` folder to remove it. The demo
  genuinely uses 9 of the 13 Savestead nodes; the other four
  (`SavePoint2D`/`SavePoint3D`, `SaveSpawned`, `SaveOneShot`) are absent
  on purpose, with the reasons in `savestead_demo/README.md`. Health is
  shown as hearts only. Demo art is SunnyLand by ansimuz (CC0) plus a
  few Kenney CC0 icons; the UI font is Pixelify Sans (SIL OFL 1.1) —
  credits and licences ship in `savestead_demo/ASSETS-CREDITS.txt`.
- An optional game-settings component (volume, display, input
  rebinding with reset) under `addons/save_slots/settings/`.
- `set_user_setting()` returns an `Error`, and `SaveSettingControl`
  only announces/applies a value that actually persisted.
  `SaveAction`, `SaveTrigger` and the ready-made save button report
  success only after the save is on disk / the load finished (a
  failed trigger does not spend its one-shot), `reset_save_folder()`
  returns an `Error`, a failed Ironman start leaves the mode
  unchanged, and `end_run()` with no session reports
  `ERR_UNAVAILABLE` instead of success.

- `set_slot_name()` / `rename_slot()`, `erase_global()`, `unlock()`
  and `refresh_from_cloud()` return an `Error` instead of failing
  silently: a rename is flushed to disk before `slot_renamed` fires,
  and a failed delete inside `end_run()` / `on_player_death()` keeps
  the session alive so the call can be retried. The ready-made title
  menu now persists its settings (volume, display, keys) across
  launches, and `SSPauseMenu.quit_to_title()` returns an `Error` and
  stays open when the scene change fails.

### C# and platforms

- A C# wrapper (`csharp/Savestead.cs`) forwarding the API and
  signals, including staged saves and duplicate-UUID fixes.
  `LoadGame()` / `ContinueGame()` / `ReloadLastSave()` return the
  immediate refusal `Error` (which emits no signal) or `Error.Ok`
  for a load that started; `EndRun()` returns the delete's `Error`.
- Local saves are tested on Windows and Linux, and by the author on
  a real Android phone; macOS has not been tested on a real Mac,
  and iOS and web exports are not verified on a real iOS device /
  current web build.

### Verified

- Development suite: 4,853 checks on Godot 4.8, 0 failing, plus
  focused regression suites (save replacement, share-code
  protection, honest node results, honest rename/erase/unlock/
  cloud-refresh results) on Godot 4.8 and 4.4.1,
  verified 2026-12-16.
  Lite is a physically separate build (Full-only code not included)
  verified by import, demo, slot-1 and unlock-attempt tests.
- Fresh-install imports of the shipped Release and Lite packages:
  exit 0, 0 script errors on Godot 4.4.1 and 4.8. Demo save/load
  round-trip passes on both engines in Lite and Full.
