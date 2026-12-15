import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/chat_api.dart';
import '../data/history_store.dart';
import '../models/conversation.dart';

class Workspace extends ChangeNotifier {
  Workspace(
    this.store, {
    Future<String> Function(Payload)? reply,
    ReplyStream? stream,
  }) : _customStream = stream != null || reply != null,
       replies =
           stream ??
           (reply == null
               ? streamReply
               : (messages, _) => Stream.fromFuture(reply(messages)));
  final HistoryStore store;
  final bool _customStream;
  final ReplyStream replies;
  final _requests = <Conversation, Completer<void>>{};
  final chats = <Conversation>[];
  late Conversation active;
  String optimizationMode = 'balanced';
  String? storageNotice;
  Future<void> saved = Future.value();

  Future<void> load() async {
    try {
      final raw = await store.read();
      if (raw != null) {
        final data = jsonDecode(raw);
        final history = (data['chats'] as List)
            .map(Conversation.restore)
            .toList();
        if (history.map((c) => c.id).toSet().length != history.length) {
          throw const FormatException();
        }
        chats.addAll(history);
        if (chats.isNotEmpty) {
          active = chats.firstWhere(
            (c) => c.id == data['active'],
            orElse: () => chats.first,
          );
        }
      }
    } catch (_) {
      storageNotice = 'Saved history could not be opened.';
    }
    if (chats.isEmpty) {
      active = Conversation();
      chats.add(active);
    }
    notifyListeners();
  }

  void _changed() {
    final snapshot = jsonEncode({'active': active.id, 'chats': chats});
    saved = saved.then((_) => store.write(snapshot)).catchError((Object e) {
      storageNotice = 'Could not save on this device.';
      notifyListeners();
    });
    notifyListeners();
  }

  void create() {
    active = Conversation();
    chats.insert(0, active);
    _changed();
  }

  void select(Conversation c) {
    active = c;
    _changed();
  }

  void rename(Conversation c, String title) {
    if (title.trim().isEmpty) return;
    c.title = title.trim();
    _changed();
  }

  void remove(Conversation c) {
    _requests.remove(c)?.complete();
    chats.remove(c);
    if (chats.isEmpty) {
      create();
      return;
    }
    if (active == c) active = chats.first;
    _changed();
  }

  void clearAll() {
    for (final c in chats) {
      _requests.remove(c)?.complete();
    }
    chats.clear();
    active = Conversation();
    chats.add(active);
    _changed();
  }

  Future<void> send(String text, {String? workflow}) async {
    final c = active;
    final content = text.trim();
    if (content.isEmpty ||
        content.length > 8000 ||
        c.pending ||
        c.error != null) {
      return;
    }
    if (c.turns.isEmpty && c.title == 'New conversation') {
      c.title = String.fromCharCodes(content.runes.take(44));
    }
    c.turns.add(Turn('user', content));
    await _request(c, workflow: workflow);
  }

  Future<void> retry(Conversation c) async {
    if (c.error != null && !c.pending) await _request(c);
  }

  Future<void> regenerate(Conversation c) async {
    if (c.pending || c.turns.length < 2) return;
    if (c.turns.last.role != 'assistant') return;
    c.turns.removeLast();
    c.error = null;
    await _request(c);
  }

  Future<void> editAndResend(
    Conversation c,
    Turn userTurn,
    String newContent,
  ) async {
    final trimmed = newContent.trim();
    if (c.pending || trimmed.isEmpty || trimmed.length > 8000) return;
    final idx = c.turns.indexOf(userTurn);
    if (idx < 0 || userTurn.role != 'user') return;
    c.turns.removeRange(idx, c.turns.length);
    c.turns.add(Turn('user', trimmed));
    c.error = null;
    await _request(c);
  }

  void stop(Conversation c) {
    final request = _requests.remove(c);
    if (request == null) return;
    request.complete();
    if (c.preview.trim().isNotEmpty) {
      c.turns.add(Turn('assistant', c.preview, stopped: true));
    } else {
      c.error = 'Reply stopped. Retry to generate it again.';
    }
    c.preview = '';
    c.pending = false;
    _changed();
  }

  Future<void> _request(Conversation c, {String? workflow}) async {
    final request = Completer<void>();
    _requests[c] = request;
    c.pending = true;
    c.error = null;
    _changed();
    final context = Payload.empty(growable: true);
    var length = 0;
    for (final turn in c.turns.reversed.take(20)) {
      length += turn.content.length;
      if (length > 32000) break;
      context.insert(0, turn.wire);
    }
    try {
      final stream = _customStream
          ? replies(context, request.future)
          : streamReply(
              context,
              request.future,
              conversationId: c.id,
              workflow: workflow,
              optimize: true,
              optimizationMode: optimizationMode,
            );
      await for (final chunk in stream) {
        if (_requests[c] != request) return;
        c.preview += chunk;
        notifyListeners();
      }
      if (_requests[c] != request) return;
      if (c.preview.trim().isEmpty) {
        throw const ChatFailure('The API returned an empty reply.');
      }
      c.turns.add(Turn('assistant', c.preview));
    } on ChatFailure catch (e) {
      if (_requests[c] == request) c.error = e.message;
    } catch (_) {
      if (_requests[c] == request) {
        c.error = 'Could not reach the API. Check your connection and retry.';
      }
    } finally {
      if (_requests[c] == request) {
        _requests.remove(c);
        c.preview = '';
        c.pending = false;
        _changed();
      }
    }
  }
}
