// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:convert';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';

// #############################################################################
/// The settings a host restores to make the editor use the MIDI ports of its
/// unit by itself. The test host (test/host/aud_auv3_host.swift, --ports) does
/// it, listens to what leaves the outputs and reads what the editor saw from the
/// settings it leaves in the state.
const String portCheckSettings = 'aud-port-check';

/// The messages the test host sends to the second input.
const int _remoteMessages = 200;

/// How far behind its message an answer at output 1 leaves.
const int _echoFrames = 9600;

/// The timed controllers each output gets in the check of the room.
const int _roomPerOutput = 100;

/// Names the outputs, plays at them and answers the second input, then leaves
/// what it saw as the settings of the editor.
///
/// It answers every message of the second input twice: at once at output 2,
/// which tells how long the way took, and at output 1 [_echoFrames] behind the
/// frame the message arrived at, which has to leave at exactly that frame.
Future<void> runPortCheck(
  AudShellWelcome welcome,
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send,
) async {
  final seen = <String, Object?>{
    'version': welcome.version,
    'midiPorts': welcome.midiPorts,
    'mergesSources': welcome.mergesSources,
    'hasRemoteInput': welcome.hasRemoteInput,
    'editorStays': welcome.editorStays,
  };
  try {
    await _play(welcome.midiPorts, messages, send, seen);
  } on Object catch (error) {
    seen['error'] = '$error';
  }
  send(AudShellSettings(jsonEncode({...seen, 'done': true})));
}

Future<void> _play(
  int outputs,
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send,
  Map<String, Object?> seen,
) async {
  Future<int> position() async => (await messages.firstWhere(
    (message) => message is AudShellTransport,
  ) as AudShellTransport).samplePosition;
  void midi(List<int> bytes, {int? at, int? port, int? source}) =>
      send(AudShellMidi(bytes, at: at, port: port, source: source));

  var status = const AudShellMidiStatus();
  final arrived = <int>[];
  final hasAllRemote = Completer<void>();
  messages.listen((message) {
    if (message is AudShellMidiStatus) status = message;
    if (message is! AudShellRemoteMidi) return;
    for (final event in message.events) {
      midi(event.bytes, port: 2);
      midi(event.bytes, at: event.at + _echoFrames, port: 1);
      arrived.add(event.at);
    }
    if (arrived.length >= _remoteMessages && !hasAllRemote.isCompleted) {
      hasAllRemote.complete();
    }
  });
  // The counts of the unit come ten times a second.
  Future<void> counted() =>
      Future<void>.delayed(const Duration(milliseconds: 400));

  // The names, then the same once more, which the host must not hear of.
  final names = [
    for (var port = 1; port <= outputs; port++)
      port == 33 ? 'Bässe 🎹' : 'Out $port',
  ];
  send(AudShellPortNames(names));
  send(AudShellPortNames(names));

  // A note, a controller, the pressure and a bend at each output, one frame
  // apart, and the end of each note half a second later.
  final at = await position() + 24000;
  for (var port = 1; port <= outputs; port++) {
    final channel = (port - 1) % 16;
    midi(
      [
        0x90 | channel, 60, 100, //
        0xB0 | channel, 7, 100,
        0xD0 | channel, 50,
        0xE0 | channel, 0, 96,
      ],
      at: at + port,
      port: port,
    );
    midi([0x80 | channel, 60, 0], at: at + 24000 + port, port: port);
  }
  // An output the unit does not have, which is refused and plays nowhere else.
  midi(const [0x90, 99, 100], port: outputs + 1);

  // The host plays at the second input once it heard the last of these.
  await hasAllRemote.future.timeout(const Duration(seconds: 20));
  await counted();
  seen['remoteAt'] = List.of(arrived);
  seen['late'] = status.late;

  // One tone from two sources at the outputs 7, 8 and 9: 7 drops a note on of a
  // tone that sounds, 8 strikes it again, and at 9 the sources are not named.
  // Sent in the reverse order of their times.
  final merge = await position() + 12000;
  send(const AudShellPortRetrigger(7, 0));
  for (final port in const [7, 8, 9]) {
    for (final (bytes, frame, source) in const [
      ([0x82, 61, 5], 300, 63),
      ([0x82, 61, 4], 200, 0),
      ([0x92, 61, 90], 100, 63),
      ([0x92, 61, 100], 0, 0),
    ]) {
      midi(
        bytes,
        at: merge + frame,
        port: port,
        source: port == 9 ? null : source,
      );
    }
  }

  // 100 timed controllers at each output, all of them within two blocks.
  final room = await position() + 72000;
  for (var port = 1; port <= outputs; port++) {
    for (var i = 0; i < _roomPerOutput; i++) {
      midi([0xB0 | (port - 1) % 16, 1, i], at: room + i, port: port);
    }
  }
  while (await position() < room + 4800) {}
  await counted();
  seen['refused'] = status.refused;
  seen['lateAfterRoom'] = status.late;

  // Far more than there is room for, nine seconds ahead.
  final far = await position() + 9 * 48000;
  for (var i = 0; i < 20000; i++) {
    midi([0xB0, 2, i % 128], at: far, port: 1);
  }
  await counted();
  seen['overflowed'] = status.refused;
  seen['remoteLost'] = status.remoteLost;
  seen['arrived'] = arrived.length;

  // Notes that nobody ends but the unit, when the view of the editor goes.
  for (final port in [1, 33, outputs]) {
    midi(const [0x90, 70, 100], port: port);
  }
}
