// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// The port buttons without a unit; scripts/host.js --ports checks the outputs
// and the second input in the unit:
//
//   flutter test

import 'dart:async';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:aud_audio_auv3_example/ports.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // At 120 beats per minute a beat takes 24000 frames.
  AudShellTransport transport(double beat, {double tempo = 120}) =>
      AudShellTransport(
        tempo: tempo,
        beat: beat,
        plays: true,
        samplePosition: 100000 + (beat * 24000).round(),
        sampleRate: 48000,
        timeNs: 0,
      );

  group('PortPlayer', () {
    late List<AudShellMidi> sent;
    late PortPlayer player;

    setUp(() {
      sent = [];
      player = PortPlayer(
        outputs: 3,
        send: (message) => sent.add(message as AudShellMidi),
      );
    });

    test('plays nothing while it is off', () {
      player.follow(transport(0.5));
      expect(sent, isEmpty);
    });

    test('plays each beat once at every output, on the beat', () {
      player.isOn = true;
      for (var i = 0; i < 20; i++) {
        player.follow(transport(0.5 + i * 0.2));
      }
      final begins = sent.where((message) => message.bytes.first == 0x90);
      for (final port in [1, 2, 3]) {
        final times = [
          for (final message in begins.where((m) => m.port == port)) message.at,
        ];
        expect(times, [
          for (var beat = 1; beat <= 5; beat++) 100000 + beat * 24000,
        ]);
      }
      expect(
        begins.where((message) => message.port == 2).first.bytes[1],
        PortPlayer.keyOf(2),
      );
    });

    test('ends each note half a beat later at its output', () {
      player.isOn = true;
      player.follow(transport(0.5));
      final [on, off] = sent.where((message) => message.port == 3).toList();
      expect(off.bytes, [0x80, on.bytes[1], 0]);
      expect(off.at, on.at! + 12000);
    });

    test('goes on behind a jump of the song', () {
      player.isOn = true;
      player.follow(transport(8.5));
      sent.clear();
      player.follow(transport(0.5));
      expect(sent.first.at, 100000 + 24000);
    });
  });

  testWidgets('PortButtons name the outputs and show the second input', (
    tester,
  ) async {
    final messages = StreamController<AudShellMessage>.broadcast();
    addTearDown(messages.close);
    final sent = <AudShellMessage>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PortButtons(
          outputs: 2,
          messages: messages.stream,
          send: sent.add,
        ),
      ),
    );
    expect(find.text('Nothing at the second input yet'), findsOneWidget);

    await tester.tap(find.text('Name them "Voice 01", ...'));
    await tester.pump();
    expect((sent.single as AudShellPortNames).names, ['Voice 01', 'Voice 02']);
    expect(find.text('Name them "Pad 01", ...'), findsOneWidget);

    sent.clear();
    messages.add(transport(0.5));
    await tester.pump();
    expect(sent, isEmpty);
    await tester.tap(find.text('Play at all outputs'));
    messages.add(transport(0.5));
    await tester.pump();
    expect(sent.whereType<AudShellMidi>().map((message) => message.port), [
      1, 1, 2, 2, //
    ]);

    messages.add(
      const AudShellRemoteMidi([
        AudShellRemoteEvent([0x90, 60, 100], 5),
      ]),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.text('At the second input: 1, the last one 144 60 100'),
      findsOneWidget,
    );
  });
}
