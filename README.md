# aud_audio_auv3

English | [Deutsch](README.de.md)

Audio Unit v3 extension of the Audanika Audio Engine over its headless
host.

The AUv3 shell (ticket 64, step S20) on macOS and iOS: an app configures it
with a `plugin.json`, a graph document and its presets and gets an Audio
Unit extension with the app's sound and the app's own Flutter UI as its
editor. Part of the Audanika Audio Engine; planned in
[aud_audio_pm](https://github.com/audaudio/aud_audio_pm).

## Motivation

An app that plays its sound through the engine wants that sound in an
Audio Unit host such as Logic Pro, GarageBand or Loopy Pro too, without
writing the extension itself. This package is the AUv3 format of the
engine: the format-agnostic core - the engine over the headless host, the
configuration, presets, state, MIDI events, transport and the shell
protocol - comes from `aud_audio_plugin`; this package adds the
`AUAudioUnit`, the editor inside the extension and the build of the
static library an app's extension target links.

## Installation

The package is not published to pub.dev; add it as a git dependency:

```yaml
dependencies:
  aud_audio_auv3:
    git:
      url: git@github.com:audaudio/aud_audio_auv3.git
      tag_pattern: "{{version}}"
    version: ^0.2.1
```

## Usage

The editor runs inside the extension: the view controller starts it at a
Dart entry point with the instance of its unit, and the editor talks to
the unit through `AudAuv3Shell` with `dart:ffi`, in the shell protocol of
`aud_audio_plugin`. From `example/lib/main.dart`:

```dart
/// The editor inside the extension: the view controller starts it with
/// the instance of its unit, it talks to the unit with dart:ffi
/// ([AudAuv3Shell]).
@pragma('vm:entry-point')
void auv3EditorMain(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  final instance = AudAuv3Shell.instanceOf(arguments);
  if (instance == null) {
    runApp(const _Page(child: Text('No unit')));
    return;
  }
  runApp(_Editor(shell: AudAuv3Shell.connect(instance)));
}
```

The editor changes the graph of its unit with the calls an app uses on its own
graph (`example/lib/graph_check.dart`):

```dart
final messages = shell.messages.asBroadcastStream();
final graph = await AudRemoteGraph.open(
  AudShellGraph.link(messages, shell.send),
);
```

A node it needs only for itself is created with `isTemporary: true`: it is not in
`fullState`, the host does not hear of it, and it goes when the view closes, which
the Dart code of the editor does not notice.

A unit whose `plugin.json` asks for them has further MIDI outputs behind "MIDI Out"
and a second MIDI input. The editor asks its welcome for both, names the outputs,
plays at one of them by its number, and hears the second input with the sample
position of each message:

```dart
if (welcome.midiPorts > 0) {
  shell.send(AudShellPortNames(names)); // one for each output
  shell.send(AudShellMidi([0x90, 60, 100], at: position, port: 33));
}
if (message is AudShellRemoteMidi) {
  for (final event in message.events) {
    // event.bytes arrived at the sample position event.at
  }
}
```

As a music effect a unit has the audio inputs its `plugin.json` asks for, up to sixteen.
The editor connects them like any input of its graph, and hears which of them the host
has enabled:

```dart
if (welcome.audioInputs >= 3) {
  // Input 3 is the input bus 2 of the graph.
  graph.transaction((tx) => tx.connect(graph.io, node, fromBus: 2));
}
if (message is AudShellAudioInputs) {
  // message.on: the inputs the host has enabled, from 1
}
```

The example (`example/`) is the unit "Aud Example" of the graph's own nodes, its
container app for macOS and iOS and an editor with its presets and four keys.
Two buttons add a voice to the graph of the unit and remove it
(`example/lib/voices.dart`); each voice takes 23 MB, so that on iOS the unit
refuses one sooner or later, and the editor shows its reason. The unit is built
from the example's `plugin.json`, then the container app is built and installed
with Xcode:

```bash
node scripts/build-plugin.js --config example/plugin/plugin.json --platform ios
```

The project names no team, so build `example/ios` under your own, e.g.
`xcodebuild … DEVELOPMENT_TEAM=<team>`; its App ID needs the Inter-App
Audio capability. The unit then plays in an Audio Unit host.

With `example/plugin/plugin-ports.json` in place of `plugin.json` the same app holds
"Aud Example Ports", with 64 MIDI outputs and a second input. Its editor has two more
buttons (`example/lib/ports.dart`): one plays a note per beat at every output, each
another key, the other gives the outputs new names.

## Limitations

- macOS (arm64) and iOS, the simulator included; no other platform
- The extension's target holds no code of its own: the unit, the editor
  and the build come from this package, the sound and the UI from the app
- Flutter (BSD-3-Clause) travels in the extension; `flutter build` writes
  its notices and those of every Dart package into
  `App.framework/flutter_assets/NOTICES.Z`

- Hosts give audio to a music effect only: with `inputs` in `plugin.json`, up to
  16, the unit is listed twice, as an instrument (`aumu`) without an input, and as
  a music effect (`aumf`) with all of them
- The first input is heard always, the others while the host has them enabled. Hosts
  enable the first one whether anything is routed there or not, so only its level tells
- What a host does with the inputs is up to it. Loopy Pro 2.2 offers all 16, as "Bus 1"
  to "Bus 16" instead of their names, and enables one with its route. Logic Pro 13.0
  offers one source, "Side Chain", which arrives at the first input
- An instrument the unit plays comes back at an input one block of the host later. In
  Loopy Pro it starts with that block, wherever in its own block the note was: a note at
  the start of a block comes back after exactly one, others up to a block earlier
- A project with the graph of a unit with several inputs plays in a unit before 1.3.0
  with the graph of that one; the saved one stays in the project
- The editor ends with its view; `editorLifetime` of `plugin.json` is passed over. So
  the further MIDI outputs send while the view is open, and nobody hears the second
  input without it
- What a host does with the MIDI outputs is up to it. Logic Pro 13.0 mixes them all,
  Loopy Pro 2.2 lists 64 by name and tells 32 apart. Neither offers the second input
- An Audio Unit cannot tell the host the name of its second input
- 64 outputs and a second input take 2.3 MB of memory per instance

## Documentation

- [doc/plugin-bundle.md](doc/plugin-bundle.md): what an app hands the
  package to build an Audio Unit of its own - the `plugin.json`, the
  graph document, the presets and the extension target
- The guides in [doc/guides](doc/guides) and the blog posts in
  [doc/blog](doc/blog)
- The changes per version in [CHANGELOG.md](CHANGELOG.md)

## How it works

- The unit (`src/aud_auv3_audio_unit.h`): an `AUAudioUnit` over the
  engine of `aud_audio_plugin` - parameters, factory presets, `fullState`
  with the editor's settings, whose change notifies the host, the host's
  MIDI and transport, offline rendering, the editor's notes as the MIDI
  output "MIDI Out", and a render meter in the system log every 2 s. A further MIDI
  output is a virtual cable, by its number; `MIDIOutputNames` tells new names through
  key-value observing, also when a state brought them. What arrives at cable 1 is the
  second input. What a block sends beyond the MIDI buffer of the host leaves with the
  next one. Once an
  editor changed the graph, `fullState` holds its document, which units before
  1.1.0 refuse.
- The editor (`src/aud_auv3_view_controller.mm`,
  `src/aud_auv3_editor_bridge.h`): Flutter inside the extension, which
  talks to the unit with `dart:ffi` (`src/aud_auv3_editor_api.h`) in the
  shell protocol of `aud_audio_plugin`.
- The build (`scripts/build-plugin.js`): a static library per platform
  (macOS arm64, iOS, the simulator), the extension's `Info.plist` and an
  xcconfig for an app's extension target, which holds no code of its own.
- Dart (`lib/`): `AudAuv3Shell`, the editor's end of the protocol.
- The trial units (`test/trial`): no part of the shell, but two units in one extension
  that write down what a host does. "Aud Port Trial" is an instrument with 64 named
  MIDI outputs and two virtual MIDI cables. "Aud Input Trial" is a music effect with
  sixteen stereo inputs, which shows which of them a host switches on, what it delivers
  there, and how many frames after a note the instrument it plays comes back. Their
  view has their switches and the log, which also goes to the unified log under
  `com.example.audAudioAuv3Trial` and into `trial.log` in the documents of the
  extension. `host.js --trial` builds and registers them.

## Status

Before 1.0 - the API may change between minor versions.

## Contributing

Tickets run through the `gg` workflow: see the
[Develop Guide](doc/guides/develop-guide.md) and the
[Review Guide](doc/guides/for-ai/ai-review-guide.md). Build and test:

```bash
dart pub get
node scripts/test-native.js
dart test
node scripts/host.js --sign "<identity>" --validate \
  --app-group <team>.com.example.audAudioAuv3Example
```

`test-native.js` runs the native unit tests of `test/native`. `host.js`
builds the example's container app with its extension for macOS, registers
it and runs the test host `test/host/aud_auv3_host.swift`, which loads the
unit out of process as Logic Pro does: presets, rendering, state, two
instances, realtime blocks, the MIDI output, the editor, a graph the editor
changes and the audio input; `--validate` runs `auval` too, for both types,
`--play <seconds>` plays live in the realtime mode. `--app-group` checks that
app, editor and unit read one file at `shared:`; the group starts with the team
of the identity. The extension does not start with an ad hoc signature.
`host.js --inputs --sign "<identity>" --validate` takes the unit of `test/host/inputs`
and checks that each of 16 inputs arrives at its bus of the graph, that one the host
disables is silent, and that the editor hears of it.
`host.js --ports --sign "<identity>" --validate` does the same with "Aud Example
Ports" and checks the outputs, their names, the state and the second input, once in
MIDI bytes and once in MIDI event lists. `host.js --trial --sign "<identity>"` takes
the trial units instead of the shell. For a device, build the example for iOS after
`build-plugin.js --trial --platform ios`.

## License

MIT - see [LICENSE](LICENSE).
