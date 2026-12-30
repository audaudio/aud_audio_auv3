<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# A unit that asks hosts about MIDI outputs

## Motivation

- A unit of the shell has one MIDI output, "MIDI Out". An Audio Unit may name many,
  but what hosts do with them is written nowhere: whether they list each as the
  input of a track, follow a new name, and send to a second cable
- Building the outputs before somebody has looked would be building on a guess

## Strategy

- A small unit of its own, no part of the shell, which offers what the shell might
  and writes down every question of the host
- It goes the way of the shell: the same static library per platform, the same
  extension of the example app, the same registration

## The trial unit

- `test/trial/aud_auv3_port_trial.mm`: an instrument with "MIDI Out" and 64 outputs,
  two virtual MIDI cables in, a tail of a day or none
- Its switches are parameters: other names, a note per beat at every output,
  controllers, the tail. A host keeps them with its project
- New names are told through key-value observing of `MIDIOutputNames`
- The log goes to the unified log: every question for names, cables and the tail, the
  cable of every event, the blocks per second

## How to look

- `node scripts/host.js --trial --sign "<identity>"` builds it into a copy of the
  example app, registers it and checks it: the names, a note at each output, new
  names, an event at each cable
- `node scripts/build-plugin.js --trial --platform ios` puts it in the place of the
  shell for the example on a device

## Open Points

- No host has been looked at yet. The shell gets its outputs when one lists them
- `midiPorts`, `remoteInput` and `editorLifetime` of `plugin.json` mean nothing to
  the unit so far; its welcome names none of them
