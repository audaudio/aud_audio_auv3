<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Add and remove voices in the example

## Motivation

- An editor can change the graph of its unit while the host plays. The example
  showed that only to a test host: its editor changed the graph by itself when
  the restored settings asked for it.
- What happens in a real host - a project that is saved and opened, an undo, an
  extension that runs out of memory on an iPad - needs something a person can
  press.

## Strategy

- Two buttons in the editor of the example: add a voice, remove a voice.
- Let the graph itself remember the voices, so that a project that is opened
  again shows the right number.
- Make each voice take real memory. An oscillator needs next to none, and a
  graph of oscillators never comes near the limit of an extension.

## A voice

- An oscillator behind a map that shifts the notes of the host by an interval,
  so that every voice is heard as one of its own.
- A delay of a minute hangs beside it, connected to nothing: 23 MB nobody hears.
- The nodes carry names with a number. The editor counts the names instead of
  keeping a number that an undo of the host would make wrong.
- All voices together are as loud as one.

## When the unit refuses

- The unit keeps a reserve of memory on iOS and refuses a node that would touch
  it. The whole change is taken back, and the graph plays on as it was.
- The editor shows the reason the unit gave, until the next change.

## The editor

- It scrolls now: a host may show it in a lower view than it needs.
- The buttons and the keys share one box, in a file of its own.

## Proof

- `flutter test` adds seven voices and removes them again on a graph of its own;
  the connections are as before. A graph without memory shows its reason.
- `host.js` runs the same code in the signed unit, out of process: two voices
  come and go while the host renders.

## Open Points

- No unit ran out of memory for real yet; that needs an iPad.
- Nobody has pressed the buttons in Logic Pro or GarageBand yet.
