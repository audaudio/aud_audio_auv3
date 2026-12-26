// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// The voice buttons on a graph of this process, and on one that refuses a
// voice; scripts/host.js --graph runs the same code in the unit:
//
//   flutter test

import 'dart:io';

import 'package:aud_audio_auv3_example/voices.dart';
import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph_ffi.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AudGraphFfi graph;
  late Voices voices;

  setUp(() {
    graph = AudGraphFfi(listen: false, inputChannels: const [2]);
    graph.load(
      AudGraphDocument.parse(File('plugin/document.json').readAsStringSync()),
    );
    graph.start();
    voices = Voices(graph);
  });

  tearDown(() => graph.dispose());

  // Renders until [change] is adopted.
  Future<void> render(Future<void> change) async {
    AudOfflineRenderer(graph).render(frames: 4800);
    graph.pump();
    await change;
  }

  test('add() and remove() leave the graph as it was', () async {
    final before = graph.toDocument().toJson();
    expect(voices.count, 0);
    await render(voices.remove());
    for (var count = 1; count <= 7; count++) {
      await render(voices.add());
      expect(voices.count, count);
    }
    expect(graph.nodeNamed('voice7'), isNotNull);
    expect(graph.paramsOf(graph.nodeNamed('out')!)['gain1'], 1 / 7);
    for (var count = 6; count >= 0; count--) {
      await render(voices.remove());
      expect(voices.count, count);
      expect(graph.nodeNamed('voice${count + 1}'), isNull);
    }
    final after = graph.toDocument().toJson();
    expect(after['connections'], before['connections']);
    expect(after['eventConnections'], before['eventConnections']);
    expect(graph.nodes, hasLength(3));
  });

  testWidgets('VoiceButtons shows the voices and why one was refused', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: VoiceButtons(graph: graph),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.runAsync(() async => await render(Future.value()));
      await tester.pumpAndSettle();
    }

    expect(find.text('Added voices: 0'), findsOneWidget);
    await tap('Add a voice');
    await tap('Add a voice');
    expect(find.text('Added voices: 2'), findsOneWidget);
    await tap('Remove a voice');
    expect(find.text('Added voices: 1'), findsOneWidget);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: VoiceButtons(graph: _FullGraph(graph)),
      ),
    );
    await tap('Add a voice');
    expect(find.textContaining('Refused: 60 MB are left'), findsOneWidget);
    // The next change takes the message away.
    await tap('Remove a voice');
    expect(find.textContaining('Refused'), findsNothing);
  });
}

// A graph without memory for another node.
class _FullGraph extends Fake implements AudGraphClient {
  _FullGraph(this.graph);

  final AudGraph graph;

  @override
  AudNode get io => graph.io;

  @override
  List<AudNode> get nodes => graph.nodes;

  @override
  AudNode? nodeNamed(String name) => graph.nodeNamed(name);

  @override
  AudNode createNode(
    String typeId, {
    String? name,
    List<int>? inputChannels,
    List<int>? outputChannels,
    int delayFrames = 0,
    AudNodePreset? preset,
  }) =>
      throw const AudGraphException(AUD_ERROR_OUT_OF_MEMORY, '60 MB are left');

  @override
  int transaction(void Function(AudGraphTransaction transaction) edits) =>
      graph.transaction(edits);

  @override
  Future<void> adopted(int revision) => Future.value();

  @override
  void setParam(
    AudNode node,
    Object param,
    double value, {
    int rampFrames = 0,
    AudTimestamp at = const AudTimestamp.immediate(),
  }) => graph.setParam(node, param, value);
}
