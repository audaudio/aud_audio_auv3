// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:math';

import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph.dart';
import 'package:flutter/widgets.dart';

import 'box.dart';

// #############################################################################
/// The voices an editor adds to the graph of its unit and removes again. Each
/// plays the notes of the host at an interval of its own and takes as much
/// memory as a minute of samples does, so that a graph that grows reaches the
/// limit of an extension on iOS after a few dozen of them.
class Voices {
  /// Finds the voices in [graph], whose mixer is named `out`; those of a
  /// project that was opened again count too.
  const Voices(this.graph);

  /// The graph of the unit.
  final AudGraphClient graph;

  /// The frames of the delay line of each voice, which nobody hears: 23 MB in
  /// stereo.
  static const int memoryFrames = 60 * 48000;

  /// How many voices the graph has.
  int get count => _numbers.length;

  /// Adds a voice; completes once it sounds. Throws an [AudGraphException] with
  /// the reason when the unit refuses it, e.g. for want of memory; the graph
  /// plays on as it was.
  Future<void> add() async {
    final number = _numbers.fold(0, max) + 1;
    final map = graph.createNode(
      AudNoteMap.typeId,
      name: 'voice${number}_map',
      preset: AudNodePreset(
        typeId: AudNoteMap.typeId,
        params: {
          AudNoteMap.shift: _intervals[(number - 1) % _intervals.length],
        },
      ),
    );
    final voice = graph.createNode(
      AUD_GRAPH_OSCILLATOR_TYPE_ID,
      name: 'voice$number',
      preset: const AudNodePreset(
        typeId: AUD_GRAPH_OSCILLATOR_TYPE_ID,
        params: {'amplitude': 0.25},
      ),
    );
    graph.createNode(
      AUD_GRAPH_FEEDBACK_TYPE_ID,
      name: 'voice${number}_memory',
      inputChannels: const [2],
      outputChannels: const [2],
      delayFrames: memoryFrames,
    );
    final revision = graph.transaction(
      (tx) => tx
        ..connect(voice, _out, toBus: _bus)
        ..connectEvents(graph.io, map)
        ..connectEvents(map, voice),
    );
    await graph.adopted(revision);
    _balance();
  }

  /// Removes the voice that was added last; does nothing without one.
  Future<void> remove() async {
    if (count == 0) return;
    final number = _numbers.reduce(max);
    final revision = graph.transaction((tx) {
      for (final part in const ['', '_map', '_memory']) {
        final node = graph.nodeNamed('voice$number$part');
        if (node != null) tx.remove(node);
      }
    });
    await graph.adopted(revision);
    _balance();
  }

  // ######################
  // Private
  // ######################

  // The input of the mixer the voices share.
  static const int _bus = 1;

  // The semitones from the note of the host to that of each voice.
  static const List<double> _intervals = [12, 7, 19, 24, 16, -12];

  static final RegExp _name = RegExp(r'^voice(\d+)$');

  AudNode get _out => graph.nodeNamed('out')!;

  List<int> get _numbers => [
    for (final node in graph.nodes)
      if (_name.firstMatch(node.name) case final match?)
        int.parse(match.group(1)!),
  ];

  // Many voices are as loud as one.
  void _balance() => graph.setParam(_out, 'gain$_bus', 1 / max(1, count));
}

// #############################################################################
/// Two buttons that add a voice to [graph] and remove it, the number of voices
/// and what the unit said when it refused one.
class VoiceButtons extends StatefulWidget {
  /// Creates the buttons.
  const VoiceButtons({super.key, required this.graph});

  /// The graph of the unit.
  final AudGraphClient graph;

  @override
  State<VoiceButtons> createState() => _VoiceButtonsState();
}

class _VoiceButtonsState extends State<VoiceButtons> {
  bool _busy = false;
  String? _error;

  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
    } on AudGraphException catch (error) {
      _error = error.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final voices = Voices(widget.graph);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Added voices: ${voices.count}'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            GestureDetector(
              onTap: () => unawaited(_change(voices.add)),
              child: const Box(label: 'Add a voice'),
            ),
            GestureDetector(
              onTap: () => unawaited(_change(voices.remove)),
              child: const Box(label: 'Remove a voice'),
            ),
          ],
        ),
        if (_error case final error?) ...[
          const SizedBox(height: 8),
          Text('Refused: $error'),
        ],
      ],
    );
  }
}
