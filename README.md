# AudioLook

A macOS **audio loop** player in a floating / menu-bar window, with **high-quality**
time-stretch and transposition (Signalsmith Stretch engine, offline rendering).
Made to audition and prepare samples before dragging them into a DAW.

A translucent macOS window in the style of the system's own apps: the waveform on a light card
with a time ruler, the transport right under it, three tiles (Tempo, Pitch, Grid) and a MIDI
keyboard strip, in light and dark mode. The interface follows the system
language (English, or French on a French macOS).
See the [changelog](CHANGELOG.md) for what's new.

![AudioLook — a loop with its waveform and playhead](docs/screenshot-waveform.png)

### Support the project
Free and open-source 🙂 — if you feel like it, buy me a few tokens:

[![Buy me tokens](docs/buy-me-tokens.png)](https://paypal.me/lbenh)

## Features

- **MIDI playback**: load a Standard MIDI File (`.mid` / `.midi`) and audition it with Apple's
  built-in General MIDI sound bank. The display becomes a **piano-roll** and every control below
  (loop, tempo, transpose, zoom/pan, grid, space bar) works the same way. Dragging the piano-roll
  exports a **`.mid`** of the A/B region (with your transposition) to drop into your DAW.
  Files with **tempo changes** and time signatures stay in sync: the piano-roll, playhead, loop,
  grid and export all follow the file's tempo map. MIDI files converted from audio, whose
  tempo is a placeholder, get their **real tempo detected** automatically (shown as *detected*).
- **Waveform** with playhead and a time ruler; click to seek. **Zoom** with the mouse wheel or a trackpad pinch;
  **pan** with a two-finger horizontal scroll (trackpad) or **Shift + wheel** (mouse).
- **A/B loop** with crossfade (click-free): **drag across the upper half of the waveform** to draw
  the region, pull its two handles, or the **bar at the top between A and B** to slide the whole
  region (freely, or snapped to the grid).
- **Tempo (BPM)**: automatic detection + match to a target BPM (pitch unchanged).
  The source BPM ("original" in the Tempo tile) is editable, or enter the loop's length in beats.
  A tempo written in the file name (`Guitar 112 BPM Dm.wav`, `loop_120bpm.wav`) is used as is,
  instead of the detection. For sound effects, turn off the **switch of the Tempo tile**: the tile
  greys out, nothing is detected, files play at their own speed and no tempo is shown.
- **Lock the tempo** (padlock in the Tempo tile): every file you browse plays at your song's
  tempo, instead of going back to its own.
- **Key from the file name** (`Dm`, `F#min`, `Bb`, `A minor`) shown in the info line, with the key
  you hear once transposed (`Dm → Em`).
- **Transposition** −24…+24 semitones (tempo unchanged).
- **MIDI keyboard**: play the A/B region as a sampler, from a MIDI keyboard or from a DAW track;
  the playhead follows the note you play (see below).
- **Magnetic grid** (1/16, 1/8, 1/4, bar) derived from the BPM, switched on with **Snap**.
- **Attack preserved** at the loop start (no fade over the first transient — the kick stays punchy).
- **Volume**; click any large value to type it, double-click a slider to reset it.
- **Same volume** (speaker button next to the volume): every file plays at the same loudness, so
  a louder sample doesn't sound better just because it's louder. The gain applied shows in the
  info line, and the drag export uses it too. It never pushes peaks above −1 dBFS.
- **Original** to compare with the unprocessed file.
- Window **opacity** (100 % to 50 %) from the menu bar icon's menu.
- **Follow the Finder selection**: selecting an audio file opens and plays it automatically;
  a non-audio selection stops playback. Playback also stops when the window is closed.
  Click the small **badge on the Play button** (or right-click Play › **Play on Open**) to load files
  without playing them (Space plays).
- **File info** (the **ⓘ** button next to **Original**, or press **I**): a drawer slides out of the
  side of the window with the format, sample rate, bit depth, channels, bit rate, size, and the
  file's metadata: title,
  description, author, category, library, date, copyright… It reads Broadcast Wave (bext), iXML
  and RIFF INFO from WAV files, AIFF text chunks, and the tags of MP3, M4A, FLAC and other files.
- **Export**: **drag the lower half of the waveform** straight into any DAW (or the Finder) — drop it exactly
  where you want it in the arrangement. The exported WAV (24-bit) includes the applied pitch and
  tempo, and, if the A/B loop isn't the whole file, contains only the segment between the markers.
- Settings **kept from one file to the next** (volume / pitch / Original / Same volume). The tempo
  resets to each sample's own BPM, unless it is locked.
- **Keyboard** (in the AudioLook window): ← → previous / next file in the folder, ↑ ↓ transpose by
  a semitone, Return replays from A, Space plays / pauses, L toggles the loop, I shows the file
  info, Esc closes.
- **Open at Login** from the menu bar icon's menu.

### In pictures

![AudioLook — an A/B region dragged over one bar of the loop](docs/screenshot-loop.png)

![AudioLook — the same loop matched to 140 BPM and transposed by three semitones](docs/screenshot-tempo.png)

![AudioLook — a MIDI file shown as a piano-roll, with its keyboard gutter](docs/screenshot-midi.png)

![AudioLook — an A/B region on the piano-roll](docs/screenshot-midi-loop.png)

![AudioLook — the interface in French, following the system language](docs/screenshot-french.png)

## Install (DMG)

Download [`AudioLook.dmg`](AudioLook.dmg), open it and drag **AudioLook** into **Applications**.

The app is **ad-hoc signed** (no paid Apple Developer account), so on **first launch**:
right-click **AudioLook › Open › Open** (macOS 13/14), or System Settings › Privacy & Security ›
**“Open Anyway”** (macOS 15). A short “Read me” is included in the DMG.

AudioLook lives in the **menu bar** (no Dock icon): select an audio file in the Finder and it
opens on its own.

## Updates

From version 1.3.0, AudioLook updates itself: it checks the
[GitHub releases](https://github.com/blckdvc/AudioLook/releases) at launch and once a day, and
offers to install a new version (downloaded, verified, installed in place, relaunched).
Use **Check for Updates…** in the menu-bar menu to check now, or untick **Check Automatically**
to turn it off. Versions before 1.3.0 need to be updated once by hand from the DMG.

![AudioLook — a new version is available, with its release notes](docs/screenshot-update.png)

For the update to install, AudioLook must be in a folder it can write to (e.g. **Applications**),
not launched straight from the DMG.

The download is checked against the SHA-256 published with the release, and the app inside
must be AudioLook, newer, with an intact signature. The app is ad hoc signed, not notarized:
that check proves the download is the one published on GitHub, not who built it.

**Publishing a release** (maintainer): bump the version in `build.sh`, add a section to
`CHANGELOG.md` and push to `main`. GitHub Actions (`.github/workflows/build.yml`) builds the app
on macOS, runs the sampler/MIDI tests and a launch check, then creates the GitHub release (DMG +
SHA-256) that the app looks for and updates the DMG in the repository. `./release.command` does
the same from your Mac.

## Play the sample from a MIDI keyboard

Switch on **MIDI keyboard** (on by default) and play: AudioLook works as a classic **sampler**. The
**root** note (C3 by default) plays the A/B region exactly as you hear it, with the current pitch
and tempo. Each semitone above or below plays it faster or slower, so pitch and length change
together, like on an MPC.

![AudioLook — a held C3 looping the A/B region, the playhead following the note, and the root field](docs/screenshot-keyboard.png)

- **Root note**: type it in the root field (next to **MIDI keyboard**), as a note name (`C3`, `f#2`, `Bb1`) or a MIDI
  number (`60`), then press Return. Or click in the field and play a key: that key becomes the root.
- **Play once**: the region plays while the key is held, to its end at most; releasing the key
  stops the sound. **One shot (to the end)**: one key press plays the whole region, even once the
  key is released (playing the same key again restarts it). **Loop A/B while held**: the region
  loops for as long as the key is held; releasing the key stops the sound.
- Up to 16 notes at once, **velocity** sets the level, **pitch bend** ±2 semitones, and the
  **sustain pedal** holds released notes.
- **Choose the MIDI input** from the menu bar icon: **MIDI Input** lists the connected keyboards
  and controllers. By default all of them are used; tick one or more to listen only to those
  (untick them all to go back to **All Inputs**). **MIDI Channel** keeps every channel (Omni) or
  only one, 1 to 16. Both choices are remembered.
- AudioLook also shows up as a MIDI port called **“AudioLook”**: pick it as the MIDI output of a
  track in Logic (or any DAW) to play the sample from that track. This port is always listened to.
- The **playhead follows the note**: while a note sounds, the playhead and the time counter track
  it through the A/B region at the speed of the note (twice as fast an octave up). With several
  notes held it follows the last one played, then goes back to the transport position.
- Playing a note stops the loop playback. Only audio files are played this way (not `.mid` files).

## Export to a DAW

- **Drag the waveform**: drag the **lower half** of the waveform into your DAW's arrangement and
  drop it where you want (the playhead position, for instance) — works with any DAW. The cursor
  shows a hand there. Dragging across the upper half draws the A/B region instead. A single
  **click** anywhere on the waveform still moves the playhead; the A/B handles and the top bar
  keep their own drags.
- **Processing included**: the exported WAV reflects the current pitch and tempo (unless
  **Original** is on, which exports the unprocessed file).
- **A/B region**: when the A/B loop is *not* the whole file, only the segment between the A and B
  markers is exported. Click **All** in the A/B chip on the waveform to reset A/B and export the whole file.
- To **save** the file instead of dropping it in a DAW, just drag it into a Finder window or onto
  the Desktop.

## Build (without Xcode)

The **Command Line Tools** are enough:

```bash
./build.sh
```

The script compiles the C++ bridge (Signalsmith) with `clang++`, then the app with `swiftc`,
ad-hoc signs it and installs it to `~/Applications/AudioLook.app`.
`DEVELOPER_DIR` is forced to the Command Line Tools (avoids the Xcode license).

To build the DMG: `./makedmg.command` (produces `AudioLook.dmg`).

### Demo mode

`NOINSTALL=1 ./build.sh` builds and signs the app without installing or launching it.

Launched with `-demoData YES`, the app opens synthesized loops instead of following the Finder selection, and stays silent: this is how the screenshots above are made. `-demoStage midi` opens the MIDI file, `-demoStage keyboard` holds a note on the sampler as if played from a MIDI keyboard (`-demoNote 67` picks the note), `-demoStage update` shows the update window without installing anything (add `-demoAllowInstall YES` on a test copy to run the whole update unattended), `-demoLoopA 0.25 -demoLoopB 0.5` sets the A/B region, `-demoTargetBPM 140` the target tempo, `-demoTranspose 3` the transposition and `-demoAppearance dark` (or `light`) forces the appearance. On each push, CI captures the window this way in light and dark mode (`screenshots-<sha>` artifact).

## Architecture

```
Src/
  main.swift                app (menu-bar agent)
  AppDelegate.swift         global shortcut, Finder-selection follow, window
  PlayerViewController.swift UI (waveform, controls, export)
  LoopPlayer.swift          A/B loop playback, fades, re-render
  SamplerVoices.swift       polyphonic sampler played from MIDI (varispeed, A/B region)
  MidiInput.swift           CoreMIDI input: chosen sources and channel + virtual “AudioLook” port
  MidiFile.swift            Standard MIDI Files: notes, tempo map, time signatures, region export
  MidiTempoDetector.swift   real tempo and bar start of MIDI files converted from audio
  SampleProcessor.swift     file read + Signalsmith render + WAV export
  BPMDetector.swift         tempo detection (RMS envelope + autocorrelation)
  WaveformView.swift        waveform + A/B handles + magnetic grid
  WaveformAnalyzer.swift    peak/RMS computation
  LogicImporter.swift       temp WAV export for drag-and-drop / render
  Localize.swift            tiny EN/FR localization helper
  StretchBridge.{h,cpp}     C bridge to Signalsmith Stretch
  Bridging.h                Swift/C bridging header
Vendor/                     Signalsmith Stretch + Linear (headers)
```

## Licenses

Third-party code in `Vendor/` (see `LICENSE-THIRD-PARTY.md`):
- [Signalsmith Stretch](https://github.com/Signalsmith-Audio/signalsmith-stretch) — MIT
- [Signalsmith Linear](https://github.com/Signalsmith-Audio/linear) — MIT
