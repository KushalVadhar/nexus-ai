import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../data/chat_api.dart';
import '../state/settings_controller.dart';
import '../state/workspace.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.workspace,
    this.client,
  });

  final SettingsController settings;
  final Workspace workspace;
  final http.Client? client;

  Future<void> _exportConversations(BuildContext context) async {
    final payload = const JsonEncoder.withIndent(
      '  ',
    ).convert({'chats': workspace.chats});
    await Clipboard.setData(ClipboardData(text: payload));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Conversations JSON copied to clipboard.')),
    );
  }

  Future<void> _exportUsage(BuildContext context) async {
    final c = client ?? http.Client();
    try {
      final res = await c
          .get(
            apiEndpoint(
              'usage/events',
            ).replace(queryParameters: {'limit': '200'}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        throw ChatFailure('Failed to fetch usage history (${res.statusCode}).');
      }
      await Clipboard.setData(ClipboardData(text: utf8.decode(res.bodyBytes)));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Usage history JSON copied to clipboard.'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (client == null) c.close();
    }
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all local conversations?'),
        content: const Text(
          'This removes all conversations stored on this device/browser.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) {
      workspace.clearAll();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Local conversations cleared.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Application Settings', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Appearance', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 10),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                    ],
                    selected: {settings.themeMode},
                    onSelectionChanged: (s) => settings.setThemeMode(s.first),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Context Optimization Mode',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Controls application-level context window & max output token budgets (not provider reasoning levels).',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'fast', label: Text('Fast')),
                      ButtonSegment(value: 'balanced', label: Text('Balanced')),
                      ButtonSegment(value: 'deep', label: Text('Deep')),
                    ],
                    selected: {settings.optimizationMode},
                    onSelectionChanged: (s) {
                      settings.setOptimizationMode(s.first);
                      workspace.optimizationMode = s.first;
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('Export conversations (JSON)'),
                  subtitle: const Text('Copy local conversation history.'),
                  trailing: OutlinedButton(
                    onPressed: () => _exportConversations(context),
                    child: const Text('Export'),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: const Text('Export usage history (JSON)'),
                  subtitle: const Text('Copy persisted backend usage events.'),
                  trailing: OutlinedButton(
                    onPressed: () => _exportUsage(context),
                    child: const Text('Export'),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.restore),
                  title: const Text('Reset preferences'),
                  subtitle: const Text('Restore System theme & Balanced mode.'),
                  trailing: OutlinedButton(
                    onPressed: () {
                      settings.reset();
                      workspace.optimizationMode = 'balanced';
                    },
                    child: const Text('Reset'),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Clear local conversation history'),
                  subtitle: const Text(
                    'Removes saved chats from this device only.',
                  ),
                  trailing: OutlinedButton(
                    onPressed: () => _confirmClearHistory(context),
                    child: const Text('Clear'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
