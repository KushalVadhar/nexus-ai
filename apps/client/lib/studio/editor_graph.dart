import 'dart:ui';
import 'package:flutter/material.dart' show IconData, Icons;
import 'studio_api.dart';

typedef NodeSpec = ({
  String name,
  String description,
  IconData icon,
  Json defaults,
});
final Map<String, NodeSpec> registry = {
  'input': (
    name: 'User input',
    description: 'Receives the simulation input.',
    icon: Icons.input,
    defaults: {},
  ),
  'prompt': (
    name: 'Prompt template',
    description: 'Substitutes the incoming text into one {input} placeholder.',
    icon: Icons.notes,
    defaults: {'template': 'Inspect:\n{input}'},
  ),
  'mock_llm': (
    name: 'LLM request',
    description: 'Produces a deterministic review locally.',
    icon: Icons.memory,
    defaults: {},
  ),
  'llm': (
    name: 'Live LLM request',
    description:
        'Calls the configured backend AI provider with token budget accounting.',
    icon: Icons.bolt,
    defaults: {},
  ),
  'deduplicate': (
    name: 'Context optimizer',
    description: 'Keeps the first occurrence of each exact line.',
    icon: Icons.filter_alt_outlined,
    defaults: {},
  ),
  'condition': (
    name: 'Conditional branch',
    description:
        'Checks whether incoming text contains the expected value. True and false ports route its Boolean text.',
    icon: Icons.call_split,
    defaults: {'required_text': 'TODO'},
  ),
  'transform': (
    name: 'Data transformer',
    description: 'Formats JSON with sorted keys and two-space indentation.',
    icon: Icons.transform,
    defaults: {},
  ),
  'validate': (
    name: 'Output validator',
    description: 'Fails when the required text is absent.',
    icon: Icons.rule,
    defaults: {'required_text': 'Mock review'},
  ),
  'approval': (
    name: 'Human approval',
    description:
        'Unavailable in simulation. Durable pause and resume are required.',
    icon: Icons.how_to_reg,
    defaults: {},
  ),
  'output': (
    name: 'Final output',
    description: 'Records the final result.',
    icon: Icons.output,
    defaults: {},
  ),
};
final kindNames = {for (final e in registry.entries) e.key: e.value.name};
final kindIcons = {for (final e in registry.entries) e.key: e.value.icon};

Offset nodePosition(Json n, int i) {
  final p = n['position'];
  return p == null
      ? Offset(48, 32 + i * 120.0)
      : Offset((p['x'] as num).toDouble(), (p['y'] as num).toDouble());
}

Json coordinates(Offset p) => {
  'x': p.dx.clamp(-100000, 100000),
  'y': p.dy.clamp(-100000, 100000),
};

String? connectionError(
  List<Json> nodes,
  List<Json> edges,
  String source,
  String target,
  String outlet,
) {
  final kinds = {for (final n in nodes) n['id']: n['kind']};
  if (!kinds.containsKey(source) || !kinds.containsKey(target)) {
    return 'Select an existing node.';
  }
  if (source == target) return 'A node cannot connect to itself.';
  if (kinds[source] == 'output' || kinds[target] == 'input') {
    return 'Connect an output port to an input port.';
  }
  if (outlet != 'out' &&
      !(kinds[source] == 'condition' && ['true', 'false'].contains(outlet))) {
    return 'Incompatible output port.';
  }
  final children = <String, List<String>>{};
  for (final edge in edges) {
    if (edge['source'] == source && edge['target'] == target) {
      return 'These nodes are already connected.';
    }
    (children[edge['source']] ??= []).add(edge['target']);
  }
  final seen = <String>{}, stack = [target];
  while (stack.isNotEmpty) {
    final id = stack.removeLast();
    if (id == source) return 'This connection would create a cycle.';
    if (seen.add(id)) stack.addAll(children[id] ?? []);
  }
  return null;
}

Map<String, Offset> layeredLayout(List<Json> nodes, List<Json> edges) {
  final degree = {for (final n in nodes) n['id'] as String: 0};
  final children = <String, List<String>>{}, levels = <String, int>{};
  for (final e in edges) {
    degree[e['target']] = degree[e['target']]! + 1;
    (children[e['source']] ??= []).add(e['target']);
  }
  final queue = [
    for (final k in degree.keys)
      if (degree[k] == 0) k,
  ];
  for (var i = 0; i < queue.length; i++) {
    final id = queue[i], level = levels[id] ?? 0;
    for (final child in children[id] ?? <String>[]) {
      if ((levels[child] ?? 0) <= level) levels[child] = level + 1;
      if ((degree[child] = degree[child]! - 1) == 0) queue.add(child);
    }
  }
  final slots = <int, int>{}, positions = <String, Offset>{};
  for (final n in nodes) {
    final id = n['id'] as String,
        level = levels[id] ?? 0,
        slot = slots[level] ?? 0;
    positions[id] = Offset(48 + slot * 248.0, 32 + level * 136.0);
    slots[level] = slot + 1;
  }
  return positions;
}
