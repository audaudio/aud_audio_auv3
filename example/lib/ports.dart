// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:flutter/widgets.dart';

import 'box.dart';

// #############################################################################
/// Plays a note per beat at every further MIDI output of a unit, each output
/// another key, so that a host shows which of them it passes on.
///
/// The notes are sent ahead by the clock of the unit and leave on the beat.
class PortPlayer {
  /// Plays at [outputs] outputs through [send].
  PortPlayer({required this.outputs, required this.send});

  /// The number of outputs behind "MIDI Out".
  final int outputs;

  /// Sends a message to the unit.
  final void Function(AudShellMessage message) send;

  /// Whether it plays; notes that were sent ahead still sound.
  bool isOn = false;

  // The beat that is played next.
  int? _next;

  /// The key of the output [port], from C1 on.
  static int keyOf(int port) => 35 + port;

  /// Sends what is due within the next half second. The transport comes ten
  /// times a second.
  void follow(AudShellTransport transport) {
    final beatsPerSecond = transport.tempo / 60;
    // What is sent for a time that is over would be late.
    final soonest = (transport.beat + 0.1 * beatsPerSecond).ceil();
    final until = transport.beat + 0.5 * beatsPerSecond;
    if (!isOn) {
      _next = null;
      return;
    }
    // The song may have jumped.
    final next = _next;
    var beat = next == null || next < soonest || next > until + 1
        ? soonest
        : next;
    for (; beat < until; beat++) {
      final framesPerBeat = transport.sampleRate / beatsPerSecond;
      final at =
          transport.samplePosition +
          ((beat - transport.beat) * framesPerBeat).round();
      for (var port = 1; port <= outputs; port++) {
        final key = keyOf(port);
        send(AudShellMidi([0x90, key, 100], at: at, port: port));
        send(
          AudShellMidi([0x80, key, 0], at: at + framesPerBeat ~/ 2, port: port),
        );
      }
    }
    _next = beat;
  }
}

// #############################################################################
/// Two buttons for the MIDI ports of a unit, one that plays at all outputs and
/// one that gives them other names, and a line with what arrived at the second
/// input.
class PortButtons extends StatefulWidget {
  /// Creates the buttons.
  const PortButtons({
    super.key,
    required this.outputs,
    required this.messages,
    required this.send,
  });

  /// The number of outputs behind "MIDI Out".
  final int outputs;

  /// The messages of the unit.
  final Stream<AudShellMessage> messages;

  /// Sends a message to the unit.
  final void Function(AudShellMessage message) send;

  @override
  State<PortButtons> createState() => _PortButtonsState();
}

class _PortButtonsState extends State<PortButtons> {
  static const _names = ['Voice', 'Pad', 'Port'];

  late final _player = PortPlayer(outputs: widget.outputs, send: widget.send);
  late final StreamSubscription<AudShellMessage> _subscription;
  int _nextName = 0;
  int _remote = 0;
  String _last = '';

  @override
  void initState() {
    super.initState();
    _subscription = widget.messages.listen(_receive);
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  void _receive(AudShellMessage message) {
    if (message is AudShellTransport) _player.follow(message);
    if (message is AudShellRemoteMidi && message.events.isNotEmpty) {
      setState(() {
        _remote += message.events.length;
        _last = message.events.last.bytes.join(' ');
      });
    }
  }

  void _rename() {
    final name = _names[_nextName];
    setState(() => _nextName = (_nextName + 1) % _names.length);
    widget.send(
      AudShellPortNames([
        // A host may sort the names.
        for (var port = 1; port <= widget.outputs; port++)
          '$name ${'$port'.padLeft(2, '0')}',
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('${widget.outputs} MIDI outputs behind "MIDI Out"'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          GestureDetector(
            onTap: () => setState(() => _player.isOn = !_player.isOn),
            child: Box(label: 'Play at all outputs', highlighted: _player.isOn),
          ),
          GestureDetector(
            onTap: _rename,
            child: Box(label: 'Name them "${_names[_nextName]} 01", ...'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        _remote == 0
            ? 'Nothing at the second input yet'
            : 'At the second input: $_remote, the last one $_last',
      ),
    ],
  );
}
