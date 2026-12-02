# Rigol Viewer

Native macOS app that shows a Rigol oscilloscope live over the network, in two switchable views:

- **Waveform** (default): reads the raw sample data and draws the traces itself — grid, channel and
  trigger markers, V/div, timebase, trigger status and per-channel measurements (Vpp, max, min, mean,
  RMS, frequency). ~18 updates/s on a DS1054Z with one channel, which is as fast as the scope
  refreshes its own waveform buffer. Each extra channel costs ~45 ms, because switching the
  scope's waveform source (`:WAV:SOUR`) is that slow in its firmware.
- **Screen**: mirrors the scope's own display as screenshots, menus and all. Slow (~1 fps on a DS1000Z).

Type the scope's IP, press Connect, flip between views with the segmented control or ⌘1 / ⌘2 — the
connection stays up. Universal binary (Apple silicon + Intel), macOS 13+, no dependencies.

Tested on a DS1054Z. Written against the DS1000Z command set; other Rigol series with the same `:WAV`
commands (MSO5000, DHO) should work in Waveform view but are untested.

## Build

```bash
./build.sh
```

Produces `build/Rigol Viewer.app` and `build/RigolViewer.zip` (for sharing). Needs only the Xcode Command Line Tools.

## Use

- Talks raw SCPI on TCP port 5555 (enable LAN on the scope). On first connect macOS asks for Local Network access; allow it.
- Drops and reconnects automatically if the scope reboots or the link blips.
- ⌘S saves the current view as an image, ⇧⌘C copies it, ⇧⌘E exports the samples as CSV (time, volts
  per channel; Waveform view only).
- Settings (⌘,): port, screenshot command (default `:DISP:DATA? ON,OFF,PNG`, the DS1000Z syntax),
  connect on launch.
- It only reads from the scope, apart from setting the waveform readout format (`:WAV:MODE NORM`, `:WAV:FORM BYTE`).

## Running it on another Mac

The app is ad-hoc signed, not notarized. After unzipping a downloaded copy, either right-click → Open
(then System Settings → Privacy & Security → Open Anyway), or strip the quarantine flag:

```bash
xattr -dr com.apple.quarantine "Rigol Viewer.app"
```
