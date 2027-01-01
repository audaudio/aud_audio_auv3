<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# A unit with sixteen audio inputs

## Motivation

- A unit had one audio input. Whoever wants to record several instruments of a host in
  one take, or several microphones of one, needs an input for each
- The interface of Apple allows it, but nobody had seen a host that gives a music effect
  more than one. To build it for no host would have been work for nothing

## Strategy

- Ask the hosts first, with a trial unit that is no part of the shell, and build the
  inputs only if one of them takes them
- The core, `aud_audio_plugin` 1.9.0, already renders sixteen inputs and tells the editor
  which are on. The unit adds the buses, their names and the switches of the host
- A unit with one input or none stays what it was

## The trial unit

- "Aud Input Trial" is a music effect with sixteen stereo inputs. It sends a note per
  second and writes down which inputs the host enables, what arrives at each of them, and
  how many frames after the note
- It lives in one extension with the trial unit for MIDI outputs. The build takes a list
  of units now, each with its own name and code
- Both show their switches and their log in their view, and write the log into a file
  that a computer can fetch from a device

## What the hosts do

| | Loopy Pro 2.2 on an iPad | Logic Pro 13.0.1 on a Mac |
| --- | --- | --- |
| Inputs on offer | all sixteen, as "Bus 1" to "Bus 16" | one source for the whole unit |
| `enabled` | the first always, the others with their route | the first, always |
| An instrument the unit plays | comes back at the chosen input | comes back at the first input |
| How late | 193 or 321 frames in turn, with blocks of 256 | 128 frames, with blocks of 128 |
| After saving and opening | the routes are there | the route is there |

- In both the way back takes one block. In Loopy Pro the sound starts with the next
  block, wherever in its block the note was, so the distance changes with the note. In
  Logic Pro every note of the trial lay at the start of a block, so this is not settled

## The inputs of the unit

- `"inputs"` in `plugin.json` goes up to 16. The unit is listed as a music effect with
  all of them, and as an instrument without any, because hosts give an instrument no
  audio
- Input n is the input bus n - 1 of the graph. The first is pulled for every block, as
  before, the others while the host has them enabled. Each has buffers of its own; the
  rest is silence
- The host may be another process. Its switches arrive there through key-value observing
  all the same, while an error of a pull gets lost: what the host refuses arrives as
  silence
- The editor finds `audioInputs` and `audioInputsOn` in its welcome and hears with
  `AudShellAudioInputs` what the host switched. An editor of version 6 hears nothing of it

## Result

- `node scripts/host.js --inputs` checks it out of process: each input arrives at its bus
  with a level only this bus has, inputs are switched while the unit renders, and a
  project saved with one input plays with it as the first of sixteen
- `auval` passes for the instrument and the music effect, with one input and with sixteen;
  the extension links for iOS
- Sixteen inputs take 0.6 MB more per instance than one, at 4,096 frames

## Dependency updates

- `aud_audio_plugin` 1.9.0: up to sixteen inputs in the configuration and in a render
  call, version 7 of the shell protocol
- `aud_audio_graph` 1.8.0: a document may name fewer inputs than the graph has

## Open Points

- The shell with sixteen inputs has not been looked at in a host, only the trial unit
- Loopy Pro does not show the names of the inputs
