// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// What the editor writes down of the audio inputs, without a unit;
// scripts/host.js --inputs checks the inputs in the unit:
//
//   flutter test

import 'dart:async';
import 'dart:convert';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';
import 'package:aud_audio_auv3_example/input_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('runInputCheck()', () {
    test('leaves the welcome and each message in their order', () async {
      final messages = StreamController<AudShellMessage>.broadcast();
      final left = <Object?>[];
      final done = runInputCheck(
        const AudShellWelcome(
          instance: 0,
          name: 'Unit',
          params: [],
          width: 0,
          height: 0,
          scale: 1,
          version: 7,
          audioInputs: 16,
          audioInputsOn: [1, 3],
        ),
        messages.stream,
        (message) {
          if (message is AudShellHello) {
            expect(message.version, 6);
            messages
              ..add(
                const AudShellTransport(
                  tempo: 120,
                  beat: 0,
                  plays: false,
                  samplePosition: 0,
                  sampleRate: 48000,
                  timeNs: 0,
                ),
              )
              ..add(const AudShellAudioInputs([4]));
          } else {
            left.add(jsonDecode((message as AudShellSettings).settings));
          }
        },
        quiet: const Duration(milliseconds: 50),
        asOld: const Duration(milliseconds: 20),
      );
      messages
        ..add(const AudShellAudioInputs([1, 3]))
        ..add(const AudShellPreset(0))
        ..add(const AudShellAudioInputs([2]));
      await done;
      Map<String, Object?> state(List<List<int>> heard) => {
        'version': 7,
        'audioInputs': 16,
        'audioInputsOn': [1, 3],
        'heard': heard,
      };
      expect(left, [
        state([]),
        state([
          [1, 3],
        ]),
        state([
          [1, 3],
          [2],
        ]),
        {
          ...state([
            [1, 3],
            [2],
          ]),
          'old': {'inputs': 0, 'transports': 0},
        },
        {
          ...state([
            [1, 3],
            [2],
          ]),
          'old': {'inputs': 1, 'transports': 1},
          'done': true,
        },
      ]);
      await messages.close();
    });
  });
}
