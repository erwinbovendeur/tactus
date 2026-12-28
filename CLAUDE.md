# Tactus: handover

macOS app that listens to live music and sends MIDI clock in time with it. A home-grown alternative to Waveclock (Wavesum). The user, Erwin, speaks Dutch. The interface, code comments and documentation are in English.

## Status

- **Builds and runs on macOS** (first run: 2026-12-28, from `build/`, not installed). Checked there: audio input, panel shown/hidden by reopening the app without stealing focus, virtual MIDI port, 24 ticks per beat at a 120 BPM test beat, Start, and Stop on silence and on quit.
- Known issue: the dragged panel position is not remembered. `Grip.mouseDown` appears to save the origin before the drag has finished.
- Not checked yet: real touchscreen, the M32R, a receiving program, `./build.sh install`.
- Tested so far: beat detection on synthetic rhythms (62-174 BPM, usually within a few ms) and a few real recordings, the `Conductor` logic in real time with simulated audio and MIDI, and the panel in Chromium.

## Do first

1. Fix the panel position issue above.
2. Check by eye: level meter, tempo and beat in the Dock icon, and the Dock menu.
3. Check the MIDI port `Tactus` in the receiving program.
4. Operate it with a real touchscreen, including scrolling in Settings.
5. `./build.sh install` changes `/Applications` and the Dock (it restarts the Dock): check with Erwin first.

## Structure

- `Sources/BeatEngine`: pure Swift, no Apple frameworks. `OnsetDetector` (onset curve) -> `BeatTracker` (tempo and phase, about 21x per second) -> `ClockModel` (smooth clock, normally never jumps).
- `Sources/Tactus/Conductor.swift`: ties everything together. The tracker lives on `queue`, the clock behind `lock`; a dedicated thread sends the ticks.
- `AudioInput.swift`: Core Audio IOProc. Channel 0 = everything mixed, otherwise 1, 2, 3...
- `MidiOut.swift`: virtual port plus selected outputs.
- `main.swift`, `Panel.swift`, `DockIcon.swift`: floating `NSPanel` with WKWebView, and the Dock icon.
- `MenuBarItem.swift`: tempo and beat in the menu bar. Click toggles the panel, right-click opens the menu.
- `Resources/index.html`: the entire panel. In a browser it plays a demo; `#0` to `#3` after the URL selects the state.
- `site/`: the website, one static English page without dependencies or tracking. View only, no download. `site/panel.html` is a copy of `Resources/index.html`: never edit it, `build.sh` refreshes it. In an iframe the demo posts its color to the page. Preview with `python3 -m http.server --directory site`; opening the file directly may not load the panel.
- `.github/workflows/dmg.yml`: builds `Tactus.dmg` with `./build.sh dmg` (universal). A tag such as `v1.0` also creates a GitHub release. Not signed with a Developer ID or notarized yet, so macOS blocks the first launch on other Macs.
- `swift run -c release beatcheck song.wav [slow|normal|fast]`: test detection on a 16-bit WAV.

## Decisions

- Read `.impeccable.md` before any design work: users, personality, status colors and the five design principles.
- Swift with an HTML panel, so the controls can be tested without a Mac.
- Colors: green in sync, orange seeking, blue held, gray silent or off. Same color in the Dock and the menu bar (darker shades on a light menu bar). The idea comes from Pulse 2 (Hybrid Constructs); do not copy its design.
- "In sync" requires confidence > 0.45 and phase error < 0.06 beat; it drops out at 0.35 and 0.12. Speech sometimes reaches 0.4-0.6, so it can briefly turn green.
- The menu bar item exists alongside the Dock icon, because an auto-hiding Dock hides the tempo. It has a fixed width so neighboring icons do not shift.
- A tapped tempo expires on silence, so it does not carry over to the next song.
- In the panel, white means "this applies now"; every other button is an action. There is no Auto button: turning Hold off also drops a tapped, halved or doubled tempo.
- The 1 is not detected; 4/4 time is assumed.
- License: MIT with the Commons Clause. Free to use, also at paid gigs, but not to sell. Call it "source available", never "open source".

## Usage

The source is a Midas M32R over USB (32 channels). Erwin was considering the LR bus; the advice is a pre-fader mono bus with kick, snare and bass, without speech. It is not yet known which program or console will receive the clock.

## Ideas, not agreed yet

- Stereo pair as a channel choice (for example 15+16)
- System audio without a virtual cable
- OSC output and control via MIDI (foot pedal)
- Ableton Link
