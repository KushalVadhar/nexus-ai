import 'package:flutter/material.dart';
import 'studio_api.dart';
import 'studio_controller.dart';

int estimate(String text) => (text.runes.length + 3) ~/ 4;

class TraceStats {
  final totals = <String, int>{};
  final inputs = <String, String>{};
  final changes = <({String id, String before, String after, int saved})>[];
  int saved = 0;
  String? payload;
  TraceStats(Iterable<Json> events) {
    for (final e in events) {
      final id = e['node'];
      if (id == null) continue;
      final d = e['data'] as Map;
      if (d['input'] is String) inputs[id] = d['input'];
      if (d['output'] is String || d['input'] is String) {
        payload = d['output'] ?? d['input'];
      }
      if (e['status'] != 'completed' ||
          d['reused'] == true ||
          d['overridden'] == true) {
        continue;
      }
      final usage = d['usage'];
      if (usage is Map && usage['total_tokens'] is int) {
        final label = usage['accounting_source'] == 'simulated'
            ? 'Simulated'
            : usage['is_estimated'] == false
            ? 'Provider'
            : 'Estimated';
        totals[label] = (totals[label] ?? 0) + (usage['total_tokens'] as int);
      }
      final count = d['estimated_tokens_saved'];
      if (count is int && inputs.containsKey(id) && d['output'] is String) {
        saved += count;
        changes.add((
          id: id,
          before: inputs[id]!,
          after: d['output'] as String,
          saved: count,
        ));
      }
    }
  }
}

class TraceDeck extends StatelessWidget {
  const TraceDeck({
    super.key,
    required this.c,
    required this.playing,
    required this.toggle,
    required this.seek,
    required this.speed,
    required this.cycle,
  });
  final StudioController c;
  final bool playing;
  final VoidCallback toggle, cycle;
  final ValueChanged<int> seek;
  final double speed;

  String name(String? id) =>
      c.nodes.where((n) => n['id'] == id).firstOrNull?['label'] ?? 'Workflow';
  void inspect(BuildContext context, TraceStats stats) {
    if (playing) toggle();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Optimizer impact'),
        scrollable: true,
        content: SizedBox(
          width: 540,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Text estimates use about four characters per token. A smaller step output may reduce later requests. Billing depends on the model and prompt.',
              ),
              for (final change in stats.changes) ...[
                const Divider(height: 28),
                Text(
                  name(change.id),
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                Text(
                  '${estimate(change.before)} to ${estimate(change.after)} tokens  /  ~${change.saved} saved',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.primary),
                ),
                for (final pair in [
                  ('Before', change.before),
                  ('After', change.after),
                ]) ...[
                  const SizedBox(height: 14),
                  Text(pair.$1, style: Theme.of(ctx).textTheme.labelLarge),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    child: SelectableText(
                      pair.$2,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = TraceStats(c.events.take(c.cursor));
    final e = c.cursor == 0 ? null : c.events[c.cursor - 1];
    final scheme = Theme.of(context).colorScheme;
    final restart = c.cursor == c.events.length;
    final metrics = Wrap(
      spacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (stats.payload != null)
          Text('Step text  ~${estimate(stats.payload!)} tokens'),
        for (final entry in stats.totals.entries)
          Text(
            '${entry.key}  ${entry.value} tokens',
            style: TextStyle(color: scheme.tertiary),
          ),
        if (stats.changes.isNotEmpty)
          TextButton.icon(
            onPressed: () => inspect(context, stats),
            icon: const Icon(Icons.compare_arrows, size: 18),
            label: Text('~${stats.saved} saved  /  Compare'),
          ),
      ],
    );
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth < 950;
            return Column(
              children: [
                Row(
                  children: [
                    IconButton.filled(
                      tooltip: playing
                          ? 'Pause replay'
                          : restart
                          ? 'Replay run'
                          : 'Resume replay',
                      onPressed: c.busy ? null : toggle,
                      icon: Icon(
                        playing
                            ? Icons.pause
                            : restart
                            ? Icons.replay
                            : Icons.play_arrow,
                      ),
                    ),
                    TextButton(
                      onPressed: cycle,
                      child: Text(
                        '${speed.toStringAsFixed(speed == .5 ? 1 : 0)}x',
                      ),
                    ),
                    Expanded(
                      child: Text(
                        "${c.running
                            ? 'Live'
                            : playing
                            ? 'Replay'
                            : 'Trace'}  /  ${name(e?['node'])}  ${e?['status'] ?? ''}",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!compact) metrics,
                  ],
                ),
                if (compact) metrics,
                Row(
                  children: [
                    Text('Event ${c.cursor}/${c.events.length}'),
                    Expanded(
                      child: Slider(
                        value: c.cursor.toDouble(),
                        max: c.events.length.toDouble(),
                        divisions: c.events.length,
                        onChanged: c.busy ? null : (v) => seek(v.round()),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
