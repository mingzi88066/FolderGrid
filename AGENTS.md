# Folder Grid

A SpringBoard tweak: a Home Screen folder icon whose mini icon grid holds N×N
apps, with the mini icon size, spacing and floaty folder size configurable.

## Build and install

- `apelin_project_build` runs `apelin/build.sh` (external build, no Theos).
  It writes one package: `com.apelin.foldergrid_<version>_<architecture>.deb`.
- Install with `apelin_package_install`, then `apelin_package_confirm_loaded`
  with `respring: true` for the SpringBoard target.
- Release builds: `apelin_project_build` with `configuration: release`, once per
  bootstrap (`roothide` → `iphoneos-arm64e`, `rootless` → `iphoneos-arm64`).

## How it works

- `SBIconListFlowLayout` reports 3×3 for a folder's grid; its subclass
  `SBIconListFlowExtendedLayout` is the Home Screen's own layout and must be
  left alone.
- `SBHFolderIconVisualConfiguration` `gridCellSize` / `gridCellSpacing` are the
  mini icons' size and spacing; auto fit derives the cell size from the box the
  stock 3×3 grid occupies (3 cells + 2 gaps).
- `SBHFloatyFolderVisualConfiguration` `contentBackgroundSize` is the floaty
  folder's size.

## Threading rules that matter

- Hooks run on layout queues too. Never write preferences, allocate collection
  objects shared across calls, or do I/O inside a hook without a main-thread
  check: doing so crashed SpringBoard during startup icon layout before.
- Clamp every value a hook returns (`isfinite`, sane bounds). A NaN reaching
  `CALayer setPosition` through the icon layout raises an exception and puts
  the device in safe mode.

## Settings

Domain `com.apelin.foldergrid`; keys `enabled`, `gridCount`, `iconSize`,
`iconSpacing`, `floatyWidth`, `floatyHeight`, `autoFit`, `debugLog`.
Diagnostics (only with `debugLog` on) are written to
`com.apelin.foldergrid.probe`, key `probe`.

Read them with:

```sh
cp /var/mobile/Library/Preferences/com.apelin.foldergrid.probe.plist /tmp/p.plist
plutil -convert xml1 /tmp/p.plist && sed 's/<[^>]*>//g' /tmp/p.plist
```
