<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Change the graph of the unit while the host plays

## Motivation

- The editor inside the extension could not change the graph of its unit
- Hosts give audio to a music effect only, and the unit was an instrument only
- App and extension had no common place for the content of the user

## Strategy

- Take the graph session, the timed MIDI and the state from `aud_audio_plugin`
- List the same unit twice instead of building two extensions
- Prove everything out of process, as Logic Pro loads it

## What is new

- The editor opens the graph with `AudShellGraph.link` over `AudAuv3Shell`
- A changed graph is in `fullState`. Hosts that observe the state or the latency
  hear of it
- With `inputs` 1 the extension lists `aumu` and `aumf` with one subtype. The music
  effect pulls its input into buffers made beforehand; the instrument hears silence
- The notes of the editor reach the host's MIDI output at their frame, or only
  there
- `shared:` leads to the container of `appGroup`

## The test host

- The example's editor changes the graph by itself when the restored settings ask
  for it. A click would need the permission to control the Mac
- `--app-group` signs app and extension for a group of the team. The app writes a
  file, the editor reads it, the unit takes it as an asset
- With a signature other than ad hoc the build gets a bundle id of its own: the
  sandbox keeps a container per id, and one of another signature waits for the user

## Proof

- The editor builds a voice and changes the graph 200 times while 128 frames render
  at the pace of the clock; the first change is adopted after 8 ms
- Two other instances play the state without an editor, sample for sample as the
  first one
- A sine at the input of the music effect comes out unchanged
- App, editor and unit read one file, all sandboxed
- `auval -strict` passes for both types; the library compiles for iOS and its
  simulator

## Open Points

- The footprint of one and of four instances on an iPad
- How Logic Pro and GarageBand show the music effect
