<p align="right">
  <a href="./README.md">日本語</a> | <strong>English</strong>
</p>

<div align="center">

# Horse Runner for macOS

Legendary horses race across your desktop while you work.

<img src="./docs/images/all-horses-running.gif" alt="Five horses running" width="100%">

<sub>Duramente · Equinox · Gold Ship · Liberty Island · Orfevre</sub>

</div>

## What is Horse Runner?

Horse Runner is a native macOS menu-bar app that brings pixel-art horses to your desktop. Their speed responds to either your typing or your computer's CPU/GPU usage, and they rest or fall asleep when activity drops.

## Meet the horses

<table>
  <tr>
    <td align="center"><img src="./Assets/horses/duramente/frames/duramente_base.png" alt="Duramente" width="145"><br><strong>Duramente</strong></td>
    <td align="center"><img src="./Assets/horses/equinox/frames/equinox_base.png" alt="Equinox" width="145"><br><strong>Equinox</strong></td>
    <td align="center"><img src="./Assets/horses/goldship/frames/goldship_base.png" alt="Gold Ship" width="145"><br><strong>Gold Ship</strong></td>
    <td align="center"><img src="./Assets/horses/liberty-island/frames/liberty_base.png" alt="Liberty Island" width="145"><br><strong>Liberty Island</strong></td>
    <td align="center"><img src="./Assets/horses/orfevre/frames/orfevre_base.png" alt="Orfevre" width="145"><br><strong>Orfevre</strong></td>
  </tr>
</table>

One horse is selected at random on each launch. You can switch horses at any time from the menu or rotate automatically every 15, 60, or 120 minutes.

## Highlights

- **Runs with your work** — speed responds to your typing rate or CPU/GPU usage
- **Five selectable horses** — choose one manually or rotate randomly on a schedule
- **Expressive animation** — running, idling, sleeping, petting, and eating animations in both directions
- **A natural desktop companion** — adjust size, position, always-on-top behavior, or keep the horse behind other apps
- **Private by design** — only key-down timing is observed; Horse Runner never identifies pressed keys or stores typed content

## Run it

### Requirements

- macOS 13 or later
- Apple Command Line Tools

```bash
make run
```

This builds and opens:

```text
build/Horse Runner.app
```

### First-launch setup

When macOS asks, allow **Input Monitoring**. This lets the horse respond while another app, such as Outlook, has focus.

If the horse only runs while Horse Runner is active, choose **Input Monitoring: Open Settings…** from the menu-bar horse icon, then enable Horse Runner under **Privacy & Security > Input Monitoring**. Follow the macOS prompt if it asks you to quit and reopen the app.

## Controls

| Action | Result |
| --- | --- |
| Type anywhere | Run; faster typing produces faster movement |
| Stop typing | Return to idle, then fall asleep after 30 seconds |
| Click | Pet animation |
| Double-click | Eat animation |
| Drag | Move the horse to another position or display |
| Right-click | Open the Horse Runner menu |
| `Shift-Command-H` | Hide or show the horse from any app |
| Menu-bar horse icon | Pause, configure, preview, center, launch at login, or quit |

### Menu-bar settings

- **Run Based On** — choose `Typing` or `Computer Usage (CPU / GPU)`
- **Usage Sensitivity** — tune how strongly CPU/GPU activity affects the horse
- **Horse** — select a horse or rotate automatically every 15, 60, or 120 minutes
- **Stay Behind Other Apps** — keep the horse behind app windows
- **Size** — resize from 25% to 125% (default: 40%)

## Add a horse

Create a directory under `Assets/horses` whose name is a stable lowercase ID. For example:

```text
Assets/horses/contrail/
├── horse.json
└── frames/
    ├── idle/
    ├── idle_left/
    ├── run/
    ├── run_left/
    ├── pet/
    ├── pet_left/
    ├── eat/
    ├── eat_left/
    ├── sleep/
    └── sleep_left/
```

Add this manifest as `horse.json`:

```json
{
  "schemaVersion": 1,
  "id": "contrail",
  "displayName": "コントレイル"
}
```

The `id` must match the directory name and may contain lowercase ASCII letters, numbers, and hyphens. `displayName` appears in the Horse menu. The optional `"isDefault": true` field is retained for catalog compatibility, but launch selection is random; at most one manifest may include it.

Every animation directory must contain at least four transparent PNG frames. Frame counts and canvas widths can differ between animations and horses. Use zero-padded filenames such as `run_00.png` and `run_01.png`, because frames play in filename order. Use the current assets as a sizing and alignment reference.

Validate the catalog after adding a horse. The check rejects missing animations, malformed manifests, invalid IDs, and multiple default horses.

```bash
make check
```

## Build and verify

```bash
make build
make check
```

To briefly load all CPU cores and test computer-usage mode, run the following command. The test stops automatically after 15 seconds; press `Control-C` to stop it early.

```bash
make cpu-test
```

The build is a locally ad-hoc-signed Universal app for Apple Silicon and Intel Macs. To keep it, move `build/Horse Runner.app` into `/Applications`.

## Create an installer disk image

```bash
make dmg
```

This creates `build/Horse Runner-1.1.0-universal.dmg`. Open the DMG and drag Horse Runner to the Applications shortcut.

The local build is ad-hoc signed. Distribution without a Gatekeeper warning requires signing with an Apple Developer ID certificate and notarizing the app with Apple.

## Project layout

- `Sources/HorseRunner/main.swift` — AppKit overlay, keyboard and CPU/GPU monitoring, animation behavior, and menu-bar controls
- `Assets/horses/<id>/horse.json` — horse identity and menu metadata
- `Assets/horses/<id>/frames/` — transparent PNG animation frames for one horse
- `Resources/Info.plist` — macOS app metadata and Input Monitoring privacy message
- `scripts/build.sh` — Universal app compiler and packager
- `scripts/check.sh` — resource, plist, build, and signature checks
- `scripts/dmg.sh` — distributable disk-image creator
