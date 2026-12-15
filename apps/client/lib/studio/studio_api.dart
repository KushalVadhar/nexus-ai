import 'dart:convert';
import 'package:http/http.dart' as http;
import '../data/chat_api.dart';

typedef Json = Map<String, dynamic>;

class StudioApi {
  final client = http.Client();
  void close() => client.close();
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, String>? query,
  }) async {
    final uri = apiEndpoint('studio/$path').replace(queryParameters: query);
    final req = http.Request(method, uri);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final response = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 12)),
    );
    if (response.statusCode == 204) return null;
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode >= 400) {
      final detail = value['detail'];
      throw ChatFailure(
        detail is String
            ? detail
            : detail is List && detail.isNotEmpty
            ? detail.first['msg'].toString()
            : 'Request failed (${response.statusCode})',
      );
    }
    return value;
  }

  Stream<Json> events(String id, {int after = 0}) async* {
    final response = await client.send(
      http.Request(
        'GET',
        apiEndpoint(
          'studio/runs/$id/events',
        ).replace(queryParameters: {'after': '$after'}),
      ),
    );
    if (response.statusCode != 200) {
      throw const ChatFailure('Could not open execution events.');
    }
    await for (final line
        in response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .timeout(const Duration(seconds: 40))) {
      if (line.startsWith('data: ')) {
        yield jsonDecode(line.substring(6)) as Json;
      }
    }
  }
}

String errorText(Object e) => e is ChatFailure
    ? e.message
    : e is FormatException
    ? 'Invalid JSON: ${e.message}'
    : 'Studio API unavailable. Check the backend connection.';
