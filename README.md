# Tactus

Listens to music and sends MIDI clock in time with it. Lives in the Dock and the menu bar, with large buttons made for a touchscreen. Original code, inspired by Waveclock.

*Tactus* is Latin for "touch". In Renaissance music it was the basic beat, shown by a movement of the hand. Today it still means the beat you naturally tap along to.

## Installing

Requires macOS 13 or later. Install Apple's build tools once: `xcode-select --install`.

```bash
cd Tactus
./build.sh install
```

This builds the app, puts it in Applications and in the Dock (the Dock restarts briefly) and launches it. Grant access to the microphone; that is what macOS calls every audio input.

To distribute with your own certificate: `SIGN_ID="Developer ID Application: ..." ./build.sh`, then notarize.

To make a disk image for Apple silicon and Intel: `./build.sh dmg`. On GitHub, pushing a tag such as `v1.0` builds it and adds it to a release. The app in it is not notarized, so on another Mac the first launch is blocked: open System Settings, Privacy & Security, and choose Open Anyway.

## Connecting

- **MIDI:** in your lighting or music software, choose the input `Tactus` as MIDI clock. Turn on physical outputs in Settings.
- **Mixing console:** choose it as the audio input, then pick the channel, for example the kick.
- **Sound from the Mac itself:** use a virtual cable such as BlackHole and choose it as the input.

## Colors

The panel, the Dock icon and the menu bar item use the same color.

| Color | Meaning |
| --- | --- |
| Green | In sync: the beat is clear and the clock lands on it |
| Orange | Seeking or unsure; a running clock continues at the last tempo |
| Blue | Tempo held |
| Gray | Silent or off |

The white beat is the 1 (black on a light menu bar).

## Controls

| Button | Does |
| --- | --- |
| Dock icon | Show or hide the panel; displays tempo and beat itself |
| Menu bar item | Shows tempo and beat; click to show or hide the panel, right-click for the menu. Hold ⌘ and drag to move it |
| Large tempo area | Takes over tempo and beat from 3 taps onwards |
| ½× / 2× | Halve or double the tempo |
| This is the 1 | The nearest beat becomes the 1; the receiver restarts on the next 1 |
| Hold | On (white): the tempo stays fixed, even through speech or silence. Off: listens freely again and forgets a tapped tempo |
| Slow / Normal / Fast | Preference around 76, 108 or 170 BPM |

The beat count assumes 4/4 time and the 1 is not detected automatically: tap "This is the 1".

## Code

- `Sources/BeatEngine`: detection and clock, without Apple frameworks
- `Sources/Tactus`: Core Audio, CoreMIDI, Dock and window
- `Resources/index.html`: the panel; open it in a browser for a demo
- `site`: the website; preview it with `python3 -m http.server --directory site`
- `swift run -c release beatcheck song.wav`: test detection on a 16-bit WAV file

## License

MIT with the [Commons Clause](https://commonsclause.com), see [LICENSE](LICENSE). In short: use Tactus for free, also at paid gigs, and change and share it as you like, but do not sell it. This makes it source available, not open source.
