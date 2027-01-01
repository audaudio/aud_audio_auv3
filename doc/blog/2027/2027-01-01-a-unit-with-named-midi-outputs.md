<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# A unit with named MIDI outputs

## Motivation

- A unit had one MIDI output. An editor that plays several voices could only send
  them all to one track
- The trial unit of 1.1.4 showed that a host can do more: Loopy Pro on an iPad lists
  64 outputs by name, and follows when a name changes
- What a host sends could only play the graph. An editor that is to be played by a
  track needs an input of its own

## Strategy

- The core, `aud_audio_plugin` 1.8.0, already holds the names, the times, the held
  notes and the rules of several sources. The unit adds what is Apple's: cables,
  key-value observing, the MIDI buffer of the host
- An output is a number: it is the port of a message of the editor and the virtual
  cable at the host
- A unit that asks for nothing stays what it was

## The outputs

- `"midiPorts": 64` in `plugin.json` gives 64 outputs behind "MIDI Out". The editor
  names them with `AudShellPortNames` and plays at one with `AudShellMidi.port`
- `MIDIOutputNames` is observable. A host hears of new names once per change, also when
  a state brought them: some hosts ask for the names before they restore the state
- The names are in `fullState` once one differs from its default
- Several sources may play one output: a tone leaves it once

## The second input

- `"remoteInput"` in `plugin.json` gives the unit two virtual cables in. Cable 0 plays
  the graph as before. What arrives at cable 1 reaches the editor as
  `AudShellRemoteMidi`, with its sample position, and never the graph
- It goes from a thread of the engine straight to the Dart code of the editor. In the
  test host, with blocks of 128 frames, an answer is back after 65 frames in the middle
  and 266 at most

## The buffer of the host

- The host takes 341 MIDI messages a block and answers every further one with an error,
  which the unit did not read. With 64 outputs one busy beat can pass that, and a note
  would have lost its end
- The unit asks for a larger buffer now, and what finds no room leaves with the next
  block, in its order. 6,400 controllers within 100 frames all arrive, as bytes
  within 192 frames and as event lists within 576

## Result

- `node scripts/host.js --ports` checks all of it out of process, in MIDI bytes and in
  MIDI event lists; `auval` passes for the instrument and the music effect
- 64 outputs and a second input take 2.3 MB per instance. Four instances take 9 MB more
  than without them
- The trial unit links for iOS now: `UIKit` and `CoreGraphics` were missing in the
  settings of the build

## Open Points

- The editor ends with its view, so the outputs send while the view is open
- Nobody has looked at the unit in a host yet. Logic Pro mixes all outputs of a unit,
  and no host is known that offers the second input
