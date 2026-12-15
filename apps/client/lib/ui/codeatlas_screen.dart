import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../data/chat_api.dart';

class CodeAtlasScreen extends StatefulWidget {
  const CodeAtlasScreen({super.key, this.client});
  final http.Client? client;

  @override
  State<CodeAtlasScreen> createState() => _CodeAtlasScreenState();
}

class _CodeAtlasScreenState extends State<CodeAtlasScreen> {
  late final http.Client _client = widget.client ?? http.Client();
  final _pathCtrl = TextEditingController(text: 'apps/api/main.py');
  final _codeCtrl = TextEditingController(
    text:
        'from fastapi import FastAPI\napp = FastAPI()\n\ndef health():\n    return {"status": "ok"}\n',
  );
  final _questionCtrl = TextEditingController();
  bool _consent = false;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _analysis;
  Map<String, dynamic>? _answer;

  @override
  void dispose() {
    _pathCtrl.dispose();
    _codeCtrl.dispose();
    _questionCtrl.dispose();
    super.dispose();
  }

  Future<void> _analyze() async {
    final path = _pathCtrl.text.trim();
    if (path.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _answer = null;
    });
    try {
      final res = await _client
          .post(
            apiEndpoint('codeatlas/analyze'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'files': {path: _codeCtrl.text},
            }),
          )
          .timeout(const Duration(seconds: 10));
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode >= 400) {
        throw ChatFailure(
          data is Map && data['detail'] is String
              ? data['detail'] as String
              : 'Analysis failed (${res.statusCode}).',
        );
      }
      if (!mounted) return;
      setState(() {
        _analysis = data as Map<String, dynamic>;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  Future<void> _ask() async {
    final q = _questionCtrl.text.trim();
    final path = _pathCtrl.text.trim();
    if (q.isEmpty || path.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _client
          .post(
            apiEndpoint('codeatlas/ask'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'files': {path: _codeCtrl.text},
              'question': q,
              'consent_to_send_to_provider': _consent,
            }),
          )
          .timeout(const Duration(seconds: 25));
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode >= 400) {
        throw ChatFailure(
          data is Map && data['detail'] is String
              ? data['detail'] as String
              : 'Question failed (${res.statusCode}).',
        );
      }
      if (!mounted) return;
      setState(() {
        _answer = data as Map<String, dynamic>;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'CodeAtlas (Deterministic MVP)',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        const Text(
          'Static analysis runs locally without executing code. External AI Q&A requires explicit consent.',
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _pathCtrl,
          decoration: const InputDecoration(
            labelText: 'Relative file path',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _codeCtrl,
          maxLines: 6,
          minLines: 3,
          decoration: const InputDecoration(
            labelText: 'Source file content',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _analyze,
              icon: const Icon(Icons.account_tree_outlined),
              label: const Text('Analyze Static Structure'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        if (_analysis != null) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Verified Static Analysis (${_analysis!['relationship_source']})',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text('Languages: ${_analysis!['languages']}'),
                  Text('Entry points: ${_analysis!['entry_points']}'),
                  const SizedBox(height: 8),
                  for (final f in (_analysis!['files'] as List))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${f['path']} (${f['language']})'),
                      subtitle: Text(
                        '${f['lines']} lines · imports: ${f['imports']} · classes: ${f['classes']} · functions: ${f['functions']}',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI-Assisted Codebase Q&A',
                  style: theme.textTheme.titleMedium,
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _consent,
                  onChanged: (v) => setState(() => _consent = v ?? false),
                  title: const Text(
                    'I consent to sending compact static context to the configured AI provider',
                  ),
                ),
                TextField(
                  controller: _questionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ask about this code',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busy ? null : _ask,
                  child: const Text('Ask CodeAtlas'),
                ),
                if (_answer != null) ...[
                  const Divider(),
                  Text(
                    'Source: ${_answer!['relationship_source']}',
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(height: 6),
                  SelectableText(_answer!['answer'] as String),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
