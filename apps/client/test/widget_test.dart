import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_client/ui/workspace_screen.dart';
import 'package:nexus_client/data/chat_api.dart';
import 'package:nexus_client/data/history_store.dart';
import 'package:nexus_client/state/workspace.dart';

class MemoryHistory implements HistoryStore {
  String? raw;
  @override
  Future<String?> read() async => raw;
  @override
  Future<void> write(String value) async {
    raw = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Stop cancels the originating request and persists only its partial reply',
    () async {
      final store = MemoryHistory();
      final chunks = StreamController<String>();
      late Future<void> aborted;
      final workspace = Workspace(
        store,
        stream: (_, abort) {
          aborted = abort;
          return chunks.stream;
        },
      );
      await workspace.load();
      final original = workspace.active;
      final sending = workspace.send('Summarize the notes');
      chunks.add('First bullet');
      await Future<void>.delayed(Duration.zero);
      expect(original.preview, 'First bullet');
      workspace.create();
      workspace.stop(original);
      await aborted;
      chunks.add('late chunk');
      await chunks.close();
      await sending;
      await workspace.saved;
      expect(workspace.active.turns, isEmpty);
      final restored = Workspace(store);
      await restored.load();
      final turns = restored.chats
          .singleWhere((chat) => chat.id == original.id)
          .turns;
      expect(turns.map((turn) => turn.content), [
        'Summarize the notes',
        'First bullet',
      ]);
      expect(turns.last.stopped, isTrue);
    },
  );
  test(
    'mid-stream failure retries the original payload and restores the right chat',
    () async {
      final store = MemoryHistory(), calls = <Payload>[];
      final delayed = Completer<String>();
      final w = Workspace(
        store,
        stream: (payload, _) async* {
          calls.add(payload);
          if (calls.length == 1) {
            yield 'Incomplete answer';
            throw const ChatFailure('Connection interrupted');
          }
          yield await delayed.future;
        },
      );
      await w.load();
      final original = w.active;
      await w.send('Hello');
      expect(original.error, 'Connection interrupted');
      expect(original.preview, isEmpty);
      expect(original.turns.map((turn) => turn.content), ['Hello']);
      final retry = w.retry(original);
      w.create();
      delayed.complete('Hi');
      await retry;
      expect(calls.first, calls.last);
      expect(w.active.turns, isEmpty);
      expect(original.turns.map((m) => m.content), ['Hello', 'Hi']);
      w.rename(original, 'First chat');
      w.select(original);
      await w.saved;
      final restored = Workspace(store);
      await restored.load();
      expect(restored.active.id, original.id);
      expect(restored.active.title, 'First chat');
      expect(
        restored.active.turns.map((t) => t.id),
        original.turns.map((t) => t.id),
      );
      restored.remove(restored.active);
      await restored.saved;
      final again = Workspace(store);
      await again.load();
      expect(again.chats.length, 1);
    },
  );
  test('broken storage opens an empty workspace', () async {
    final w = Workspace(MemoryHistory()..raw = '{bad');
    await w.load();
    expect(w.active.turns, isEmpty);
    expect(w.storageNotice, isNotNull);
  });
  testWidgets(
    'drawer, composer and workflow share desktop history with keyboard open',
    (tester) async {
      final w = Workspace(MemoryHistory(), reply: (p) async => 'Demo response');
      await w.load();
      await tester.pumpWidget(MaterialApp(home: WorkspaceScreen(w)));
      await tester.tap(find.text('New chat'));
      await tester.pump();
      final id = w.active.id;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New conversation').last);
      await tester.pumpAndSettle();
      expect(w.active.id, isNot(id));
      await tester.tap(find.text('Explain a Concept'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'REST');
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
      expect(w.active.turns.first.content, contains('Explain the concept'));
      expect(find.text('Demo response'), findsOneWidget);
    },
  );
  testWidgets(
    'resizing preserves the workflow draft and keeps send above the keyboard',
    (tester) async {
      final workspace = Workspace(
        MemoryHistory(),
        reply: (messages) async => 'Received',
      );
      await workspace.load();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceScreen(workspace, mockProvider: Future.value(true)),
        ),
      );
      await tester.tap(find.text('Draft a Reply'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Friday works for me.');
      for (final (size, inset, textScale, drawer) in [
        (const Size(320, 640), 280.0, 1.6, true),
        (const Size(740, 360), 155.0, 1.0, true),
        (const Size(800, 1024), 0.0, 2.0, true),
        (const Size(800, 1024), 0.0, 1.0, false),
        (const Size(1440, 900), 0.0, 1.0, false),
      ]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '$size at text scale $textScale',
        );
        expect(
          find.byTooltip('Open navigation menu'),
          drawer ? findsOneWidget : findsNothing,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Friday works for me.',
        );
        expect(
          tester.getRect(find.byTooltip('Send message')).bottom,
          lessThanOrEqualTo(size.height - inset),
        );
      }
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
      expect(workspace.active.turns.first.content, contains('Draft a concise'));
      expect(find.text('Received'), findsOneWidget);
    },
  );
}
