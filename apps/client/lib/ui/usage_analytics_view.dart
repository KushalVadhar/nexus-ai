import 'package:flutter/material.dart';
import '../data/usage_api.dart';

class UsageAnalyticsView extends StatefulWidget {
  const UsageAnalyticsView({
    super.key,
    this.api,
    this.studioRemovedLines = 0,
    this.studioSavedTokens = 0,
  });

  final UsageApi? api;
  final int studioRemovedLines;
  final int studioSavedTokens;

  @override
  State<UsageAnalyticsView> createState() => _UsageAnalyticsViewState();
}

class _UsageAnalyticsViewState extends State<UsageAnalyticsView> {
  late final UsageApi _api = widget.api ?? UsageApi();
  String _range = '7d';
  UsageSummaryModel? _summary;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchSummary(_range);
      if (!mounted) return;
      setState(() {
        _summary = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _editBudget(BudgetStatusModel current) async {
    final ctrl = TextEditingController(
      text: current.dailyTokenBudget.toString(),
    );
    final updated = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Application Daily Token Budget'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Sets the local application-enforced daily token cap. This is independent of provider account quotas.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Daily token limit',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final val = int.tryParse(ctrl.text.trim());
              if (val != null && val >= 100) {
                Navigator.pop(ctx, val);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated == null) return;
    try {
      await _api.updateDailyBudget(updated);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  String _formatCountdown(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    return '${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Usage & Token Analytics',
              style: theme.textTheme.headlineSmall,
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'today', label: Text('Today')),
                    ButtonSegment(value: '7d', label: Text('7 days')),
                    ButtonSegment(value: '30d', label: Text('30 days')),
                  ],
                  selected: {_range},
                  onSelectionChanged: (sel) {
                    setState(() => _range = sel.first);
                    _load();
                  },
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Refresh usage',
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Colors.red),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_error!)),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            ),
          )
        else if (_summary != null) ...[
          _buildBudgetCard(theme, _summary!.budget),
          const SizedBox(height: 16),
          _buildKpis(theme, _summary!),
          const SizedBox(height: 16),
          _buildSourceBreakdown(theme, _summary!),
          if (widget.studioRemovedLines > 0) ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.filter_alt_outlined),
                title: const Text('Current Studio Run Optimization'),
                subtitle: Text(
                  '${widget.studioRemovedLines} duplicate lines removed (~${widget.studioSavedTokens} est. tokens saved)',
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          _buildDailySeries(theme, _summary!),
          const SizedBox(height: 16),
          _buildBreakdownSection(
            theme,
            'Usage by Workflow',
            _summary!.byWorkflow,
          ),
          const SizedBox(height: 16),
          _buildBreakdownSection(
            theme,
            'Usage by Provider & Model',
            _summary!.byProvider,
          ),
        ],
      ],
    );
  }

  Widget _buildBudgetCard(ThemeData theme, BudgetStatusModel b) {
    final ratio = (b.percentageConsumed / 100.0).clamp(0.0, 1.0);
    final barColor = b.budgetExceeded
        ? Colors.red
        : b.warningTriggered
        ? Colors.orange
        : theme.colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Application Daily Token Budget',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _editBudget(b),
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Configure'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              color: barColor,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                Text(
                  '${b.tokensConsumedToday} / ${b.dailyTokenBudget} tokens (${b.percentageConsumed.toStringAsFixed(1)}%)',
                ),
                Text('Remaining: ${b.tokensRemaining}'),
                Text(
                  'Requests today: ${b.requestsToday} / ${b.requestsPerDayLimit}',
                ),
                Text(
                  'Resets in ${_formatCountdown(b.secondsUntilReset)} (UTC)',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpis(ThemeData theme, UsageSummaryModel s) {
    Widget kpi(String label, String value, String sub) => SizedBox(
      width: 190,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              const SizedBox(height: 6),
              Text(value, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(sub, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        kpi(
          'Total Requests',
          '${s.totalRequests}',
          '${s.successfulRequests} ok · ${s.failedRequests} failed',
        ),
        kpi(
          'Total Tokens',
          '${s.totalTokens}',
          '${s.inputTokens} in · ${s.outputTokens} out',
        ),
        kpi(
          'Tokens Saved',
          '${s.totalTokensSaved}',
          'Measured by optimization engine',
        ),
        kpi(
          'Avg Latency',
          '${s.avgLatencyMs.toStringAsFixed(1)} ms',
          'End-to-end backend timing',
        ),
        if (s.estimatedCostUsd != null)
          kpi(
            'Est. API Spend',
            '\$${s.estimatedCostUsd!.toStringAsFixed(4)}',
            'Based on configured pricing',
          ),
      ],
    );
  }

  Widget _buildSourceBreakdown(ThemeData theme, UsageSummaryModel s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Accounting sources:', style: theme.textTheme.labelLarge),
            Chip(
              label: Text('Provider-measured: ${s.providerMeasuredTokens}'),
              visualDensity: VisualDensity.compact,
            ),
            Chip(
              label: Text('Estimated: ${s.estimatedTokens}'),
              visualDensity: VisualDensity.compact,
            ),
            Chip(
              label: Text('Simulated: ${s.simulatedTokens}'),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailySeries(ThemeData theme, UsageSummaryModel s) {
    final maxTok = s.dailySeries.fold<int>(
      1,
      (prev, e) => e.totalTokens > prev ? e.totalTokens : prev,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Daily Usage Trend', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            if (s.dailySeries.isEmpty)
              const Text('No recorded requests in this date range.')
            else
              for (final point in s.dailySeries) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(width: 92, child: Text(point.day)),
                      Expanded(
                        child: LinearProgressIndicator(
                          value: (point.totalTokens / maxTok).clamp(0.0, 1.0),
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${point.totalTokens} tok · ${point.requests} req',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildBreakdownSection(
    ThemeData theme,
    String title,
    List<BreakdownItemModel> items,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (items.isEmpty)
              const Text('No recorded usage yet.')
            else
              for (final item in items)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.key),
                  subtitle: Text(
                    '${item.requests} requests · ${item.inputTokens} in / ${item.outputTokens} out · ${item.tokensSaved} saved',
                  ),
                  trailing: Text(
                    '${item.totalTokens} tok',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
