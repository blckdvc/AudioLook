# Changelog

All notable changes to **AudioLook**.

## 1.7.2 — 2026-12-19
- **New menu bar icon.** The generic round waveform symbol is replaced by the waveform of the
  app's icon, with its tall centre line and no frame: easier to spot in a light or dark menu bar.

## 1.7.1 — 2026-12-18
- **The attack is no longer softened when the loop is off.** Starting playback from A (Space or
  the Play button) used a short fade-in that ate the first milliseconds of the transient; it now
  starts intact, as it already did in loop mode. Resuming mid-file still fades in to avoid a click.

## 1.7.0 (2) — 2026-12-18
- **Play on Open moves to the Play button.** A small badge on the Play button switches it on and
  off (also in the Play button's right-click menu).
- **Tempo on/off in the Tempo tile.** A switch in the tile turns the tempo off: the tile greys
  out, nothing is detected and files play at their own speed. Turn it back on and the current
  file's tempo is detected again, without reloading it.
- **File info is now a drawer** attached to the window. The **ⓘ** button next to **Original**
  (or the **I** key) slides it out of the right side (the left side when the window is against
  the right edge of the screen); it follows the window when you move or resize it.
- These options left the menu bar icon's menu.

## 1.7.0 — 2026-12-18
Suggestions from [@dbncreation](https://github.com/dbncreation) ([#7](https://github.com/blckdvc/AudioLook/issues/7)), thanks!
- **Draw the A/B loop with the mouse.** Drag across the upper half of the waveform to set A and B
  in one gesture (snapped to the grid when Snap is on). The lower half still drags the file or
  the region out to a DAW or the Finder; the cursor shows which half does what.
- **Play on Open can be switched off.** Untick it in the menu bar icon's menu: files selected in
  the Finder load without playing, and Space starts them.
- **Detect Tempo can be switched off.** Handy for sound effects: files play at their own speed,
  the info line and the Tempo tile show no tempo, and loading skips the analysis. Type a source
  tempo or a number of beats to get the tempo controls back for one file; a tempo in the file
  name is still used.
- **File info window.** Press **I** (or **File Info** in the menu bar icon's menu) for format,
  sample rate, bit depth, channels, bit rate, size and date, plus the file's metadata: title,
  description, author, category, library, copyright… read from Broadcast Wave (bext), iXML and
  RIFF INFO chunks, AIFF text chunks and MP3 / M4A / FLAC tags. It follows the file you browse
  and stays open from one launch to the next.
- **One shot from the MIDI keyboard.** A new mode, **One shot (to the end)**, plays the whole A/B
  region from a single key press, even once the key is released.

## 1.6.2 — 2026-12-05
- **Readable release notes in the update window.** The notes of a new version showed as raw
  Markdown, with asterisks and lines broken in the middle of sentences. They are now laid out
  as a list, with bold titles.

## 1.6.1 — 2026-12-03
- **No more crackling while you adjust the loop.** Dragging the A/B handles or the bar between
  them restarted playback on every mouse movement, dozens of times a second. The loop now keeps
  playing while you drag and switches to the new region once, as soon as the handle stops, and
  playback resumes mid-loop with a short fade-in instead of a click.
- **Follows the macOS accent colour live.** The play button, the waveform, the A/B handles, the
  loop and the active buttons already use the accent colour from System Settings › Appearance;
  they now switch to a new colour as soon as you change it, without quitting AudioLook. With
  **Multicolour** selected, macOS gives apps blue.

## 1.6.0 — 2026-12-03
- **Same volume.** A new speaker button next to the volume plays every file at the same
  loudness, so you compare sounds, not levels. The gain shows in the info line (for example
  **−6.2 dB**) and the drag export uses it too. A boost never pushes peaks above −1 dBFS.
- **Lock the tempo.** The padlock in the Tempo tile keeps the target tempo from one file to the
  next: browse loops and hear each one at your song's tempo.
- **Tempo from the file name.** A file named `Drum Loop 105 BPM.wav` or `loop_120bpm.wav` plays
  at that tempo instead of the detected one (and loads faster). The info line drops the **≈**.
- **Key from the file name.** `Dm`, `F#min`, `Bb` or `A minor` in the name shows in the info line,
  with the key you hear once transposed (`Dm → Em`).
- **Keyboard:** ↑ ↓ transpose by a semitone, Return replays from the start of the loop.
- **Open at Login** in the menu bar icon's menu.

## 1.5.4 — 2026-12-02
- **Automatic tempo detection for MIDI files converted from audio.** Such files (from
  transcription tools or conversion websites) carry a placeholder tempo, often 120, and their
  notes fall between the grid lines. AudioLook now finds the real tempo (to 0.01 BPM) and where
  the bars start. The BPM shown, the grid, loop snapping and the MIDI export follow it; the sound
  does not change. The info line says **detected**.
  - MIDI files made in a DAW, whose notes already sit on their own grid, keep their tempo.
  - The exported `.mid` is written at the detected tempo with the notes moved onto its bars, so
    it lines up in Logic.
- MIDI export writes every position on the file's tick grid, so re-timed notes do not drift.

## 1.5.3 — 2026-12-02
- **MIDI files with tempo changes now stay in sync.** The piano roll, the playhead, the A/B loop,
  the grid and the export all follow the file's real tempo map and time signatures. Before, a
  file whose tempo changed (or whose events went on after the last note) showed its notes away
  from the playhead, and the loop snapped to a grid at the starting tempo, so it came back at
  the wrong moment.
- The grid follows tempo changes and time signatures (3/4, 6/8, changes mid-song).
- Exporting or dragging a MIDI region keeps the tempo changes and time signatures, scaled to the
  chosen tempo, instead of flattening them to one tempo.
- The info line shows **variable tempo** when the file's tempo changes.

## 1.5.2 — 2026-11-29
- **Choose the MIDI input.** The menu bar icon's menu has a new **MIDI Input** submenu that lists
  the connected keyboards and controllers. All inputs are used by default; tick one or more to
  listen only to those. Untick them all to go back to **All Inputs**. The “AudioLook” port, used
  from a DAW, is always listened to.
- **MIDI Channel**: keep every channel (Omni) or listen to one channel only, 1 to 16.
- Both choices are remembered and apply at once.

## 1.5.1 — 2026-11-29
- **A cleaner window, built around the player.** The top bar only shows the file name and its
  info; the transport moves under the waveform: the time in large type, back to start, a big
  play button and loop, then **Original** (hear the file without processing) and the volume.
- The waveform sits on a light card (near-black in dark mode) with a **time ruler** that follows
  the zoom. The A/B region is tinted, and a small chip shows the A and B times with **All** to
  loop the whole file again.
- Three tiles, **Tempo**, **Pitch** and **Grid**, show their value in large type (click it to
  type a new one). Double-click a slider to reset it. The source tempo and the number of beats
  are still editable in the Tempo tile.
- The **MIDI keyboard** settings are in a strip at the bottom of the window.
- **Window opacity** moves to the menu bar icon's menu, and is remembered.
- The window is 720 × 560 by default.

## 1.5.0 — 2026-11-28
- **A new, more modern window.** The file name and the transport (Whole loop, loop, play, time)
  move into a unified toolbar, and the window background is translucent, in light and dark mode.
- Settings are grouped in two cards: **Tempo** (target ← source), **Pitch** and **Volume**;
  **Snap**, **Length** (beats) and **MIDI keyboard**.
- Switches replace the checkboxes, and the values are plain text you click to edit.
- The grid is a segmented control: 1/16 · 1/8 · 1/4 · Bar (1/128, 1/64 and 1/32 are gone).
- The waveform's played part has an accent gradient, with rounder A/B handles.
- The window is a little larger by default (720 × 520).

## 1.4.2 — 2026-11-25
- **Type the root note.** The list of 128 notes is replaced by a small field: type a note name
  (`C3`, `f#2`, `Bb1`) or a MIDI number (`60`) and press Return. Without an octave (`F#`), octave 3
  is used; an entry that can't be read leaves the root unchanged.
- With the cursor in that field, the key you play on the MIDI keyboard becomes the root note.

## 1.4.1 — 2026-11-25
- **The playhead follows the note you play.** While a MIDI note sounds, the playhead and the time
  counter track that note through the A/B region, at the speed of the note (twice as fast an
  octave up). With several notes held it follows the last one played; when the notes stop it goes
  back to the transport position.

## 1.4.0 — 2026-11-25
- **Play the sample from a MIDI keyboard.** AudioLook works as a classic sampler: the **root
  note** (C3 by default) plays the A/B region as you hear it, and the other notes play it higher
  and faster or lower and slower.
  - Two modes: **Play once** or **Loop A/B while held**. Releasing the key stops the sound.
  - Up to 16 notes at once, velocity, pitch bend (±2 semitones) and sustain pedal.
  - Listens to every connected MIDI device, and adds a MIDI port called **“AudioLook”** that a
    track in Logic (or any DAW) can play.
  - A new **MIDI keyboard** row in the window; a played note stops the loop playback.

## 1.3.0 — 2026-11-16
- **Automatic updates** — AudioLook checks GitHub for a new release at launch and then once a
  day. When one is available it shows the release notes and offers **Install and Relaunch**,
  **Later** or **Skip This Version**. The new version is downloaded, verified (SHA-256 when
  published, same app, newer version, intact signature), installed in place and relaunched.
- Menu-bar entries **Check for Updates…** and **Check Automatically** (on by default).
- **Renamed audiolook → AudioLook**, in the app, the disk image and the repository.
- **New bundle identifier**, `com.blckdvc.AudioLook`. macOS treats it as a new app: the window
  goes back to its default place once, and the permission to read the Finder selection is
  asked again. Earlier versions do not update themselves: install this one once from the DMG.
- **Fix** — opening a file through a symbolic link now selects that file instead of the first
  one in its folder.
- A silent **demo mode** (`-demoData YES`) for screenshots, and `NOINSTALL=1 ./build.sh` to
  build without installing.

## 1.2.2 — 2026-10-27
- **Piano keyboard in the piano-roll** — a vertical keyboard on the left (black / white keys)
  with shaded black-note lanes and an octave line at each C, so pitches are easy to read.

## 1.2.1 — 2026-10-27
- **MIDI volume** — the **Volume** control now works for `.mid` files too (it sets the MIDI
  Channel Volume, so it changes the level without affecting the timbre).

## 1.2.0 — 2026-10-27
- **MIDI playback** — load Standard MIDI Files (`.mid` / `.midi`) and audition them with
  Apple's built-in **General MIDI** sound bank. The waveform area turns into a **piano-roll**;
  A/B loop, tempo, transpose, zoom / pan, magnetic grid and the space bar all work as with audio.
- **Transpose & tempo on MIDI** — the Pitch control shifts the notes, the tempo re-times
  playback (both non-destructive).
- **Drag a MIDI region into your DAW** — dragging the piano-roll exports a `.mid` of the A/B
  region (with your transposition applied), ready to drop onto a track and play with your own
  instruments.

## 1.1.3 — 2026-10-24
- **Aligned controls** — Volume / Pitch (and Tempo / Grid) now sit on shared,
  aligned columns (icon · label · slider · value · reset) instead of drifting with
  each label's width. Stays compact (two columns).
- **Finer magnetic grid** — added **1/32, 1/64, 1/128** divisions.

## 1.1.2 — 2026-10-24
- **Much sharper waveform** — redrawn as a smooth, anti-aliased **min/max envelope**
  at up to ~1 point per sample (capped), so it stays crisp when zoomed.
- **Space bar** toggles play/pause once the player has keyboard focus (click the
  window). The player follows the Finder **without stealing focus**, so arrow-key
  browsing in the Finder keeps working.
- Removed the inoperative **⌘Q** shortcut shown next to "Quit" in the menu.

## 1.1.0 — 2026-10-24
- **Waveform zoom** — mouse wheel or trackpad pinch; **pan** with a two-finger
  horizontal scroll or **Shift + wheel** (zoom and pan around the cursor).
- **Higher-resolution waveform** — detail scales with the file length, so zooming in
  stays sharp instead of blocky.
- **Export by dragging the waveform** straight into any DAW (or the Finder). The
  exported WAV (24-bit) carries the applied **pitch and tempo** (unless Bypass is
  on). The separate drag chip and the **Render** button were removed.
- **Automatic A/B-region export** — when the loop isn't the whole file, only the
  segment between the A and B markers is exported (no checkbox); the bounds follow
  the markers shown on the waveform.
- **More precise BPM detection** — sub-lag (parabolic) interpolation removes the
  ~1 BPM rounding bias.
- **Two-column layout** (Volume / Pitch · Tempo / Grid) with a cleaner footer.
- **Window size and position remembered** between launches.
- **Tempo resets to each sample's own detected BPM** (no longer carried over).
- **Space bar** toggles play / pause.
- **Attack preserved** at the loop start (the first kick stays punchy).
- **About** window now shows a clickable **"buy me tokens"** badge (→ PayPal).
- Interface **follows the system language** (English / French).
- Wider A/B handle grab zone.

## 1.0 — 2026-10
- Renamed **LoopLook → audiolook**, new Finder-inspired icon.
- **BPM** detection and tempo matching (replacing the old "%").
- **Magnetic grid** (1/16, 1/8, 1/4, bar) and a **move bar** to slide the A/B region.
- **Click-free** playback (crossfades); playback stops when the window is closed.
- Adjustable window transparency, hidden title bar, keyboard-editable values.
- Export: drag-and-drop the processed WAV (24-bit) into any DAW.

## 0.1
- Initial release (as **LoopLook**): floating / menu-bar audio loop player with
  A/B looping and high-quality time-stretch / transposition (Signalsmith Stretch).

---

## Support the project
Free and open-source 🙂 — if you feel like it, buy me a few tokens:

[![Buy me tokens](https://raw.githubusercontent.com/blckdvc/AudioLook/main/docs/buy-me-tokens.png)](https://paypal.me/lbenh)
