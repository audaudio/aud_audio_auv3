<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Nothing is left of a closed view

## Motivation

- The host closes the view of a unit whenever it likes, and the Dart code of the
  editor does not learn of it. What the editor had added to the graph for
  itself, e.g. a recorder, stayed there and in the state of the unit

## Strategy

- `aud_audio_plugin` 1.3 removes the temporary nodes of an editor when its
  session ends. The unit ends the session with the view already, so it needs
  nothing from the editor

## Implementation

- An edit of temporary nodes changes neither `fullState` nor
  `fullStateForDocument`, and hosts that observe them hear nothing. `latency`
  and `tailTime` are told if they change
- Every edit takes the same way to the main thread as before, and those that
  come until then are told once

## Result

- The editor of the example leaves a temporary node when the test host closes
  its window. The state does not have it, and the editor of the next view does
  not find it, while the nodes it added to the sound are there

## Open Points

- Checked on macOS only; iOS runs the same code
