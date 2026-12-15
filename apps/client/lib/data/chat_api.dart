import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef Payload = List<Map<String, String>>;

Uri apiEndpoint(String route) {
  const override = String.fromEnvironment('API_BASE_URL');
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final base = override.isNotEmpty
      ? override
      : android && kDebugMode
      ? 'http://10.0.2.2:8000'
      : 'http://localhost:8000';
  final uri = Uri.tryParse(base);
  if (uri == null ||
      !uri.hasAuthority ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const ChatFailure('Check the API_BASE_URL build setting.');
  }
  if (!kDebugMode &&
      uri.scheme != 'https' &&
      !(kIsWeb && ['localhost', '127.0.0.1'].contains(uri.host))) {
    throw const ChatFailure('Set an HTTPS API_BASE_URL for this build.');
  }
  return uri.replace(
    path: '${uri.path.replaceFirst(RegExp(r'/$'), '')}/$route',
  );
}

void _log(String message) {
  if (kDebugMode) debugPrint('Nexus API $message');
}

Future<bool> isMockProvider() async {
  try {
    final uri = apiEndpoint('health');
    final response = await http.get(uri).timeout(const Duration(seconds: 5));
    _log('GET $uri -> ${response.statusCode}');
    return response.statusCode == 200 &&
        jsonDecode(response.body)['provider'] == 'mock';
  } catch (_) {
    return false;
  }
}

Future<String> requestReply(Payload messages) async {
  final uri = apiEndpoint('chat');
  _log('POST $uri');
  late final http.Response response;
  try {
    response = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'messages': messages}),
        )
        .timeout(const Duration(seconds: 35));
  } on TimeoutException {
    _log('timeout $uri');
    throw const ChatFailure('The API timed out.');
  } on http.ClientException catch (error) {
    _log('transport error at $uri: ${error.message}');
    throw ChatFailure('Cannot connect to ${uri.authority}.');
  } on StateError catch (error) {
    _log('request blocked at $uri: ${error.message}');
    throw const ChatFailure(
      'Connection blocked. Check the API URL and HTTPS settings.',
    );
  }
  _log('POST $uri -> ${response.statusCode}');
  dynamic data;
  try {
    data = jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw ChatFailure('Unexpected API response (HTTP ${response.statusCode}).');
  }
  if (response.statusCode != 200) {
    throw ChatFailure(
      data is Map && data['detail'] is String
          ? data['detail']
          : 'API rejected the request (HTTP ${response.statusCode}).',
    );
  }
  if (data case {
    'role': 'assistant',
    'content': String content,
  } when content.trim().isNotEmpty) {
    return content;
  }
  throw const ChatFailure('The API returned an invalid reply.');
}

typedef ReplyStream =
    Stream<String> Function(Payload messages, Future<void> abort);

Stream<String> streamReply(
  Payload messages,
  Future<void> abort, {
  String? conversationId,
  String? workflow,
  bool optimize = true,
  String optimizationMode = 'balanced',
}) async* {
  final uri = apiEndpoint('chat/stream');
  final client = http.Client();
  final body = <String, dynamic>{
    'messages': messages,
    'optimize': optimize,
    'optimization_mode': optimizationMode,
    'conversation_id': ?conversationId,
    'workflow': ?workflow,
  };
  final request = http.AbortableRequest('POST', uri, abortTrigger: abort)
    ..headers['Content-Type'] = 'application/json'
    ..body = jsonEncode(body);
  try {
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 35));
    _log('POST $uri -> ${response.statusCode}');
    if (response.statusCode != 200) {
      throw ChatFailure(
        'API rejected the request (HTTP ${response.statusCode}).',
      );
    }
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines.timeout(const Duration(seconds: 35))) {
      final event = jsonDecode(line);
      if (event case {'done': true}) return;
      if (event case {'error': String message}) throw ChatFailure(message);
      if (event case {'delta': String text}) {
        yield text;
      } else {
        throw const ChatFailure('The API returned an invalid stream.');
      }
    }
    throw const ChatFailure('Reply interrupted. Retry your message.');
  } on TimeoutException {
    throw const ChatFailure('The API timed out.');
  } on http.ClientException catch (error) {
    _log('transport error at $uri: ${error.message}');
    throw ChatFailure('Cannot connect to ${uri.authority}.');
  } finally {
    client.close();
  }
}

class ChatFailure implements Exception {
  const ChatFailure(this.message);
  final String message;
}
