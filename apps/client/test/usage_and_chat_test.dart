import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_client/data/agent_api.dart';
import 'package:nexus_client/data/history_store.dart';
import 'package:nexus_client/data/usage_api.dart';
import 'package:nexus_client/state/settings_controller.dart';
import 'package:nexus_client/state/workspace.dart';
import 'package:nexus_client/ui/agent_screen.dart';
import 'package:nexus_client/ui/codeatlas_screen.dart';
import 'package:nexus_client/ui/settings_screen.dart';
import 'package:nexus_client/ui/chat/message_list.dart';
import 'package:nexus_client/ui/history_panel.dart';
import 'package:nexus_client/ui/usage_analytics_view.dart';
import 'package:nexus_client/ui/workspace_layout.dart';

class _MemoryStore implements HistoryStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String data) async => value = data;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _sampleSummary({
  String range = '7d',
  int budget = 100000,
}) => {
  'range': range,
  'total_requests': 12,
  'successful_requests': 11,
  'failed_requests': 1,
  'total_tokens': 4200,
  'input_tokens': 2800,
  'output_tokens': 1400,
  'provider_measured_tokens': 3000,
  'estimated_tokens': 200,
  'simulated_tokens': 1000,
  'total_tokens_saved': 350,
  'avg_latency_ms': 145.5,
  'estimated_cost_usd': null,
  'budget': {
    'daily_token_budget': budget,
    'tokens_consumed_today': 4200,
    'tokens_reserved_today': 0,
    'tokens_remaining': budget - 4200,
    'percentage_consumed': 4.2,
    'warning_threshold_pct': 80.0,
    'warning_triggered': false,
    'budget_exceeded': false,
    'requests_today': 12,
    'requests_per_day_limit': 500,
    'requests_per_minute_limit': 30,
    'next_reset_at': '2026-12-11T00:00:00Z',
    'seconds_until_reset': 7200,
    'budget_scope': 'application',
  },
  'daily_series': [
    {
      'day': '2026-12-10',
      'requests': 12,
      'successful_requests': 11,
      'failed_requests': 1,
      'input_tokens': 2800,
      'output_tokens': 1400,
      'total_tokens': 4200,
      'tokens_saved': 350,
    },
  ],
  'by_workflow': [
    {
      'key': 'Summarize Text',
      'requests': 7,
      'total_tokens': 2500,
      'input_tokens': 1800,
      'output_tokens': 700,
      'tokens_saved': 250,
    },
  ],
  'by_provider': [
    {
      'key': 'gemini · gemini-3.5-flash-lite',
      'requests': 12,
      'total_tokens': 4200,
      'input_tokens': 2800,
      'output_tokens': 1400,
      'tokens_saved': 350,
    },
  ],
};

void main() {
  testWidgets('UsageAnalyticsView displays metrics and switches date range', (
    tester,
  ) async {
    final requestedRanges = <String>[];
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/usage/summary')) {
        final range = req.url.queryParameters['range'] ?? '7d';
        requestedRanges.add(range);
        return http.Response.bytes(
          utf8.encode(jsonEncode(_sampleSummary(range: range))),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UsageAnalyticsView(api: UsageApi(client: client)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Usage & Token Analytics'), findsOneWidget);
    expect(find.text('4200'), findsOneWidget);
    expect(find.text('350'), findsOneWidget);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(requestedRanges, ['7d', 'today']);

    await tester.scrollUntilVisible(
      find.textContaining('Provider-measured: 3000'),
      200,
    );
    expect(find.textContaining('Provider-measured: 3000'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Summarize Text'), 200);
    expect(find.text('Summarize Text'), findsOneWidget);
  });

  test('Workspace regenerate and editAndResend update turns cleanly', () async {
    var callCount = 0;
    final ws = Workspace(
      _MemoryStore(),
      reply: (messages) async {
        callCount += 1;
        return 'Reply #$callCount for ${messages.last['content']}';
      },
    );
    await ws.load();
    await ws.send('First prompt');
    expect(ws.active.turns.length, 2);
    expect(ws.active.turns.last.content, 'Reply #1 for First prompt');

    await ws.regenerate(ws.active);
    expect(ws.active.turns.length, 2);
    expect(ws.active.turns.last.content, 'Reply #2 for First prompt');

    await ws.editAndResend(ws.active, ws.active.turns.first, 'Edited prompt');
    expect(ws.active.turns.length, 2);
    expect(ws.active.turns.first.content, 'Edited prompt');
    expect(ws.active.turns.last.content, 'Reply #3 for Edited prompt');
  });

  testWidgets(
    'HistoryPanel search filters conversations and MessageList renders code blocks',
    (tester) async {
      final ws = Workspace(
        _MemoryStore(),
        reply: (messages) async => 'Here is code:\n```dart\nprint("hi");\n```',
      );
      await ws.load();
      await ws.send('Alpha topic');
      ws.create();
      await ws.send('Beta topic');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final layout = WorkspaceLayout.of(context);
                return Row(
                  children: [
                    SizedBox(
                      width: 280,
                      child: HistoryPanel(ws, layout: layout),
                    ),
                    Expanded(
                      child: MessageList(
                        conversation: ws.chats.last,
                        scroll: ScrollController(),
                        retry: () {},
                        layout: layout,
                        onRegenerate: () {},
                        onEditAndResend: (_, _) {},
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Copy code'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Alpha');
      await tester.pumpAndSettle();
      expect(find.text('Alpha topic'), findsWidgets);
      expect(find.text('Beta topic'), findsNothing);
    },
  );

  testWidgets('AgentScreen starts bounded run and shows steps and output', (
    tester,
  ) async {
    final runJson = {
      'id': 'run-1',
      'goal': 'Check edge cases',
      'status': 'completed',
      'max_steps': 5,
      'max_tokens': 4000,
      'tokens_used': 42,
      'require_approval': false,
      'final_output': 'Verified solution.',
      'steps': [
        {
          'step_index': 1,
          'stage': 'plan',
          'title': 'Create bounded execution plan',
          'status': 'completed',
          'output_summary': 'Planned 3 steps.',
          'tokens_used': 0,
          'duration_ms': 1.2,
        },
        {
          'step_index': 2,
          'stage': 'solution',
          'title': 'Generate structured solution',
          'status': 'completed',
          'output_summary': 'Verified solution.',
          'tokens_used': 42,
          'duration_ms': 15.0,
        },
      ],
    };
    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/agent/runs')) {
        return http.Response.bytes(utf8.encode(jsonEncode(runJson)), 202);
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentScreen(api: AgentApi(client: client)),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'Check edge cases');
    await tester.tap(find.text('Run Agent'));
    await tester.pumpAndSettle();

    expect(find.text('Status: completed'), findsOneWidget);
    expect(find.text('Tokens: 42 / 4000'), findsOneWidget);
    expect(find.text('Verified solution.'), findsWidgets);
  });

  testWidgets('SettingsScreen updates theme and optimization mode', (
    tester,
  ) async {
    final settings = SettingsController(persist: false);
    final ws = Workspace(_MemoryStore());
    await ws.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(settings: settings, workspace: ws),
        ),
      ),
    );
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(settings.themeMode, ThemeMode.dark);

    await tester.tap(find.text('Fast'));
    await tester.pumpAndSettle();
    expect(settings.optimizationMode, 'fast');
    expect(ws.optimizationMode, 'fast');

    await tester.scrollUntilVisible(find.text('Reset'), 200);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.optimizationMode, 'balanced');
    expect(ws.optimizationMode, 'balanced');
  });

  testWidgets('CodeAtlasScreen runs deterministic static analysis', (
    tester,
  ) async {
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/codeatlas/analyze')) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'relationship_source': 'verified_static_analysis',
              'file_count': 1,
              'languages': {'Python': 1},
              'entry_points': ['apps/api/main.py'],
              'files': [
                {
                  'path': 'apps/api/main.py',
                  'language': 'Python',
                  'lines': 4,
                  'is_entry_point': true,
                  'imports': ['fastapi'],
                  'classes': [],
                  'functions': ['health'],
                },
              ],
            }),
          ),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CodeAtlasScreen(client: client)),
      ),
    );
    await tester.tap(find.text('Analyze Static Structure'));
    await tester.pumpAndSettle();
    expect(
      find.text('Verified Static Analysis (verified_static_analysis)'),
      findsOneWidget,
    );
  });
}
