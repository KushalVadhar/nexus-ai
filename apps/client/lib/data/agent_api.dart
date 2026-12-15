import 'dart:convert';
import 'package:http/http.dart' as http;
import 'chat_api.dart';

class AgentStepModel {
  const AgentStepModel({
    required this.stepIndex,
    required this.stage,
    required this.title,
    required this.status,
    this.toolName,
    required this.inputSummary,
    required this.outputSummary,
    required this.tokensUsed,
    required this.durationMs,
  });

  final int stepIndex;
  final String stage;
  final String title;
  final String status;
  final String? toolName;
  final String inputSummary;
  final String outputSummary;
  final int tokensUsed;
  final double durationMs;

  factory AgentStepModel.fromJson(Map<String, dynamic> j) => AgentStepModel(
    stepIndex: (j['step_index'] as num).toInt(),
    stage: j['stage'] as String,
    title: j['title'] as String,
    status: j['status'] as String,
    toolName: j['tool_name'] as String?,
    inputSummary: (j['input_summary'] as String?) ?? '',
    outputSummary: (j['output_summary'] as String?) ?? '',
    tokensUsed: (j['tokens_used'] as num?)?.toInt() ?? 0,
    durationMs: (j['duration_ms'] as num?)?.toDouble() ?? 0.0,
  );
}

class AgentRunModel {
  const AgentRunModel({
    required this.id,
    required this.goal,
    this.workflow = 'software_dev',
    required this.status,
    required this.maxSteps,
    required this.maxTokens,
    required this.tokensUsed,
    required this.requireApproval,
    required this.steps,
    this.finalOutput,
    this.error,
  });

  final String id;
  final String goal;
  final String workflow;
  final String status;
  final int maxSteps;
  final int maxTokens;
  final int tokensUsed;
  final bool requireApproval;
  final String? finalOutput;
  final String? error;
  final List<AgentStepModel> steps;

  bool get isTerminal =>
      status == 'completed' || status == 'failed' || status == 'cancelled';

  factory AgentRunModel.fromJson(Map<String, dynamic> j) => AgentRunModel(
    id: j['id'] as String,
    goal: j['goal'] as String,
    workflow: (j['workflow'] as String?) ?? 'software_dev',
    status: j['status'] as String,
    maxSteps: (j['max_steps'] as num).toInt(),
    maxTokens: (j['max_tokens'] as num).toInt(),
    tokensUsed: (j['tokens_used'] as num).toInt(),
    requireApproval: j['require_approval'] as bool? ?? false,
    finalOutput: j['final_output'] as String?,
    error: j['error'] as String?,
    steps: ((j['steps'] as List?) ?? const [])
        .map((e) => AgentStepModel.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

class AgentApi {
  AgentApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<AgentRunModel> startRun({
    required String goal,
    String codeContext = '',
    String workflow = 'software_dev',
    int maxSteps = 5,
    int maxTokens = 4000,
    bool requireApproval = false,
  }) async {
    final res = await _client
        .post(
          apiEndpoint('agent/runs'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'goal': goal,
            'code_context': codeContext,
            'workflow': workflow,
            'max_steps': maxSteps,
            'max_tokens': maxTokens,
            'require_approval': requireApproval,
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) {
      throw ChatFailure('Failed to start agent (${res.statusCode}).');
    }
    return AgentRunModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<AgentRunModel> fetchRun(String id) async {
    final res = await _client
        .get(apiEndpoint('agent/runs/$id'))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw ChatFailure('Failed to fetch agent run (${res.statusCode}).');
    }
    return AgentRunModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<AgentRunModel> approveRun(String id, bool approved) async {
    final res = await _client
        .post(
          apiEndpoint('agent/runs/$id/approve'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'approved': approved}),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) {
      throw ChatFailure('Failed to submit approval (${res.statusCode}).');
    }
    return AgentRunModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<AgentRunModel> cancelRun(String id) async {
    final res = await _client
        .post(apiEndpoint('agent/runs/$id/cancel'))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) {
      throw ChatFailure('Failed to cancel agent (${res.statusCode}).');
    }
    return AgentRunModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<AgentRunModel> retryRun(String id) async {
    final res = await _client
        .post(apiEndpoint('agent/runs/$id/retry'))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) {
      throw ChatFailure('Failed to retry agent (${res.statusCode}).');
    }
    return AgentRunModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }
}
