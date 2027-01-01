// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aud_audio_auv3/aud_audio_auv3.dart';

// #############################################################################
/// The settings a host restores to make the editor write down which audio inputs
/// of its unit are on. The test host (test/host/aud_auv3_host.swift, --inputs)
/// does it, switches the inputs and reads what the editor heard from the settings
/// it leaves in the state.
const String inputCheckSettings = 'aud-input-check';

/// Leaves what the welcome says of the audio inputs as the settings of the
/// editor, and with it each message about them, in their order. Once [quiet]
/// passed without one it says hello again, as an editor of version 6, which must
/// hear none of them while the host switches the inputs, and counts for [asOld].
Future<void> runInputCheck(
  AudShellWelcome welcome,
  Stream<AudShellMessage> messages,
  void Function(AudShellMessage message) send, {
  Duration quiet = const Duration(seconds: 3),
  Duration asOld = const Duration(seconds: 1),
}) async {
  final heard = <List<int>>[];
  final old = <String, int>{};
  void leave({bool isDone = false}) => send(
    AudShellSettings(
      jsonEncode({
        'version': welcome.version,
        'audioInputs': welcome.audioInputs,
        'audioInputsOn': welcome.audioInputsOn,
        'heard': heard,
        if (old.isNotEmpty) 'old': old,
        if (isDone) 'done': true,
      }),
    ),
  );
  leave();
  await for (final message
      in messages
          .where((message) => message is AudShellAudioInputs)
          .timeout(quiet, onTimeout: (sink) => sink.close())) {
    heard.add((message as AudShellAudioInputs).on);
    leave();
  }

  old.addAll({'inputs': 0, 'transports': 0});
  final counting = messages.listen((message) {
    if (message is AudShellAudioInputs) old['inputs'] = old['inputs']! + 1;
    if (message is AudShellTransport) {
      old['transports'] = old['transports']! + 1;
    }
  });
  send(AudShellHello(token: '', instance: 0, pid: pid, version: 6));
  leave();
  await Future<void>.delayed(asOld);
  await counting.cancel();
  leave(isDone: true);
}
