import 'dart:convert';
import 'package:http/http.dart' as http;
import 'chat_api.dart';

class BudgetStatusModel {
  const BudgetStatusModel({
    required this.dailyTokenBudget,
    required this.tokensConsumedToday,
    required this.tokensReservedToday,
    required this.tokensRemaining,
    required this.percentageConsumed,
    required this.warningThresholdPct,
    required this.warningTriggered,
    required this.budgetExceeded,
    required this.requestsToday,
    required this.requestsPerDayLimit,
    required this.requestsPerMinuteLimit,
    required this.nextResetAt,
    required this.secondsUntilReset,
  });

  final int dailyTokenBudget;
  final int tokensConsumedToday;
  final int tokensReservedToday;
  final int tokensRemaining;
  final double percentageConsumed;
  final double warningThresholdPct;
  final bool warningTriggered;
  final bool budgetExceeded;
  final int requestsToday;
  final int requestsPerDayLimit;
  final int requestsPerMinuteLimit;
  final String nextResetAt;
  final int secondsUntilReset;

  factory BudgetStatusModel.fromJson(Map<String, dynamic> j) =>
      BudgetStatusModel(
        dailyTokenBudget: (j['daily_token_budget'] as num).toInt(),
        tokensConsumedToday: (j['tokens_consumed_today'] as num).toInt(),
        tokensReservedToday: (j['tokens_reserved_today'] as num).toInt(),
        tokensRemaining: (j['tokens_remaining'] as num).toInt(),
        percentageConsumed: (j['percentage_consumed'] as num).toDouble(),
        warningThresholdPct: (j['warning_threshold_pct'] as num).toDouble(),
        warningTriggered: j['warning_triggered'] as bool,
        budgetExceeded: j['budget_exceeded'] as bool,
        requestsToday: (j['requests_today'] as num).toInt(),
        requestsPerDayLimit: (j['requests_per_day_limit'] as num).toInt(),
        requestsPerMinuteLimit: (j['requests_per_minute_limit'] as num).toInt(),
        nextResetAt: j['next_reset_at'] as String,
        secondsUntilReset: (j['seconds_until_reset'] as num).toInt(),
      );
}

class DailyUsagePointModel {
  const DailyUsagePointModel({
    required this.day,
    required this.requests,
    required this.successfulRequests,
    required this.failedRequests,
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.tokensSaved,
  });

  final String day;
  final int requests;
  final int successfulRequests;
  final int failedRequests;
  final int inputTokens;
  final int outputTokens;
  final int totalTokens;
  final int tokensSaved;

  factory DailyUsagePointModel.fromJson(Map<String, dynamic> j) =>
      DailyUsagePointModel(
        day: j['day'] as String,
        requests: (j['requests'] as num).toInt(),
        successfulRequests: (j['successful_requests'] as num).toInt(),
        failedRequests: (j['failed_requests'] as num).toInt(),
        inputTokens: (j['input_tokens'] as num).toInt(),
        outputTokens: (j['output_tokens'] as num).toInt(),
        totalTokens: (j['total_tokens'] as num).toInt(),
        tokensSaved: (j['tokens_saved'] as num).toInt(),
      );
}

class BreakdownItemModel {
  const BreakdownItemModel({
    required this.key,
    required this.requests,
    required this.totalTokens,
    required this.inputTokens,
    required this.outputTokens,
    required this.tokensSaved,
  });

  final String key;
  final int requests;
  final int totalTokens;
  final int inputTokens;
  final int outputTokens;
  final int tokensSaved;

  factory BreakdownItemModel.fromJson(Map<String, dynamic> j) =>
      BreakdownItemModel(
        key: j['key'] as String,
        requests: (j['requests'] as num).toInt(),
        totalTokens: (j['total_tokens'] as num).toInt(),
        inputTokens: (j['input_tokens'] as num).toInt(),
        outputTokens: (j['output_tokens'] as num).toInt(),
        tokensSaved: (j['tokens_saved'] as num).toInt(),
      );
}

class UsageSummaryModel {
  const UsageSummaryModel({
    required this.range,
    required this.totalRequests,
    required this.successfulRequests,
    required this.failedRequests,
    required this.totalTokens,
    required this.inputTokens,
    required this.outputTokens,
    required this.providerMeasuredTokens,
    required this.estimatedTokens,
    required this.simulatedTokens,
    required this.totalTokensSaved,
    required this.avgLatencyMs,
    required this.budget,
    required this.dailySeries,
    required this.byWorkflow,
    required this.byProvider,
    this.estimatedCostUsd,
  });

  final String range;
  final int totalRequests;
  final int successfulRequests;
  final int failedRequests;
  final int totalTokens;
  final int inputTokens;
  final int outputTokens;
  final int providerMeasuredTokens;
  final int estimatedTokens;
  final int simulatedTokens;
  final int totalTokensSaved;
  final double avgLatencyMs;
  final double? estimatedCostUsd;
  final BudgetStatusModel budget;
  final List<DailyUsagePointModel> dailySeries;
  final List<BreakdownItemModel> byWorkflow;
  final List<BreakdownItemModel> byProvider;

  factory UsageSummaryModel.fromJson(Map<String, dynamic> j) =>
      UsageSummaryModel(
        range: j['range'] as String,
        totalRequests: (j['total_requests'] as num).toInt(),
        successfulRequests: (j['successful_requests'] as num).toInt(),
        failedRequests: (j['failed_requests'] as num).toInt(),
        totalTokens: (j['total_tokens'] as num).toInt(),
        inputTokens: (j['input_tokens'] as num).toInt(),
        outputTokens: (j['output_tokens'] as num).toInt(),
        providerMeasuredTokens: (j['provider_measured_tokens'] as num).toInt(),
        estimatedTokens: (j['estimated_tokens'] as num).toInt(),
        simulatedTokens: (j['simulated_tokens'] as num).toInt(),
        totalTokensSaved: (j['total_tokens_saved'] as num).toInt(),
        avgLatencyMs: (j['avg_latency_ms'] as num).toDouble(),
        estimatedCostUsd: (j['estimated_cost_usd'] as num?)?.toDouble(),
        budget: BudgetStatusModel.fromJson(j['budget'] as Map<String, dynamic>),
        dailySeries: (j['daily_series'] as List)
            .map(
              (e) => DailyUsagePointModel.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
        byWorkflow: (j['by_workflow'] as List)
            .map((e) => BreakdownItemModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        byProvider: (j['by_provider'] as List)
            .map((e) => BreakdownItemModel.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class UsageApi {
  UsageApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<UsageSummaryModel> fetchSummary(String range) async {
    final uri = apiEndpoint(
      'usage/summary',
    ).replace(queryParameters: {'range': range});
    final res = await _client.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw ChatFailure('Failed to load usage summary (${res.statusCode}).');
    }
    return UsageSummaryModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<BudgetStatusModel> updateDailyBudget(int dailyTokenBudget) async {
    final uri = apiEndpoint('usage/budget');
    final res = await _client
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'daily_token_budget': dailyTokenBudget}),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw ChatFailure('Failed to update budget (${res.statusCode}).');
    }
    return BudgetStatusModel.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }
}
