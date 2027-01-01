// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:io';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:aud_audio_graph/aud_audio_graph.dart';
import 'package:flutter/widgets.dart';

import 'box.dart';
import 'graph_check.dart';
import 'input_check.dart';
import 'port_check.dart';
import 'ports.dart';
import 'voices.dart';

// #############################################################################
/// The container app of the example AUv3 (ticket 64): the app only carries
/// the extension, which the system registers with it; the unit plays in a
/// host such as Logic Pro, GarageBand or Loopy Pro.
void main(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  if (leaveSharedFile(arguments)) exit(0);
  runApp(
    const _Page(
      child: Text(
        'aud_audio_auv3 example\n\n'
        'This app carries the AUv3 "Aud Example". Open it in an Audio Unit '
        'host, e.g. Logic Pro, GarageBand or Loopy Pro.',
      ),
    ),
  );
}

// #############################################################################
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

// #############################################################################
class _Page extends StatelessWidget {
  const _Page({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFF14325A),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: DefaultTextStyle(
          style: const TextStyle(fontSize: 16, color: Color(0xFFFFFFFF)),
          child: child,
        ),
      ),
    ),
  );
}

// #############################################################################
/// The presets of the unit to choose from, four keys that play C, E, G and C on
/// MIDI channel 1, and two buttons that add a voice to the graph of the unit and
/// remove it. A unit with MIDI ports gets [PortButtons] as well.
class _Editor extends StatefulWidget {
  const _Editor({required this.shell});

  final AudAuv3Shell shell;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  List<AudShellPresetInfo> _presets = const [];
  int _preset = -1;
  late final Stream<AudShellMessage> _messages;
  AudRemoteGraph? _graph;
  AudShellWelcome? _ports;

  @override
  void initState() {
    super.initState();
    _messages = widget.shell.messages.asBroadcastStream()..listen(_receive);
    widget.shell.send(AudShellHello(token: '', instance: 0, pid: pid));
  }

  @override
  void dispose() {
    unawaited(_graph?.close());
    widget.shell.close();
    super.dispose();
  }

  void _receive(AudShellMessage message) {
    switch (message) {
      case AudShellWelcome():
        setState(() {
          _presets = message.presets;
          _preset = message.preset;
          _ports = message.midiPorts > 0 ? message : null;
        });
        if (message.version < AudShellGraph.sinceVersion) return;
        if (message.settings.startsWith(graphCheckSettings)) {
          unawaited(
            runGraphCheck(
              _messages,
              widget.shell.send,
              appGroup: message.settings.substring(graphCheckSettings.length),
            ),
          );
        } else if (message.settings == nodesCheckSettings) {
          unawaited(runNodesCheck(_messages, widget.shell.send));
        } else if (message.settings == portCheckSettings) {
          unawaited(runPortCheck(message, _messages, widget.shell.send));
        } else if (message.settings == inputCheckSettings) {
          unawaited(runInputCheck(message, _messages, widget.shell.send));
        } else {
          unawaited(_openGraph());
        }
      case AudShellPreset():
        setState(() => _preset = message.index);
      case AudShellGraph():
        // The host may have changed the graph, e.g. with an undo.
        setState(() {});
      default:
        break;
    }
  }

  Future<void> _openGraph() async {
    if (_graph != null) return;
    final graph = await AudRemoteGraph.open(
      AudShellGraph.link(_messages, widget.shell.send),
    );
    if (!mounted) return graph.close();
    setState(() => _graph = graph);
  }

  void _key(int pitch, {required bool down}) {
    widget.shell.send(
      AudShellMidi([down ? 0x90 : 0x80, pitch, down ? 100 : 0]),
    );
  }

  @override
  Widget build(BuildContext context) => _Page(
    // A host may show the editor in a lower view than it needs.
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Aud Example', style: TextStyle(fontSize: 22)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _presets.length; ++i)
                GestureDetector(
                  onTap: () => widget.shell.send(AudShellSelectPreset(i)),
                  child: Box(
                    label: _presets[i].name,
                    highlighted: i == _preset,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              for (final pitch in const [60, 64, 67, 72])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Listener(
                    onPointerDown: (_) => _key(pitch, down: true),
                    onPointerUp: (_) => _key(pitch, down: false),
                    onPointerCancel: (_) => _key(pitch, down: false),
                    child: Box(label: '$pitch', tall: true),
                  ),
                ),
            ],
          ),
          if (_graph case final graph?) ...[
            const SizedBox(height: 24),
            VoiceButtons(graph: graph),
          ],
          if (_ports case final ports?) ...[
            const SizedBox(height: 24),
            PortButtons(
              outputs: ports.midiPorts,
              messages: _messages,
              send: widget.shell.send,
            ),
          ],
        ],
      ),
    ),
  );
}
