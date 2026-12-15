import 'dart:async';
import 'trace_deck.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import '../ui/usage_analytics_view.dart';
import 'editor_graph.dart';
import 'studio_home.dart';
import 'arcade_art.dart';
import '../app/theme.dart';
import 'graph_canvas.dart';
import 'studio_api.dart';
import 'studio_controller.dart';

class StudioScreen extends StatefulWidget {
  const StudioScreen({super.key, required this.playground});
  final Widget playground;
  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  bool night = true;

  @override
  Widget build(BuildContext context) {
    final base = nexusTheme;
    final dark = ThemeData.dark(useMaterial3: true);
    final scheme = night
        ? dark.colorScheme.copyWith(
            primary: mint,
            onPrimary: const Color(0xff062239),
            surface: const Color(0xff0b1021),
            surfaceContainerLow: const Color(0xff141d36),
            surfaceContainer: const Color(0xff202a48),
            surfaceContainerHighest: const Color(0xff2c395a),
            onSurface: const Color(0xfff4f5ff),
            onSurfaceVariant: const Color(0xffb7bbd2),
            outlineVariant: const Color(0xff344569),
            secondaryContainer: const Color(0xff183858),
            onSecondaryContainer: mint,
            tertiary: lilac,
          )
        : base.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    return Theme(
      data: (night ? dark : base).copyWith(
        colorScheme: scheme,
        scaffoldBackgroundColor: scheme.surface,
        dividerColor: scheme.outlineVariant,
        appBarTheme: AppBarTheme(
          backgroundColor: scheme.surface,
          foregroundColor: scheme.onSurface,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: shape,
            minimumSize: const Size(64, 44),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: shape,
            minimumSize: const Size(64, 44),
          ),
        ),
      ),
      child: _Workspace(
        playground: widget.playground,
        toggleTheme: () => setState(() => night = !night),
      ),
    );
  }
}

class _Workspace extends StatefulWidget {
  const _Workspace({required this.playground, required this.toggleTheme});
  final Widget playground;
  final VoidCallback toggleTheme;

  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  final c = StudioController(StudioApi());
  final input = TextEditingController(
    text:
        'def calculate_total(items):\n    # TODO handle empty input\n    # TODO handle empty input\n    return sum(items)',
  );
  String section = 'Overview';
  bool get night => Theme.of(context).brightness == Brightness.dark;
  late final String demoInput;
  Future<void> openHomeItem(String kind, Json? saved) async {
    if (c.busy) return;
    if (c.dirty &&
        !await confirm('Replace the current unsaved draft?', 'Continue')) {
      return;
    }
    if (!mounted) return;
    if (saved != null) {
      await c.action(() => c.load(saved));
    } else if (kind == 'blank') {
      c.createDraft();
      input.clear();
    } else if (kind == 'demo' || kind == 'review') {
      await c.action(() async {
        await c.example();
        // Fold the starter chain into alternating lanes without moving saved work.
        for (final (i, node) in c.nodes.indexed) {
          node['position'] = coordinates(
            Offset((i % 4 == 1 || i % 4 == 2) ? 356 : 32, 48.0 + 122 * i),
          );
        }
        if (kind != 'demo') return;
        final recent = c.library
            .where((item) => item['name'] == c.graph?['name'])
            .firstOrNull;
        if (recent == null) return;
        final original = c.graph!;
        await c.load(recent);
        if (jsonEncode(c.graph) != jsonEncode(original)) c.draft(original);
      });
      input.text = demoInput;
    } else {
      final clean = kind == 'clean';
      input.text = clean
          ? 'Send the proposal\nSchedule the kickoff\nSend the proposal'
          : '{"project":"Nexus","active":true,"steps":3}';
      c.draft({
        'schema_version': 1,
        'name': clean ? 'Clean up notes' : 'Format JSON',
        'nodes': [
          {
            'id': 'source',
            'kind': 'input',
            'label': clean ? 'Meeting notes' : 'Raw JSON',
          },
          {
            'id': 'process',
            'kind': clean ? 'deduplicate' : 'transform',
            'label': clean ? 'Remove duplicates' : 'Sort and indent',
          },
          {
            'id': 'result',
            'kind': 'output',
            'label': clean ? 'Clean notes' : 'Formatted JSON',
          },
        ],
        'edges': [
          {'source': 'source', 'target': 'process'},
          {'source': 'process', 'target': 'result'},
        ],
      });
    }
    if (!mounted || c.error != null) return;
    setState(() {
      section = 'Studio';
      showGuide = false;
    });
    if (saved == null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => canvas.currentState?.fit(),
      );
    }
    if (kind == 'demo') {
      await runWithTrace(input.text);
    }
  }

  Timer? playback;
  double speed = 1;
  bool get playing => playback?.isActive ?? false;

  Future<void> runWithTrace(String text) async {
    playback?.cancel();
    setState(() {
      console = false;
      showGuide = false;
    });
    final elapsed = Stopwatch()..start();
    await c.run(text);
    if (!mounted || section != 'Studio') return;
    if (c.error != null || c.events.isEmpty) {
      setState(() => console = true);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => canvas.currentState?.fit(),
    );
    if (elapsed.elapsedMilliseconds < 3000 &&
        !MediaQuery.disableAnimationsOf(context)) {
      toggleReplay();
    }
  }

  void scrub(int i) {
    playback?.cancel();
    c.seek(i);
  }

  void toggleReplay() {
    if (playing) {
      setState(() => playback?.cancel());
      return;
    }
    if (c.cursor == c.events.length) c.seek(0);
    final run = c.runId;
    void advance() {
      if (!mounted ||
          c.busy ||
          c.runId != run ||
          section != 'Studio' ||
          c.cursor >= c.events.length) {
        if (mounted) setState(() => playback = null);
        return;
      }
      int i = c.cursor;
      while (i < c.events.length - 1 && c.events[i]['status'] == 'pending') {
        i++;
      }
      final event = c.events[i];
      final delay = event['status'] == 'running' && event['node'] != null
          ? 850
          : 450;
      playback = i + 1 == c.events.length
          ? null
          : Timer(Duration(milliseconds: (delay / speed).round()), advance);
      c.seek(i + 1);
      if (event['node'] != null) c.select(event['node']);
    }

    advance();
  }

  bool console = true, panels = true, showGuide = true;
  String filter = 'All';
  final canvas = GlobalKey<GraphCanvasState>();
  KeyEventResult shortcut(FocusNode focus, KeyEvent event) {
    if (event is! KeyDownEvent ||
        section != 'Studio' ||
        c.busy ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final field = FocusManager.instance.primaryFocus?.context;
    if (field?.widget is EditableText ||
        field?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey, kb = HardwareKeyboard.instance;
    if ((kb.isControlPressed || kb.isMetaPressed) &&
        key == LogicalKeyboardKey.keyS) {
      if (c.graph != null) c.action(c.save);
    } else if ((kb.isControlPressed || kb.isMetaPressed) &&
        key == LogicalKeyboardKey.keyZ) {
      c.restore(!kb.isShiftPressed);
    } else if (key == LogicalKeyboardKey.delete) {
      c.removeSelected();
    } else if (key == LogicalKeyboardKey.escape) {
      canvas.currentState?.cancelInteraction();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> fileAction(String operation) async {
    if (operation == 'Autosave') {
      setState(() => c.autosave = !c.autosave);
      c.scheduleSave();
      return;
    }
    if (operation == 'Export JSON') {
      await c.action(() async {
        await c.api.call('validate', method: 'POST', body: c.graph);
        await Clipboard.setData(
          ClipboardData(
            text: const JsonEncoder.withIndent('  ').convert(c.graph),
          ),
        );
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Workflow JSON copied')));
        }
      });
      return;
    }
    if (operation == 'Delete workflow') {
      if (!await confirm(
        'Remove workflow from library? Recorded runs keep their versions.',
        'Remove',
      )) {
        return;
      }
      await c.action(() async {
        await c.api.call('workflows/${c.workflowId}', method: 'DELETE');
        await c.refreshLists();
        c.createDraft();
      });
      return;
    }
    if (c.dirty &&
        !await confirm('Replace the current unsaved draft?', 'Continue')) {
      return;
    }
    if (!mounted) return;
    if (operation == 'Create workflow') {
      c.createDraft();
    } else if (operation == 'Duplicate workflow') {
      c.duplicate();
    } else if (operation == 'Import JSON') {
      await editText(
        'Paste workflow JSON',
        '',
        (raw) => c.action(() async {
          final parsed = jsonDecode(raw);
          if (parsed is! Json) {
            throw const FormatException('Expected a workflow object');
          }
          await c.api.call('validate', method: 'POST', body: parsed);
          c.draft(parsed);
        }),
        max: 256000,
        actionLabel: 'Import',
      );
    }
  }

  String? leftRun, rightRun;
  Json? comparisonResult;

  Future<void> branch(
    String node, {
    String? replacement,
    String? failAt,
  }) async {
    final parent = c.runId;
    await c.branch(node, replacement: replacement, failAt: failAt);
    if (!mounted || parent == c.runId || c.error != null) return;
    setState(() {
      leftRun = parent;
      rightRun = c.runId;
      comparisonResult = null;
      section = 'Compare';
    });
    await compareRuns();
  }

  Future<void> compareRuns() => c.action(() async {
    comparisonResult = null;
    comparisonResult = await c.api.call('compare/$leftRun/$rightRun');
  });

  Widget checkpointActions(Json event) {
    final node = event['node'];
    final order = c.events
        .where((e) => e['status'] == 'pending')
        .map((e) => e['node'])
        .toList();
    final downstream = order.skip(order.indexOf(node) + 1).toList();
    if (downstream.isEmpty || !order.contains(node)) {
      return const SizedBox.shrink();
    }
    if (c.nodes.any(
      (n) => downstream.contains(n['id']) && n['kind'] == 'llm',
    )) {
      return const Text('Select a checkpoint after the last live model call.');
    }
    return Wrap(
      spacing: 8,
      children: [
        OutlinedButton(
          onPressed: c.busy ? null : () => branch(node),
          child: const Text('Continue from here'),
        ),
        FilledButton(
          onPressed: c.busy
              ? null
              : () => editText(
                  'Replace checkpoint output',
                  event['data']['output'],
                  (value) => branch(node, replacement: value),
                  max: 8000,
                  actionLabel: 'Run branch',
                ),
          child: const Text('Edit output and branch'),
        ),
        PopupMenuButton<String>(
          enabled: !c.busy,
          tooltip: 'Inject a failure in the new run',
          onSelected: (id) => branch(node, failAt: id),
          itemBuilder: (_) => [
            for (final id in downstream)
              PopupMenuItem(
                value: id as String,
                child: Text(c.nodes.firstWhere((n) => n['id'] == id)['label']),
              ),
          ],
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Simulate failure'),
          ),
        ),
      ],
    );
  }

  static const destinations = {
    'Overview': Icons.dashboard_outlined,
    'Studio': Icons.account_tree_outlined,
    'Playground': Icons.forum_outlined,
    'Executions': Icons.history,
    'Debugger': Icons.bug_report_outlined,
    'Tokens': Icons.toll_outlined,
    'Compare': Icons.compare_arrows,
  };
  @override
  void initState() {
    super.initState();
    demoInput = input.text;
    c.init();
  }

  @override
  void dispose() {
    playback?.cancel();
    input.dispose();
    c.dispose();
    super.dispose();
  }

  Future<void> playground() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Workflow Studio'),
                ),
              ),
              Expanded(child: widget.playground),
            ],
          ),
        ),
      ),
    ),
  );
  Future<bool> confirm(String title, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> editText(
    String title,
    String initial,
    ValueChanged<String> apply, {
    int max = 1000,
    String actionLabel = 'Apply',
  }) async {
    var draft = initial;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLength: max,
          minLines: 1,
          maxLines: 5,
          onChanged: (s) => draft = s,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, draft),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    if (value != null && value.trim().isNotEmpty) apply(value.trim());
  }

  Widget inspector() {
    final n = c.node;
    if (n == null) {
      if (section == 'Tokens') {
        var removed = 0;
        var saved = 0;
        for (final e in c.events) {
          final d = e['data'] as Map<String, dynamic>?;
          if (d != null) {
            removed += (d['removed_lines'] as num?)?.toInt() ?? 0;
            saved += (d['estimated_tokens_saved'] as num?)?.toInt() ?? 0;
          }
        }
        return UsageAnalyticsView(
          studioRemovedLines: removed,
          studioSavedTokens: saved,
        );
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            c.selectedEdge == null
                ? 'Select a node or connection'
                : "Connection: ${c.selectedEdge!['source']} ? ${c.selectedEdge!['target']}",
          ),
          if (c.selectedEdge != null)
            TextButton(
              onPressed: c.busy ? null : c.removeSelected,
              child: const Text('Remove connection'),
            ),
        ],
      );
    }
    final config = n['kind'] == 'prompt'
        ? 'template'
        : (n['kind'] == 'validate' || n['kind'] == 'condition')
        ? 'required_text'
        : null;
    final evidence = c.events.take(c.cursor).where((e) => e['node'] == n['id']);
    if (section == 'Tokens') {
      var removed = 0;
      var saved = 0;
      for (final e in c.events) {
        final d = e['data'] as Map<String, dynamic>?;
        if (d != null) {
          removed += (d['removed_lines'] as num?)?.toInt() ?? 0;
          saved += (d['estimated_tokens_saved'] as num?)?.toInt() ?? 0;
        }
      }
      return UsageAnalyticsView(
        studioRemovedLines: removed,
        studioSavedTokens: saved,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Icon(Icons.tune, size: 17),
            const SizedBox(width: 8),
            Text('Inspector', style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
        const Divider(height: 28),
        Text(
          kindNames[n['kind']] ?? '',
          style: Theme.of(context).textTheme.labelMedium,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(n['label']),
          trailing: const Icon(Icons.edit_outlined, size: 16),
          enabled: !c.busy,
          onTap: () => editText(
            'Node label',
            n['label'],
            (s) => c.edit((_) {
              n['label'] = s;
            }),
            max: 80,
          ),
        ),
        Text(registry[n['kind']]!.description),
        if (n['kind'] == 'deduplicate')
          const Text(
            'Strategy: exact lines. History selection and token budgets are unavailable in simulation.',
          ),
        if (config != null)
          OutlinedButton(
            onPressed: c.busy
                ? null
                : () => editText(
                    config == 'template' ? 'Prompt template' : 'Required text',
                    n[config],
                    (s) {
                      if (config == 'template' &&
                          '{input}'.allMatches(s).length != 1) {
                        setState(
                          () => c.error =
                              'Enter exactly one {input} placeholder.',
                        );
                        return;
                      }
                      c.edit((_) => n[config] = s);
                    },
                    max: config == 'template' ? 1000 : 100,
                  ),
            child: Text(n[config]),
          ),
        if (n['kind'] == 'condition')
          const Text(
            'Outputs true when the input contains the required text, otherwise false.',
          ),
        if (n['kind'] == 'mock_llm') ...[
          for (final entry in const {
            'Provider': 'Local simulation',
            'System and user prompts': 'Use an upstream prompt template',
            'Model': 'Deterministic simulator',
            'Temperature': 'Fixed',
            'Max tokens': 'No provider call',
            'Retry limit': '0',
          }.entries)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                const {
                  'Overview': 'Home',
                  'Studio': 'Workflow Studio',
                  'Playground': 'AI chat',
                  'Executions': 'Run history',
                  'Debugger': 'Debugger',
                  'Tokens': 'Token usage',
                  'Compare': 'Compare',
                }[entry.key]!,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: section == entry.key
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
              subtitle: Text(entry.value),
            ),
          DropdownButtonFormField<int>(
            key: ValueKey(c.timeoutSeconds),
            initialValue: c.timeoutSeconds,
            decoration: const InputDecoration(labelText: 'Run timeout'),
            items: [
              for (final value in [1, 5, 10, 20, 30])
                DropdownMenuItem(value: value, child: Text('$value seconds')),
            ],
            onChanged: c.busy
                ? null
                : (v) => setState(() => c.timeoutSeconds = v!),
          ),
        ],
        const Divider(),
        Text('Node trace', style: Theme.of(context).textTheme.titleSmall),
        if (evidence.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('Run the graph to inspect this step.'),
          ),
        for (final e in evidence)
          for (final entry in (e['data'] as Map).entries)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText('${entry.key}\n${entry.value}'),
            ),
      ],
    );
  }

  Widget runConsole() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (c.events.isNotEmpty)
        TraceDeck(
          c: c,
          playing: playing,
          toggle: toggleReplay,
          seek: scrub,
          speed: speed,
          cycle: () => setState(
            () => speed = speed == 1
                ? 2
                : speed == 2
                ? .5
                : 1,
          ),
        ),
      ListTile(
        dense: true,
        title: Text('Execution console  ·  ${c.events.length} events'),
        trailing: Icon(console ? Icons.expand_more : Icons.expand_less),
        onTap: () => setState(() => console = !console),
      ),
      if (console && c.validated)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Workflow validated'),
        ),
      if (console && c.error != null) Text(c.error!),
      if (console && c.events.isNotEmpty) ...[
        Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: Text('Run  ${c.runId}', overflow: TextOverflow.ellipsis),
            ),
            DropdownButton<String>(
              value: filter,
              items: [
                for (final f in [
                  'All',
                  'running',
                  'completed',
                  'failed',
                  'skipped',
                  'cancelled',
                ])
                  DropdownMenuItem(value: f, child: Text(f)),
              ],
              onChanged: (f) => setState(() => filter = f!),
            ),
          ],
        ),
        SizedBox(
          height: 68,
          child: ListView(
            reverse: true,
            children: [
              for (final e
                  in c.events
                      .take(c.cursor)
                      .toList()
                      .reversed
                      .where((e) => filter == 'All' || e['status'] == filter))
                InkWell(
                  onTap: () {
                    if (e['node'] != null) c.select(e['node']);
                    showDialog(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: Text(
                          "${e['node'] ?? 'Execution'} ? ${e['status']}",
                        ),
                        scrollable: true,
                        content: SelectableText(
                          const JsonEncoder.withIndent('  ').convert(e),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 2,
                    ),
                    child: Text(
                      "${e['at']}   ${e['node'] ?? 'Execution'}   ${e['status']}   ${e['data']['reason'] ?? ''}",
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ],
  );
  Widget toolbar() => Wrap(
    spacing: 4,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      TextButton(
        onPressed: c.busy ? null : () => c.action(c.save),
        child: const Text('Save'),
      ),
      OutlinedButton(
        onPressed: c.busy
            ? null
            : () => c.action(() async {
                await c.api.call('validate', method: 'POST', body: c.graph);
                c.validated = true;
              }),
        child: const Text('Validate'),
      ),
      FilledButton.icon(
        onPressed: c.busy
            ? null
            : () => editText(
                'Workflow input',
                input.text,
                (s) {
                  input.text = s;
                  runWithTrace(s);
                },
                max: 8000,
                actionLabel: 'Run',
              ),
        icon: const Icon(Icons.play_arrow, size: 18),
        label: const Text('Run'),
      ),
      if (c.running)
        TextButton(onPressed: c.cancel, child: const Text('Cancel run')),
      PopupMenuButton<String>(
        tooltip: 'Workflow actions',
        enabled: !c.busy,
        onSelected: fileAction,
        itemBuilder: (_) => [
          for (final label in [
            'Create workflow',
            'Duplicate workflow',
            'Import JSON',
            'Export JSON',
            'Autosave',
            'Delete workflow',
          ])
            PopupMenuItem(
              value: label,
              enabled: label != 'Delete workflow' || c.workflowId != null,
              child: Text(
                label == 'Autosave'
                    ? 'Autosave: ${c.autosave ? 'on' : 'off'}'
                    : label,
              ),
            ),
        ],
      ),
      PopupMenuButton<Json>(
        tooltip: 'Open workflow',
        enabled: !c.busy,
        itemBuilder: (_) => [
          const PopupMenuItem(value: {}, child: Text('New example')),
          for (final w in c.library)
            PopupMenuItem(
              value: w,
              child: Text("${w['name']} · v${w['version']}"),
            ),
        ],
        onSelected: (w) async {
          if (!c.dirty ||
              await confirm('Discard unsaved changes?', 'Discard')) {
            await c.action(() => w.isEmpty ? c.example() : c.load(w));
          }
        },
      ),
      IconButton(
        tooltip: 'Undo',
        onPressed: c.canUndo && !c.busy ? () => c.restore(true) : null,
        icon: const Icon(Icons.undo),
      ),
      IconButton(
        tooltip: 'Redo',
        onPressed: c.canRedo && !c.busy ? () => c.restore(false) : null,
        icon: const Icon(Icons.redo),
      ),
    ],
  );
  Widget historyView() => c.history.isEmpty
      ? const Center(child: Text('Run a simulation to record its execution.'))
      : ListView(
          children: [
            for (final r in c.history)
              ListTile(
                leading: Icon(Icons.timeline, color: statusColor(r['status'])),
                title: Text('Run · ${r['status']}'),
                subtitle: Text("${r['created']}  /  v${r['version']}"),
                trailing: IconButton(
                  tooltip: 'Delete trace',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: c.busy
                      ? null
                      : () async {
                          if (await confirm(
                            'Delete this recorded execution?',
                            'Delete',
                          )) {
                            await c.action(() async {
                              await c.api.call(
                                "runs/${r['id']}",
                                method: 'DELETE',
                              );
                              await c.refreshLists();
                              if (c.runId == r['id']) {
                                c.events = [];
                                c.cursor = 0;
                                c.runId = null;
                              }
                            });
                          }
                        },
                ),
                onTap: c.busy
                    ? null
                    : () async {
                        if (c.dirty &&
                            !await confirm(
                              'Discard unsaved changes and open trace?',
                              'Open',
                            )) {
                          return;
                        }
                        await c.action(() => c.replay(r['id']));
                        if (mounted && c.error == null) {
                          setState(() {
                            section = 'Studio';
                            console = false;
                            showGuide = false;
                          });
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => canvas.currentState?.fit(),
                          );
                        }
                      },
              ),
          ],
        );
  void navigate(String next) {
    playback?.cancel();
    if (next == 'Playground') {
      playground();
      return;
    }
    setState(() => section = next);
    if (['Executions', 'Overview', 'Compare'].contains(next)) {
      c.action(c.refreshLists);
    }
  }

  Widget navigation(bool drawer) => ListView(
    padding: const EdgeInsets.all(8),
    children: [
      for (final entry in destinations.entries) ...[
        if (entry.key == 'Overview' || entry.key == 'Executions')
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 24, 0, 10),
            child: Text(
              entry.key == 'Overview' ? 'WORKSPACE' : 'ANALYSIS',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ListTile(
          dense: true,
          minLeadingWidth: 20,
          horizontalTitleGap: 8,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          selected: section == entry.key,
          selectedTileColor: night
              ? const Color(0xff203b62)
              : Theme.of(context).colorScheme.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          leading: Icon(entry.value, size: 19),
          title: Text(
            const {
              'Overview': 'Home',
              'Studio': 'Workflow Studio',
              'Playground': 'AI chat',
              'Executions': 'Run history',
              'Debugger': 'Debugger',
              'Tokens': 'Token usage',
              'Compare': 'Compare',
            }[entry.key]!,
            style: TextStyle(
              fontSize: 14,
              fontWeight: section == entry.key
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
          onTap: () {
            if (drawer) Navigator.pop(context);
            navigate(entry.key);
          },
        ),
      ],
    ],
  );

  Widget palette({bool sheet = false}) => ListView(
    padding: const EdgeInsets.all(10),
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(8, 4, 8, 10),
        child: Text(
          'Add a step',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      for (final kind in registry.keys)
        Draggable<String>(
          data: kind,
          maxSimultaneousDrags:
              sheet || c.busy || ['input', 'output', 'approval'].contains(kind)
              ? 0
              : 1,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            elevation: 3,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(kindNames[kind]!),
            ),
          ),
          child: ListTile(
            dense: true,
            minLeadingWidth: 20,
            horizontalTitleGap: 8,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: Icon(
              kindIcons[kind],
              size: 19,
              color: night ? stepTint(kind) : accent,
            ),
            title: Text(kindNames[kind]!),
            subtitle: Text(
              kind == 'approval'
                  ? 'Preview only · ${registry[kind]!.description}'
                  : registry[kind]!.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            enabled: !c.busy && kind != 'approval',
            onTap: () {
              if (sheet) Navigator.pop(context);
              if (kind == 'input' || kind == 'output') {
                c.select(c.nodes.firstWhere((n) => n['kind'] == kind)['id']);
              } else {
                c.addNode(kind);
              }
            },
          ),
        ),
    ],
  );

  Widget editor(bool wide) => Row(
    children: [
      if (wide) ...[
        SizedBox(width: 216, child: palette()),
        const VerticalDivider(width: 1),
      ],
      Expanded(
        child: GraphCanvas(
          key: canvas,
          replaying: playing,
          controller: c,
          inspect: () {
            if (!wide) {
              showModalBottomSheet(
                context: context,
                showDragHandle: true,
                builder: (_) => ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => inspector(),
                ),
              );
            }
          },
        ),
      ),
      if (wide) ...[
        const VerticalDivider(width: 1),
        SizedBox(width: 258, child: inspector()),
      ],
    ],
  );

  Widget detail(String name, String value) =>
      ListTile(title: Text(name), subtitle: SelectableText(value));

  Widget studioGuide(bool mobile) => Container(
    width: double.infinity,
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      children: [
        Icon(
          Icons.account_tree_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Build an AI workflow, one step at a time',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 3),
              Text(
                mobile
                    ? 'Choose a step, connect the dots, then tap Run.'
                    : 'Each card does one job. Follow the arrows, select a card to edit it, then run the workflow.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Hide getting started guide',
          onPressed: () => setState(() => showGuide = false),
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    ),
  );

  Widget report() {
    if (section == 'Overview') {
      return StudioHome(controller: c, open: openHomeItem, navigate: navigate);
    }
    final ids = c.history.map((r) => r['id'] as String).toList();
    String? pick(String? id, int fallback) =>
        ids.contains(id) ? id : (ids.length > fallback ? ids[fallback] : null);
    Widget comparison(String label, String? id, ValueChanged<String?> change) {
      final run = c.history.where((r) => r['id'] == id).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('$label$id'),
            initialValue: id,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [
              for (final r in c.history)
                DropdownMenuItem(
                  value: r['id'] as String,
                  child: Text(
                    "${r['created']} · v${r['version']}",
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: change,
          ),
          if (run != null)
            detail(
              'Recorded outcome',
              "${run['status']} · workflow ${run['workflow_id']} · version ${run['version']}",
            ),
        ],
      );
    }

    if (section == 'Tokens') {
      var removed = 0;
      var saved = 0;
      for (final e in c.events) {
        final d = e['data'] as Map<String, dynamic>?;
        if (d != null) {
          removed += (d['removed_lines'] as num?)?.toInt() ?? 0;
          saved += (d['estimated_tokens_saved'] as num?)?.toInt() ?? 0;
        }
      }
      return UsageAnalyticsView(
        studioRemovedLines: removed,
        studioSavedTokens: saved,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(section, style: Theme.of(context).textTheme.headlineSmall),
        if (section == 'Debugger') ...[
          if (c.events.isEmpty)
            const Text(
              'Run a simulation or open a recorded execution to inspect its steps.',
            ),
          if (c.events.isNotEmpty) ...[
            SelectableText('Run ${c.runId}'),
            if (c.events.first['data']['parent'] != null)
              SelectableText(
                "Branched from ${c.events.first['data']['parent']} at ${c.events.first['data']['checkpoint']}",
              ),
            const Text(
              'Select a completed node to reuse its output in a new run.',
            ),
          ],
          for (final (i, e) in c.events.indexed)
            ListTile(
              selected: c.cursor == i + 1,
              title: Text(
                "${i + 1}. ${e['node'] ?? 'Execution'} · ${e['status']}",
              ),
              subtitle: c.cursor == i + 1
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          const JsonEncoder.withIndent('  ').convert(e['data']),
                        ),
                        if (e['node'] != null && e['status'] == 'completed')
                          checkpointActions(e),
                      ],
                    )
                  : null,
              onTap: c.busy ? null : () => c.seek(i + 1),
            ),
        ],
        if (section == 'Compare') ...[
          if (ids.length < 2)
            const Text(
              'Record two executions to compare their versions and outcomes.',
            )
          else ...[
            comparison(
              'First execution',
              pick(leftRun, 1),
              (id) => setState(() {
                leftRun = id;
                comparisonResult = null;
              }),
            ),
            const SizedBox(height: 16),
            comparison(
              'Second execution',
              pick(rightRun, 0),
              (id) => setState(() {
                rightRun = id;
                comparisonResult = null;
              }),
            ),
            FilledButton(
              onPressed: c.busy
                  ? null
                  : () {
                      leftRun = pick(leftRun, 1);
                      rightRun = pick(rightRun, 0);
                      compareRuns();
                    },
              child: const Text('Compare node results'),
            ),
            if (comparisonResult != null) ...[
              Text("${comparisonResult!['changed']} steps changed"),
              for (final row in comparisonResult!['rows'])
                ExpansionTile(
                  leading: Icon(
                    row['changed']
                        ? Icons.change_circle_outlined
                        : Icons.check_circle_outline,
                  ),
                  title: Text(row['label']),
                  subtitle: Text("${row['before']} to ${row['after']}"),
                  children: [
                    for (final side in ['old', 'new'])
                      detail(
                        side == 'old' ? 'First result' : 'Second result',
                        const JsonEncoder.withIndent('  ').convert(row[side]),
                      ),
                  ],
                ),
            ],
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width;
      final wide = width >= 1040 && panels,
          mobile = width < 760,
          studio = section == 'Studio';
      final available = c.graph != null;
      Widget controls() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: toolbar(),
      );
      return Focus(
        autofocus: true,
        onKeyEvent: shortcut,
        child: Scaffold(
          drawer: mobile
              ? Drawer(child: SafeArea(child: navigation(true)))
              : null,
          appBar: AppBar(
            toolbarHeight: 68,
            titleSpacing: mobile ? 0 : 18,
            title: Row(
              children: [
                InkWell(
                  onTap: () => navigate('Overview'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.hub_rounded,
                        size: 29,
                        color: night ? mint : accent,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        'Nexus AI',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.8,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!mobile) const SizedBox(width: 38),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        disabledForegroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant,
                      ),
                      onPressed: !studio || !available || c.busy
                          ? null
                          : () => editText(
                              'Workflow name',
                              c.graph!['name'],
                              (v) => c.edit((g) => g['name'] = v),
                              max: 80,
                            ),
                      child: Text(
                        studio
                            ? (c.graph?['name'] ?? 'Workflow Studio')
                            : section,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              if (!mobile && studio && available) controls(),
              IconButton(
                tooltip: night ? 'Light mode' : 'Dark mode',
                onPressed: widget.toggleTheme,
                icon: Icon(
                  night ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (studio && available && mobile) controls(),
                if (c.error != null)
                  ListTile(
                    title: Text(c.error!),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => c.error = null),
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: Row(
                    children: [
                      if (!mobile)
                        SizedBox(
                          width: width >= 1140 ? 196 : 164,
                          child: ColoredBox(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            child: navigation(false),
                          ),
                        ),
                      Expanded(
                        child: !studio
                            ? (section == 'Executions'
                                  ? historyView()
                                  : report())
                            : !available
                            ? Center(
                                child: c.busy
                                    ? const CircularProgressIndicator()
                                    : TextButton(
                                        onPressed: c.init,
                                        child: const Text('Reconnect'),
                                      ),
                              )
                            : Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      children: [
                                        if (!wide)
                                          TextButton.icon(
                                            icon: const Icon(Icons.add),
                                            label: const Text('Add a step'),
                                            onPressed: () =>
                                                showModalBottomSheet(
                                                  context: context,
                                                  showDragHandle: true,
                                                  builder: (_) =>
                                                      palette(sheet: true),
                                                ),
                                          ),
                                        if (width >= 1040)
                                          IconButton(
                                            tooltip: "Toggle panels",
                                            icon: const Icon(
                                              Icons.view_sidebar_outlined,
                                            ),
                                            onPressed: () => setState(
                                              () => panels = !panels,
                                            ),
                                          ),
                                        const Spacer(),
                                        Flexible(
                                          child: Text(
                                            "${c.nodes.any((n) => n['kind'] == 'llm') ? 'Live AI' : 'Mock mode'} · ${c.version == 0 ? 'Draft' : 'v${c.version}'}${c.dirty ? ' · Unsaved' : ''}",
                                            style: TextStyle(
                                              color: night ? mint : accent,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (showGuide) studioGuide(mobile),
                                  Expanded(child: editor(wide)),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
                if (studio && available) ...[
                  const Divider(height: 1),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .32,
                    ),
                    child: SingleChildScrollView(child: runConsole()),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
