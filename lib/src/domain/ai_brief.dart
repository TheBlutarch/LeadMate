import 'dart:convert';

import '../models.dart';
import 'statuses.dart';
import 'templates.dart';

/// Daily AI brief: a prompt with today's due calls/texts to paste into any
/// chat AI, and a tolerant parser for the JSON it returns.
String buildAiPrompt({
  required String today,
  required String businessContext,
  required List<Task> tasks,
  required Lead Function(String id) leadOf,
  required List<Interaction> Function(String leadId) historyOf,
}) {
  final data = [
    for (final t in tasks)
      () {
        final l = leadOf(t.leadId!);
        return {
          'task_id': t.id,
          'current_task': t.type,
          'purpose': t.type == 'text' && t.template != null ? templateLabels[t.template] ?? '' : '',
          'due': t.dueDate,
          'name': l.name,
          'status': statusLabel(l.status),
          'interest': l.interest ?? '',
          'specialty': l.specialty ?? '',
          'location': l.location ?? '',
          'remember': l.memory ?? '',
          'history': [for (final i in historyOf(l.id)) '${i.interactionDate} ${i.label}${i.outcome != null ? ' (${i.outcome})' : ''}: ${i.summary}'],
        };
      }(),
  ];
  return '''You are helping me prepare today's sales follow-ups. Today is $today.

Business context:
${businessContext.trim().isEmpty ? '(none provided)' : businessContext}

For each task below, decide whether a call or a text is the better next step, then prepare it.
Rules:
- Use only facts from the history and notes. Do not invent details.
- Texts: short (under 60 words), warm, plain language, ready to send as-is.
- Calls: a short factual brief and one clear goal for the call.

Return ONLY a JSON array (no markdown, no commentary), one object per task, keeping task_id exactly as given:
[{"task_id":"exact id","recommended_channel":"call or text","exact_message":"ready-to-send text, or empty for a call","pre_call_brief":"short factual brief","call_goal":"one clear goal","next_best_action":"short action"}]

TASKS:
${const JsonEncoder.withIndent('  ').convert(data)}''';
}

/// Accepts what chat AIs actually return: code fences, a sentence before/after,
/// or {"tasks":[...]}.
List<Map<String, dynamic>>? parseAiJson(String text) {
  var s = text.trim().replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '').replaceFirst(RegExp(r'```\s*$'), '').trim();
  dynamic tryParse(String x) {
    try {
      return jsonDecode(x);
    } catch (_) {
      return null;
    }
  }

  dynamic v = tryParse(s);
  if (v == null) {
    final a = s.indexOf('['), b = s.lastIndexOf(']');
    if (a >= 0 && b > a) v = tryParse(s.substring(a, b + 1));
  }
  if (v == null) {
    final a = s.indexOf('{'), b = s.lastIndexOf('}');
    if (a >= 0 && b > a) v = tryParse(s.substring(a, b + 1));
  }
  if (v is Map) {
    final arr = v.values.whereType<List>();
    v = arr.isNotEmpty ? arr.first : (v['task_id'] != null ? [v] : null);
  }
  if (v is! List) return null;
  return v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
}
