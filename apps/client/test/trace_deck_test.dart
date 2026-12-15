import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_client/studio/trace_deck.dart';

void main() {
  test('replay shows optimizer savings only after completion', () {
    final events = [
      {
        'node': 'opt',
        'status': 'running',
        'data': {'input': 'line\nline'},
      },
      {
        'node': 'opt',
        'status': 'completed',
        'data': {'output': 'line', 'estimated_tokens_saved': 2},
      },
    ];
    expect(TraceStats(events.take(1)).saved, 0);
    final stats = TraceStats(events);
    expect(stats.saved, 2);
    expect(stats.changes.single.before, 'line\nline');
    expect(stats.changes.single.after, 'line');
    expect(estimate('abcd'), 1);
  });
  test('replay separates model sources and ignores reused work', () {
    final stats = TraceStats([
      for (final source in ['simulated', 'provider', 'estimate', 'reused'])
        {
          'node': source,
          'status': 'completed',
          'data': {
            'reused': source == 'reused',
            'usage': {
              'total_tokens': 12,
              'accounting_source': source,
              'is_estimated': source != 'provider',
            },
          },
        },
    ]);
    expect(stats.totals, {'Simulated': 12, 'Provider': 12, 'Estimated': 12});
  });
}
