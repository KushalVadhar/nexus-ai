import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_client/studio/studio_api.dart';
import 'package:nexus_client/studio/studio_controller.dart';
import 'package:nexus_client/studio/graph_canvas.dart';
import 'package:nexus_client/studio/editor_graph.dart';

Json fixture(int count) => {
  'name': 'Chain $count',
  'schema_version': 1,
  'nodes': [
    for (var i = 0; i < count; i++)
      {
        'id': 'n$i',
        'kind': i == 0
            ? 'input'
            : i == count - 1
            ? 'output'
            : 'deduplicate',
        'label': 'Step $i',
        'position': {'x': 48.0, 'y': 64.0 + i * 120},
      },
  ],
  'edges': [
    for (var i = 1; i < count; i++) {'source': 'n${i - 1}', 'target': 'n$i'},
  ],
};
void main() {
  test('edit connections, reject cycles, delete, undo and serialize', () {
    final c = StudioController(StudioApi());
    addTearDown(c.dispose);
    c.createDraft();
    c.selectEdge(c.edges.first);
    c.removeSelected();
    c.addNode('prompt');
    final prompt = c.selected!;
    c.addNode('deduplicate');
    final optimizer = c.selected!;
    c.connect('input', prompt, 'out');
    c.connect(prompt, optimizer, 'out');
    c.connect(optimizer, 'output', 'out');
    c.connect(optimizer, prompt, 'out');
    expect(c.error, contains('cycle'));
    c.connect(prompt, optimizer, 'out');
    expect(c.error, contains('already connected'));
    c.autoLayout();
    expect(
      nodePosition(c.nodes.last, 3).dy,
      greaterThan(nodePosition(c.nodes.first, 0).dy),
    );
    c.select(prompt);
    c.select(optimizer, multiple: true);
    c.removeSelected();
    expect(c.edges, isEmpty);
    c.restore(true);
    expect(c.edges.length, 3);
    c.restore(false);
    expect(c.nodes.length, 2);
    c.draft(jsonDecode(jsonEncode(fixture(10))));
    c.duplicate();
    expect(c.graph!['name'], 'Chain 10 copy');
  });
  testWidgets(
    'ports connect at mobile width and dragging makes one undo step',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = StudioController(StudioApi());
      addTearDown(c.dispose);
      c.createDraft();
      c.selectEdge(c.edges.single);
      c.removeSelected();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => GraphCanvas(controller: c, inspect: () {}),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Connect out'));
      await tester.pump();
      await tester.tap(find.byTooltip('Input port'));
      await tester.pump();
      expect(c.edges.single['source'], 'input');
      await tester.drag(find.text('User input').last, const Offset(48, 32));
      await tester.pump();
      expect(c.nodes.first['position'], isNotNull);
      c.restore(true);
      await tester.pump();
      expect(c.nodes.first['position'], isNull);
      expect(c.edges.length, 1);
      expect(tester.takeException(), isNull);
    },
  );
  for (final count in [10, 50, 100]) {
    testWidgets('canvas builds and moves a node in the $count-node fixture', (
      tester,
    ) async {
      final c = StudioController(StudioApi());
      addTearDown(c.dispose);
      c.draft(fixture(count));
      final timer = Stopwatch()..start();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => GraphCanvas(controller: c, inspect: () {}),
            ),
          ),
        ),
      );
      final build = timer.elapsedMicroseconds;
      final samples = <int>[];
      for (var i = 0; i < 8; i++) {
        final watch = Stopwatch()..start();
        await tester.drag(find.text('Step 0'), Offset(i.isEven ? 48 : -48, 0));
        await tester.pump();
        samples.add(watch.elapsedMicroseconds);
      }
      expect(c.canUndo, isTrue);
      expect(find.text('Step ${count - 1}'), findsNothing);
      c.restore(true);
      await tester.pump();
      expect(c.canRedo, isTrue);
      samples.sort();
      debugPrint(
        'CANVAS $count initial_us=$build drag_and_pump_median_us=${(samples[3] + samples[4]) ~/ 2}',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
