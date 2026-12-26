// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:convert';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph.dart';

// #############################################################################
/// The settings a host restores to make the editor change the graph by itself:
/// a click would need the permission to control the Mac. The test host
/// (test/host/aud_auv3_host.swift, --graph) does it and reads the answer from
/// the settings the editor leaves in the state.
const String graphCheckSettings = 'aud-graph-check';

/// Adds a voice to the graph of the unit, changes it many times and plays timed
/// notes, then leaves what it saw as the settings of the editor.
Future<void> runGraphCheck(
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send,
) async {
  final seen = <String, Object?>{};
  try {
    await _change(messages, send, seen);
  } on Object catch (error) {
    seen['error'] = '$error';
  }
  send(AudShellSettings(jsonEncode({...seen, 'done': true})));
}

Future<void> _change(
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send,
  Map<String, Object?> seen,
) async {
  final graph = await AudRemoteGraph.open(AudShellGraph.link(messages, send));
  graph.errors.listen((error) => seen['error'] = '$error');
  Future<AudShellTransport> transport() async =>
      await messages.firstWhere((message) => message is AudShellTransport)
          as AudShellTransport;
  seen['tempo'] = (await transport()).tempo;

  // The voice plays the notes of the host an octave higher.
  final out = graph.nodeNamed('out')!;
  final map = graph.createNode(
    AudNoteMap.typeId,
    name: 'map',
    preset: const AudNodePreset(
      typeId: AudNoteMap.typeId,
      params: {AudNoteMap.shift: 12},
    ),
  );
  final voice = graph.createNode('aud.graph.oscillator', name: 'voice');
  final watch = Stopwatch()..start();
  await graph.adopted(
    graph.transaction((tx) {
      tx
        ..connect(voice, out, toBus: 1)
        ..connectEvents(graph.io, map)
        ..connectEvents(map, voice);
    }),
  );
  seen['adoptedMs'] = watch.elapsedMicroseconds / 1000;

  for (var i = 0; i < 100; i++) {
    final extra = graph.createNode(AudPan.typeId, name: 'extra');
    graph.transaction((tx) {
      tx
        ..connect(voice, extra)
        ..connect(extra, out, toBus: 2);
    });
    await graph.adopted(graph.transaction((tx) => tx.remove(extra)));
  }
  graph.setParam(out, 'master', 0.25);

  // One note for the graph and the host, then one for the host only.
  final at = (await transport()).samplePosition + 24000;
  void midi(List<int> bytes, int offset, {bool hostOnly = false}) =>
      send(AudShellMidi(bytes, at: at + offset, hostOnly: hostOnly));
  midi([0x90, 64, 100], 0);
  midi([0x80, 64, 0], 4800);
  midi([0x90, 65, 100], 9600, hostOnly: true);
  midi([0x80, 65, 0], 14400, hostOnly: true);
  seen['nodes'] = [for (final node in graph.nodes) node.name];
  // The answer comes behind everything that was sent.
  await graph.adopted(graph.transaction((tx) {}));
}
