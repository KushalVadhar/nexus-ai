import 'dart:async';
import 'package:flutter/material.dart';
import '../data/agent_api.dart';

class AgentScreen extends StatefulWidget {
  const AgentScreen({super.key, this.api});
  final AgentApi? api;

  @override
  State<AgentScreen> createState() => _AgentScreenState();
}

class _AgentScreenState extends State<AgentScreen> {
  late final AgentApi _api = widget.api ?? AgentApi();
  final _goalCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  Timer? _pollTimer;
  AgentRunModel? _run;
  String? _error;
  String _workflow = 'software_dev';
  bool _submitting = false;
  bool _requireApproval = false;
  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _goalCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final goal = _goalCtrl.text.trim();
    if (goal.isEmpty || _submitting) return;
    _pollTimer?.cancel();
    setState(() {
      _submitting = true;
      _error = null;
      _startedAt = DateTime.now();
      _elapsed = Duration.zero;
    });
    try {
      final started = await _api.startRun(
        goal: goal,
        codeContext: _codeCtrl.text,
        workflow: _workflow,
        requireApproval: _requireApproval,
      );
      if (!mounted) return;
      setState(() {
        _run = started;
        _submitting = false;
      });
      if (!started.isTerminal) {
        _pollTimer = Timer.periodic(
          const Duration(milliseconds: 300),
          (_) => _refresh(),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _submitting = false;
      });
    }
  }

  Future<void> _refresh() async {
    final id = _run?.id;
    if (id == null) return;
    try {
      final latest = await _api.fetchRun(id);
      if (!mounted) return;
      setState(() {
        _run = latest;
        if (_startedAt != null) {
          _elapsed = DateTime.now().difference(_startedAt!);
        }
      });
      if (latest.isTerminal) {
        _pollTimer?.cancel();
      }
    } catch (_) {}
  }

  Future<void> _approve(bool approved) async {
    final id = _run?.id;
    if (id == null) return;
    try {
      final updated = await _api.approveRun(id, approved);
      if (!mounted) return;
      setState(() => _run = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _cancel() async {
    final id = _run?.id;
    if (id == null) return;
    try {
      final updated = await _api.cancelRun(id);
      if (!mounted) return;
      setState(() => _run = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _retry() async {
    final id = _run?.id;
    if (id == null) return;
    _pollTimer?.cancel();
    setState(() {
      _startedAt = DateTime.now();
      _elapsed = Duration.zero;
      _error = null;
    });
    try {
      final restarted = await _api.retryRun(id);
      if (!mounted) return;
      setState(() => _run = restarted);
      if (!restarted.isTerminal) {
        _pollTimer = Timer.periodic(
          const Duration(milliseconds: 300),
          (_) => _refresh(),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  IconData _statusIcon(String status) => switch (status) {
    'completed' => Icons.check_circle_outline,
    'failed' => Icons.error_outline,
    'cancelled' => Icons.cancel_outlined,
    'awaiting_approval' => Icons.pause_circle_outline,
    'running' => Icons.sync,
    'skipped' => Icons.skip_next_outlined,
    _ => Icons.radio_button_unchecked,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final run = _run;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Controlled Coding Agent', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Bounded multi-step assistant with allowlisted tools, token caps, and human approval.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'software_dev', label: Text('Software Dev')),
            ButtonSegment(
              value: 'interview_prep',
              label: Text('Interview Prep'),
            ),
            ButtonSegment(
              value: 'research_analysis',
              label: Text('Research & Analysis'),
            ),
          ],
          selected: {_workflow},
          onSelectionChanged: (sel) => setState(() => _workflow = sel.first),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _goalCtrl,
          maxLines: 3,
          minLines: 2,
          decoration: const InputDecoration(
            labelText: 'Engineering goal',
            hintText:
                'e.g. Review this function for edge cases and error handling',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _codeCtrl,
          maxLines: 5,
          minLines: 2,
          decoration: const InputDecoration(
            labelText: 'Optional code context (read-only analysis)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              label: const Text('Require approval before AI call'),
              selected: _requireApproval,
              onSelected: (v) => setState(() => _requireApproval = v),
            ),
            FilledButton.icon(
              onPressed: _submitting ? null : _start,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Run Agent'),
            ),
            if (run != null && !run.isTerminal)
              OutlinedButton.icon(
                onPressed: _cancel,
                icon: const Icon(Icons.stop),
                label: const Text('Cancel'),
              ),
            if (run != null &&
                (run.status == 'failed' || run.status == 'cancelled'))
              OutlinedButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        if (run != null) ...[
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(label: Text('Status: ${run.status}')),
                      Text(
                        'Tokens: ${run.tokensUsed} / ${run.maxTokens}',
                        style: theme.textTheme.labelLarge,
                      ),
                      Text(
                        'Steps: ${run.steps.length} / ${run.maxSteps}',
                        style: theme.textTheme.labelLarge,
                      ),
                      if (_elapsed.inMilliseconds > 0)
                        Text(
                          'Elapsed: ${(_elapsed.inMilliseconds / 1000).toStringAsFixed(1)}s',
                          style: theme.textTheme.labelLarge,
                        ),
                    ],
                  ),
                  if (run.status == 'awaiting_approval') ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        FilledButton(
                          onPressed: () => _approve(true),
                          child: const Text('Approve & Continue'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () => _approve(false),
                          child: const Text('Reject'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  for (final step in run.steps)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(_statusIcon(step.status)),
                      title: Text('${step.stepIndex}. ${step.title}'),
                      subtitle: Text(
                        [
                          if (step.toolName != null) 'tool: ${step.toolName}',
                          if (step.outputSummary.isNotEmpty) step.outputSummary,
                        ].join(' · '),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: step.tokensUsed > 0
                          ? Text('${step.tokensUsed} tok')
                          : null,
                    ),
                  if (run.error != null) ...[
                    const Divider(),
                    Text(
                      run.error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  if (run.finalOutput != null) ...[
                    const Divider(),
                    Text('Final Output', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    SelectableText(run.finalOutput!),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
