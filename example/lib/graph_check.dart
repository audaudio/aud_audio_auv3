// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph.dart';

import 'voices.dart';

// #############################################################################
/// The settings a host restores to make the editor change the graph by itself:
/// a click would need the permission to control the Mac. The test host
/// (test/host/aud_auv3_host.swift, --graph) does it and reads the answer from
/// the settings the editor leaves in the state. An app group may follow.
const String graphCheckSettings = 'aud-graph-check:';

/// The settings that make the editor leave the nodes it finds, to see what an
/// editor before it has left.
const String nodesCheckSettings = 'aud-nodes-check';

const String _sharedArgument = '--aud-shared-check=';
const String _sharedFile = 'shared-check.txt';

String _sharedPath(String appGroup) {
  final folder = AudSharedFolder.path(
    appGroup: appGroup,
    vendor: 'audaudio',
    name: 'Aud Example',
  );
  if (folder == null) throw StateError('No container of $appGroup');
  Directory(folder).createSync(recursive: true);
  return '$folder/$_sharedFile';
}

/// Leaves a file for the unit in the shared folder when the app was started
/// with the argument of the test host; false without it.
bool leaveSharedFile(List<String> arguments) {
  for (final argument in arguments) {
    if (!argument.startsWith(_sharedArgument)) continue;
    final group = argument.substring(_sharedArgument.length);
    File(_sharedPath(group)).writeAsStringSync('from the app');
    return true;
  }
  return false;
}

/// Adds a voice to the graph of the unit, changes it many times and plays timed
/// notes, then leaves what it saw as the settings of the editor.
Future<void> runGraphCheck(
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send, {
  String appGroup = '',
}) async {
  final seen = <String, Object?>{};
  try {
    if (appGroup.isNotEmpty) {
      seen['shared'] = File(_sharedPath(appGroup)).readAsStringSync();
      // The unit finds the file as well: it takes no asset that is missing.
      send(
        const AudShellGraph({
          'kind': 'edit',
          'id': -1,
          'edits': [
            {'op': 'asset', 'id': 'shared', 'path': 'shared:$_sharedFile'},
          ],
        }),
      );
    }
    await _change(messages, send, seen);
  } on Object catch (error) {
    seen['error'] = '$error';
  }
  send(AudShellSettings(jsonEncode({...seen, 'done': true})));
}

/// Leaves the names of the nodes of the unit as the settings of the editor.
Future<void> runNodesCheck(
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send,
) async {
  final graph = await AudRemoteGraph.open(AudShellGraph.link(messages, send));
  final nodes = [for (final node in graph.nodes) node.name];
  send(AudShellSettings(jsonEncode({'nodes': nodes, 'done': true})));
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

  // What the buttons of the editor do: two voices come and go.
  final voices = Voices(graph);
  await voices.add();
  await voices.add();
  seen['voices'] = voices.count;
  await voices.remove();
  await voices.remove();
  if (voices.count != 0) throw StateError('${voices.count} voices are left');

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

  // A node the editor needs for itself: it goes with its view and is in no state.
  final tap = graph.createNode(
    AudTap.typeId,
    name: 'only-tried',
    isTemporary: true,
  );
  // The answer comes behind everything that was sent.
  await graph.adopted(graph.transaction((tx) => tx.connect(voice, tap)));
  seen['nodes'] = [for (final node in graph.nodes) node.name];
}
