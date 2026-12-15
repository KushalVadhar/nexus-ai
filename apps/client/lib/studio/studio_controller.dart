import 'dart:convert';
import 'dart:async';
import 'dart:ui';
import 'package:uuid/uuid.dart';
import 'editor_graph.dart';
import 'package:flutter/foundation.dart';
import 'studio_api.dart';

class StudioController extends ChangeNotifier {
  StudioController(this.api);
  final StudioApi api;
  final selection = <String>{};
  Json? selectedEdge;
  Timer? _autosave;
  bool autosave = false;
  void scheduleSave() {
    _autosave?.cancel();
    if (autosave && dirty) {
      _autosave = Timer(const Duration(seconds: 2), () {
        if (busy) {
          scheduleSave();
        } else if (dirty) {
          action(save);
        }
      });
    }
  }

  void draft(Json data) {
    _open(jsonDecode(jsonEncode(data)) as Json, null, 0);
    dirty = true;
    scheduleSave();
    notifyListeners();
  }

  void createDraft() => draft({
    'schema_version': 1,
    'name': 'Untitled workflow',
    'nodes': [
      {'id': 'input', 'kind': 'input', 'label': 'User input'},
      {'id': 'output', 'kind': 'output', 'label': 'Final output'},
    ],
    'edges': [
      {'source': 'input', 'target': 'output'},
    ],
  });
  void duplicate() {
    final copy = jsonDecode(jsonEncode(graph)) as Json;
    final name = copy['name'] as String;
    copy['name'] = "${name.substring(0, name.length.clamp(0, 75))} copy";
    draft(copy);
  }

  void addNode(String kind, {Offset? at}) {
    if (kind == 'approval' || kind == 'input' || kind == 'output' || busy) {
      return;
    }
    final id = 'node_${const Uuid().v4().substring(0, 8)}';
    final spec = registry[kind]!;
    final index = nodes.indexWhere((n) => n['id'] == selected);
    final start = index < 0 ? Offset.zero : nodePosition(nodes[index], index);
    edit((g) {
      g['nodes'].add({
        'id': id,
        'kind': kind,
        'label': spec.name,
        ...spec.defaults,
        'position': coordinates(at ?? (start + const Offset(244, 64))),
      });
      _selectOnly(id);
    });
  }

  void connect(String from, String to, String outlet) {
    final problem = connectionError(nodes, edges, from, to, outlet);
    if (problem != null) {
      error = problem;
      notifyListeners();
      return;
    }
    edit(
      (g) => g['edges'].add({'source': from, 'target': to, 'outlet': outlet}),
    );
  }

  void move(Map<String, Offset> positions) {
    if (positions.isEmpty) return;
    edit((g) {
      for (final n in nodes) {
        final p = positions[n['id']];
        if (p != null) n['position'] = coordinates(p);
      }
    });
  }

  void autoLayout() => move(layeredLayout(nodes, edges));
  void removeSelected() {
    if (selectedEdge != null) {
      edit((g) => g['edges'].remove(selectedEdge));
      selectedEdge = null;
      notifyListeners();
      return;
    }
    if (selection.isEmpty) return;
    if (nodes.any(
      (n) =>
          selection.contains(n['id']) &&
          ['input', 'output'].contains(n['kind']),
    )) {
      error =
          'Keep the input and final output. Select intermediate nodes to delete.';
      notifyListeners();
      return;
    }
    edit((g) {
      g['edges'].removeWhere(
        (e) =>
            selection.contains(e['source']) || selection.contains(e['target']),
      );
      g['nodes'].removeWhere((n) => selection.contains(n['id']));
      _selectOnly(nodes.first['id']);
    });
  }

  void _selectOnly(String id) {
    selected = id;
    selection
      ..clear()
      ..add(id);
    selectedEdge = null;
  }

  void selectEdge(Json edge) {
    selection.clear();
    selected = null;
    selectedEdge = edge;
    notifyListeners();
  }

  Json? graph;
  String? workflowId, selected, runId, error;
  int version = 0, cursor = 0;
  bool validated = false;
  int timeoutSeconds = 10;
  bool busy = false, running = false, dirty = false, closed = false;
  List<Json> library = [], history = [], events = [];
  List<Json> get nodes => List<Json>.from(graph?['nodes'] ?? []);
  List<Json> get edges => List<Json>.from(graph?['edges'] ?? []);
  Json? get node => nodes.where((n) => n['id'] == selected).firstOrNull;
  Map<String, String> get statuses => {
    for (final e in events.take(cursor))
      if (e['node'] != null) e['node']: e['status'],
  };
  final _undo = <String>[], _redo = <String>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  @override
  void notifyListeners() {
    if (!closed) super.notifyListeners();
  }

  @override
  void dispose() {
    _autosave?.cancel();
    closed = true;
    api.close();
    super.dispose();
  }

  Future<void> action(Future<void> Function() fn) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await fn();
    } catch (e) {
      error = errorText(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> refreshLists() async {
    library = List<Json>.from(await api.call('workflows'));
    history = List<Json>.from(await api.call('runs'));
  }

  Future<void> init() => action(() async {
    await refreshLists();
    if (library.isEmpty) {
      await example();
    } else {
      await load(library.first);
    }
  });
  void _open(Json data, String? id, int revision) {
    graph = data;
    workflowId = id;
    version = revision;
    _selectOnly(nodes.first['id']);
    _undo.clear();
    _redo.clear();
    dirty = false;
    _clearRun();
  }

  void _clearRun() {
    validated = false;
    events = [];
    cursor = 0;
    runId = null;
  }

  Future<void> example() async => _open(await api.call('example'), null, 0);
  Future<void> load(Json item) async => _open(
    await api.call('workflows/${item['id']}/${item['version']}'),
    item['id'],
    item['version'],
  );
  void select(String id, {bool multiple = false}) {
    if (multiple) {
      if (!selection.add(id)) selection.remove(id);
      selected = selection.lastOrNull;
      selectedEdge = null;
    } else {
      _selectOnly(id);
    }
    notifyListeners();
  }

  void seek(int value) {
    cursor = value;
    notifyListeners();
  }

  void edit(void Function(Json graph) change) {
    if (busy || graph == null) return;
    _undo.add(jsonEncode(graph));
    if (_undo.length > 40) _undo.removeAt(0);
    _redo.clear();
    change(graph!);
    dirty = true;
    error = null;
    scheduleSave();
    _clearRun();
    notifyListeners();
  }

  void restore(bool undo) {
    final from = undo ? _undo : _redo, to = undo ? _redo : _undo;
    if (busy || from.isEmpty) return;
    to.add(jsonEncode(graph));
    graph = jsonDecode(from.removeLast());
    _selectOnly(nodes.first['id']);
    dirty = true;
    error = null;
    scheduleSave();
    _clearRun();
    notifyListeners();
  }

  Future<void> save() async {
    if (workflowId != null && !dirty) return;
    final response = await api.call(
      workflowId == null ? 'workflows' : 'workflows/$workflowId',
      method: workflowId == null ? 'POST' : 'PUT',
      query: workflowId == null ? null : {'base': '$version'},
      body: graph,
    );
    workflowId = response['id'];
    version = response['version'];
    dirty = false;
    await refreshLists();
  }

  Future<void> run(String input) => action(() async {
    await save();
    final response = await api.call(
      'runs',
      method: 'POST',
      body: {
        'workflow_id': workflowId,
        'version': version,
        'input': input,
        'timeout_seconds': timeoutSeconds,
      },
    );
    await _follow(response);
  });

  Future<void> branch(String node, {String? replacement, String? failAt}) =>
      action(() async {
        final response = await api.call(
          'runs/$runId/branches',
          method: 'POST',
          body: {
            'node': node,
            'timeout_seconds': timeoutSeconds,
            'replacement': ?replacement,
            'fail_at': ?failAt,
          },
        );
        await _follow(response);
      });

  Future<void> _follow(Json response) async {
    validated = true;
    runId = response['id'];
    events = [];
    cursor = 0;
    running = true;
    notifyListeners();
    try {
      int last = 0;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await for (final event in api.events(runId!, after: last)) {
            if (closed) return;
            if (event['seq'] <= last) continue;
            last = event['seq'];
            events.add(event);
            cursor = events.length;
            notifyListeners();
            if (event['node'] == null && event['status'] != 'running') return;
          }
        } catch (_) {
          if (closed) return;
          if (attempt == 2) rethrow;
        }
      }
      throw StateError('Event stream interrupted');
    } finally {
      running = false;
      if (!closed) await refreshLists();
    }
  }

  Future<void> cancel() async {
    try {
      await api.call('runs/$runId/cancel', method: 'POST');
    } catch (e) {
      error = errorText(e);
      notifyListeners();
    }
  }

  Future<void> replay(String id) async {
    final data = await api.call('runs/$id');
    _open(data['graph'], data['workflow_id'], data['version']);
    runId = id;
    events = List<Json>.from(data['events']);
    cursor = events.length;
  }
}
