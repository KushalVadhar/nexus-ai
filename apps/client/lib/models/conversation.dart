import 'package:uuid/uuid.dart';

String _id() => const Uuid().v4();

class Turn {
  Turn(this.role, this.content, {String? id, this.stopped = false})
    : id = id ?? _id();
  final String id, role, content;
  final bool stopped;
  Map<String, String> get wire => {'role': role, 'content': content};
  Map<String, dynamic> toJson() => {
    'id': id,
    ...wire,
    if (stopped) 'stopped': true,
  };
  factory Turn.restore(dynamic data) {
    if (data
        case {'id': String id, 'role': String role, 'content': String content}
        when id.isNotEmpty &&
            ['user', 'assistant'].contains(role) &&
            content.isNotEmpty) {
      return Turn(role, content, id: id, stopped: data['stopped'] == true);
    }
    throw const FormatException();
  }
}

class Conversation {
  Conversation({String? id, this.title = 'New conversation', List<Turn>? turns})
    : id = id ?? _id(),
      turns = turns ?? [];
  final String id;
  String title;
  final List<Turn> turns;
  bool pending = false;
  String preview = '';
  String? error;
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'turns': turns};
  factory Conversation.restore(dynamic data) {
    if (data case {
      'id': String id,
      'title': String title,
      'turns': List turns,
    } when id.isNotEmpty && title.isNotEmpty) {
      final c = Conversation(
        id: id,
        title: title,
        turns: turns.map(Turn.restore).toList(),
      );
      if (c.turns.lastOrNull?.role == 'user') {
        c.error = 'This request was interrupted. Retry to continue.';
      }
      return c;
    }
    throw const FormatException();
  }
}
