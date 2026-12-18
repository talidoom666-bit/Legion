import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

/// Only model-visible text and provider-reported usage, never credentials,
/// provider diagnostics, or private reasoning.
class Reply {
  const Reply(this.text, {this.input, this.output, this.finishReason});
  final String text;
  final int? input;
  final int? output;
  final String? finishReason;
}

class EngineException implements Exception {
  const EngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DiscussionTurn {
  const DiscussionTurn(this.text, {this.next, this.stop = false});
  final String text;
  final String? next;
  final bool stop;
}

/// Only a final standalone instruction can route a subsequent turn.
/// The caller must validate the ID against the chat's current participants.
DiscussionTurn parseDiscussion(String raw) {
  final text = raw.trim();
  final match = RegExp(
    r'(?:^|\n)[ \t]*\[\[(STOP|NEXT:[ \t]*([A-Za-z0-9_-]{1,80}))\]\][ \t]*$',
  ).firstMatch(text);
  if (match == null) return DiscussionTurn(text);
  return DiscussionTurn(
    text.substring(0, match.start).trimRight(),
    next: match.group(2),
    stop: match.group(1) == 'STOP',
  );
}

/// Rough conservative estimate, not the provider's billable-token count.
int estimateInputTokens(List<Map<String, String>> messages) => messages.fold(
  32,
  (sum, msg) => sum + 16 + utf8.encode(msg['content'] ?? '').length,
);

double projectedCost(
  int input,
  int output,
  num inputPerMillion,
  num outputPerMillion,
) => (input * inputPerMillion + output * outputPerMillion) / 1000000;

class CompletionRequest {
  const CompletionRequest(this.url, this.headers, this.body);
  final Uri url;
  final Map<String, String> headers;
  final Map<String, Object?> body;
}

bool _isCompatible(String p) =>
    const {'compatible', 'openai', 'aitunnel', 'deepseek', ''}.contains(p);

String _provider(Map agent) =>
    (agent['provider'] ?? 'compatible').toString().toLowerCase();

bool isAitunnelDeepSeek(String model) {
  final id = model.trim().toLowerCase();
  final short = id.startsWith('deepseek/')
      ? id.substring('deepseek/'.length)
      : id;
  return RegExp(
    r'^deepseek-(v4(?:[.\-]|$)|(?:flash|pro)(?:[.\-]|$))',
  ).hasMatch(short);
}

/// Build a fresh request with bounded output and no tool access. Native
/// adapters on their standard hosts pin credentials to that host; custom
/// compatible endpoints are explicitly selected by the user.
CompletionRequest buildCompletionRequest(
  Map agent,
  List<Map<String, String>> messages,
  String key,
  int maxTokens,
) {
  final provider = _provider(agent);
  final model = (agent['model'] ?? '').toString().trim();
  if (model.isEmpty || model.length > 200) {
    throw const EngineException('Укажи название модели в настройках агента.');
  }
  key = key.trim();
  if (key.isEmpty ||
      key.length > 8192 ||
      key.codeUnits.any((unit) => unit < 33 || unit > 126)) {
    throw const EngineException('Проверь API-ключ в настройках агента.');
  }
  if (maxTokens < 1 || maxTokens > 8192) {
    throw const EngineException(
      'Лимит ответа должен быть от 1 до 8192 токенов.',
    );
  }
  final defaults = switch (provider) {
    'anthropic' => 'https://api.anthropic.com/v1',
    'gemini' => 'https://generativelanguage.googleapis.com/v1beta',
    'aitunnel' => 'https://api.aitunnel.ru/v1',
    'deepseek' => 'https://api.deepseek.com',
    _ => 'https://api.openai.com/v1',
  };
  if (!_isCompatible(provider) &&
      !const {'anthropic', 'gemini'}.contains(provider)) {
    throw const EngineException('Неизвестный тип подключения.');
  }
  final endpoint = (agent['endpoint'] ?? '').toString().trim();
  final base = Uri.tryParse(endpoint.isEmpty ? defaults : endpoint);
  if (base == null ||
      base.scheme != 'https' ||
      !base.hasAuthority ||
      base.host.isEmpty ||
      base.authority.contains('@') ||
      base.hasQuery ||
      base.hasFragment) {
    throw const EngineException(
      'Укажи HTTPS-адрес API без логина, параметров и фрагмента.',
    );
  }
  if ((provider == 'anthropic' && base.host != 'api.anthropic.com') ||
      (provider == 'gemini' &&
          base.host != 'generativelanguage.googleapis.com')) {
    throw const EngineException(
      'Выбери официальный адрес API для этого подключения.',
    );
  }
  final system = <String>[];
  final conversation = <Map<String, String>>[];
  for (final m in messages) {
    final content = m['content']?.trim() ?? '';
    if (content.isEmpty) continue;
    if (m['role'] == 'system' || m['role'] == 'developer') {
      system.add(content);
    } else {
      conversation.add({
        'role': m['role'] == 'assistant' ? 'assistant' : 'user',
        'content': content,
      });
    }
  }
  if (conversation.isEmpty) {
    throw const EngineException('Нет сообщения для отправки.');
  }
  final basePath = base.path.replaceFirst(RegExp(r'/+$'), '');
  final headers = <String, String>{
    'content-type': 'application/json; charset=utf-8',
    'accept': 'application/json',
  };
  String path;
  Map<String, Object?> body;
  switch (provider) {
    case 'anthropic':
      path = basePath.endsWith('/messages') ? basePath : '$basePath/messages';
      headers['x-api-key'] = key;
      headers['anthropic-version'] = '2023-06-01';
      body = {
        'model': model,
        'max_tokens': maxTokens,
        if (system.isNotEmpty) 'system': system.join('\n\n'),
        'messages': conversation,
      };
      break;
    case 'gemini':
      final id = model.replaceFirst(RegExp(r'^models/'), '');
      if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(id)) {
        throw const EngineException('Неверное имя модели Gemini.');
      }
      path = '$basePath/models/$id:generateContent';
      headers['x-goog-api-key'] = key;
      body = {
        'generationConfig': {'maxOutputTokens': maxTokens},
        if (system.isNotEmpty)
          'systemInstruction': {
            'parts': [
              {'text': system.join('\n\n')},
            ],
          },
        'contents': [
          for (final m in conversation)
            {
              'role': m['role'] == 'assistant' ? 'model' : 'user',
              'parts': [
                {'text': m['content']},
              ],
            },
        ],
      };
      break;
    default:
      path = basePath.endsWith('/chat/completions')
          ? basePath
          : '$basePath/chat/completions';
      headers['authorization'] = 'Bearer $key';
      body = {
        'model': model,
        'messages': [
          if (system.isNotEmpty)
            {
              'role':
                  base.host == 'api.openai.com' &&
                      RegExp(r'^(gpt-[5-9]|o[1-9])').hasMatch(model)
                  ? 'developer'
                  : 'system',
              'content': system.join('\n\n'),
            },
          ...conversation,
        ],
        (agent['tokenParameter'] == 'max_completion_tokens' ||
                    base.host == 'api.openai.com')
                ? 'max_completion_tokens'
                : 'max_tokens':
            maxTokens,
        if (base.host == 'api.aitunnel.ru' &&
            base.port == 443 &&
            isAitunnelDeepSeek(model) &&
            agent['deepseekEffort'] != 'default')
          'reasoning': {'effort': 'low', 'exclude': true},
        'stream': false,
      };
  }
  return CompletionRequest(base.replace(path: path), headers, body);
}

Map _obj(dynamic x) => x is Map ? x : const {};
List _arr(dynamic x) => x is List ? x : const [];
dynamic _first(dynamic x) => _arr(x).isEmpty ? null : _arr(x).first;
int? _count(dynamic x) => x is int && x >= 0 ? x : null;
String _text(dynamic x) => x is String ? x : '';
int? _sumCounts(Iterable<dynamic> xs) {
  final counts = xs.map(_count).whereType<int>().toList();
  return counts.isEmpty ? null : counts.reduce((x, y) => x + y);
}

String _textBlocks(dynamic value) => _arr(value)
    .map(_obj)
    .where(
      (m) =>
          m['thought'] != true &&
          (m['type'] == null ||
              const {'text', 'output_text'}.contains(m['type'])),
    )
    .map((m) => _text(m['text']))
    .where((s) => s.isNotEmpty)
    .join('\n');

Reply decodeCompletion(Map agent, dynamic decoded) {
  final data = _obj(decoded);
  final usage = _obj(data['usage']);
  String text;
  int? input;
  int? output;
  String? finishReason;
  switch (_provider(agent)) {
    case 'anthropic':
      text = _textBlocks(data['content']);
      input = _sumCounts([
        usage['input_tokens'],
        usage['cache_creation_input_tokens'],
        usage['cache_read_input_tokens'],
      ]);
      output = _count(usage['output_tokens']);
      if (data['stop_reason'] == 'max_tokens') finishReason = 'length';
      break;
    case 'gemini':
      final candidate = _obj(_first(data['candidates']));
      if (candidate['finishReason'] == 'MAX_TOKENS') finishReason = 'length';
      text = _textBlocks(_obj(candidate['content'])['parts']);
      final usage = _obj(data['usageMetadata']);
      input = _count(usage['promptTokenCount']);
      output = _sumCounts([
        usage['candidatesTokenCount'],
        usage['thoughtsTokenCount'],
      ]);
      break;
    default:
      final choice = _obj(_first(data['choices']));
      final original = _obj(choice['message'])['content'];
      final reason = choice['finish_reason'];
      if (reason is String &&
          const {
            'length',
            'stop',
            'content_filter',
            'tool_calls',
          }.contains(reason)) {
        finishReason = reason;
      }
      text = original is String ? original : _textBlocks(original);
      input = _count(usage['prompt_tokens']);
      output = _count(usage['completion_tokens']);
  }
  text = text.trim();
  // Return usage even when there was no text (e.g. filtered output or all
  // tokens spent on reasoning). The caller can display an empty reply state.
  if (text.isEmpty && input == null && output == null && finishReason == null) {
    throw const EngineException(
      'API не вернуло текст ответа или счётчик токенов.',
    );
  }
  return Reply(text, input: input, output: output, finishReason: finishReason);
}

String _httpError(int status) => switch (status) {
  301 ||
  302 ||
  303 ||
  307 ||
  308 => 'API пытается перенаправить запрос. Укажи конечный HTTPS-адрес.',
  400 || 422 => 'API не приняло запрос. Проверь модель, адрес и лимит ответа.',
  401 =>
    'HTTP 401: API не приняло ключ. Проверь, что он действующий и от выбранного сервиса.',
  403 =>
    'HTTP 403: провайдер не разрешил запрос. Проверь доступ к модели, паузу и ограничения IP у ключа.',
  402 => 'Запрос не оплачен. Проверь баланс у провайдера.',
  404 => 'Модель или адрес API не найдены.',
  413 => 'Контекст запроса слишком большой.',
  429 => 'API ограничило запросы. Проверь квоту или попробуй позже.',
  >= 500 => 'Провайдер временно недоступен (HTTP $status).',
  _ => 'Запрос не выполнен (HTTP $status).',
};

const _timeout = Duration(seconds: 60);
const _maxBytes = 2 * 1024 * 1024;

Future<Reply> complete(
  Map agent,
  List<Map<String, String>> messages,
  String key,
  HttpClient client,
  int maxTokens,
) async {
  if (_provider(agent) == 'demo') {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final seed = (agent['name'] ?? '').toString().codeUnits.fold<int>(
      0,
      (a, b) => a + b,
    );
    final demo = [
      'У этого тезиса может быть контрпример. Что изменило бы твоё мнение?',
      'Я бы отделил наблюдение от его объяснения. Какие факты у нас есть?',
      'Похоже, вопрос зависит от определения. Начнём с того, что именно имеем в виду?',
    ][seed % 3];
    final control = messages.any(
      (m) => m['role'] == 'system' && (m['content'] ?? '').contains('[[STOP]]'),
    );
    return Reply(
      control
          ? '[Демо] Новых аргументов у меня нет.\n[[STOP]]'
          : '[Демо] $demo',
      input: 0,
      output: 0,
    );
  }
  final spec = buildCompletionRequest(agent, messages, key, maxTokens);
  final payload = utf8.encode(jsonEncode(spec.body));
  if (payload.length > _maxBytes) {
    throw const EngineException('Контекст запроса слишком большой.');
  }
  HttpClientRequest? request;
  try {
    final req = await client.postUrl(spec.url).timeout(_timeout);
    request = req;
    req.followRedirects = false;
    spec.headers.forEach((name, value) => req.headers.set(name, value));
    req.add(payload);
    final response = await req.close().timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final subscription = response.listen((_) {});
      await subscription.cancel();
      throw EngineException(_httpError(response.statusCode));
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_timeout)) {
      if (bytes.length + chunk.length > _maxBytes) {
        throw const EngineException('Провайдер вернул слишком большой ответ.');
      }
      bytes.add(chunk);
    }
    return decodeCompletion(agent, jsonDecode(utf8.decode(bytes.takeBytes())));
  } on EngineException {
    rethrow;
  } on TimeoutException {
    request?.abort();
    throw const EngineException('Провайдер не ответил вовремя.');
  } on FormatException {
    throw const EngineException(
      'Провайдер вернул ответ в неподдерживаемом формате.',
    );
  } on TlsException {
    throw const EngineException(
      'Не удалось проверить защищённое соединение с API.',
    );
  } on Exception {
    throw const EngineException(
      'Не удалось подключиться к API. Проверь адрес и сеть.',
    );
  }
}
