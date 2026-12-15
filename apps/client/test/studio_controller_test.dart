import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_client/studio/studio_api.dart';
import 'package:nexus_client/studio/studio_controller.dart';

class RecordedApi extends StudioApi {
  final paths = <String>[];
  @override
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, String>? query,
  }) async {
    paths.add('$method $path');
    return {
      'workflow_id': 'workflow',
      'version': 2,
      'graph': {
        'name': 'Saved version',
        'nodes': [
          {'id': 'source', 'kind': 'input', 'label': 'Original'},
        ],
        'edges': [],
      },
      'events': [
        {'node': 'source', 'status': 'running'},
        {'node': 'source', 'status': 'completed'},
      ],
    };
  }
}

class ReconnectingApi extends StudioApi {
  final cursors = <int>[];
  @override
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, String>? query,
  }) async {
    if (method == 'POST') {
      return path == 'workflows'
          ? {'id': 'graph', 'version': 1}
          : {'id': 'run'};
    }
    return [];
  }

  @override
  Stream<Json> events(String id, {int after = 0}) async* {
    cursors.add(after);
    if (after == 0) {
      yield {'seq': 3, 'node': 'input', 'status': 'running'};
      throw Exception('connection interrupted');
    }
    yield {'seq': 3, 'node': 'input', 'status': 'running'};
    yield {'seq': 5, 'node': 'input', 'status': 'completed'};
    yield {'seq': 8, 'node': null, 'status': 'completed'};
  }
}

void main() {
  test(
    'stream reconnect resumes from recorded sequence and ignores duplicates',
    () async {
      final api = ReconnectingApi(), c = StudioController(api);
      addTearDown(c.dispose);
      c.createDraft();
      await c.run('sample');
      expect(c.error, isNull);
      expect(api.cursors, [0, 3]);
      expect(c.events.map((e) => e['seq']), [3, 5, 8]);
      expect(c.statuses['input'], 'completed');
      expect(c.running, isFalse);
    },
  );
  test(
    'history projects events at the cursor and edits detach the recording',
    () async {
      final api = RecordedApi();
      final controller = StudioController(api);
      addTearDown(controller.dispose);
      await controller.replay('recording');
      expect(controller.statuses['source'], 'completed');
      controller.seek(1);
      expect(controller.statuses['source'], 'running');
      controller.edit((graph) => graph['name'] = 'Edited');
      expect(controller.events, isEmpty);
      expect(controller.dirty, isTrue);
      controller.restore(true);
      expect(controller.graph!['name'], 'Saved version');
      controller.restore(false);
      expect(controller.graph!['name'], 'Edited');
      expect(api.paths, ['GET runs/recording']);
    },
  );
}
