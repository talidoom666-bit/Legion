import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../lib/engine.dart';

void main() {
  const prompt = [
    {'role': 'system', 'content': 'Роль'},
    {'role': 'user', 'content': 'Вопрос'},
    {'role': 'assistant', 'content': 'Ответ'},
    {'role': 'user', 'content': 'Продолжай'},
  ];
  test('AITunnel uses compatible routing without putting key in URL', () {
    final req = buildCompletionRequest(
      {
        'provider': 'compatible',
        'model': 'deepseek-v4-pro',
        'endpoint': 'https://api.aitunnel.ru/v1/',
      },
      prompt,
      'test-key',
      900,
    );
    expect(req.url.toString(), 'https://api.aitunnel.ru/v1/chat/completions');
    expect(req.headers['authorization'], 'Bearer test-key');
    expect(req.body['max_tokens'], 900);
    expect(req.body['messages'], prompt);
  });

  test(
    'AITunnel DeepSeek V4.1 Flash requests short private reasoning by default',
    () {
      final agent = {
        'provider': 'aitunnel',
        'model': 'deepseek-v4.1-flash-1214',
      };
      final request = buildCompletionRequest(agent, prompt, 'test-key', 2000);
      expect(request.body['reasoning'], {'effort': 'low', 'exclude': true});
      expect(request.body['max_tokens'], 2000);
      expect(
        buildCompletionRequest(
          {...agent, 'deepseekEffort': 'default'},
          prompt,
          'test-key',
          2000,
        ).body.containsKey('reasoning'),
        isFalse,
      );
      expect(
        buildCompletionRequest(
          {...agent, 'model': 'mistral-5-flash'},
          prompt,
          'test-key',
          2000,
        ).body.containsKey('reasoning'),
        isFalse,
      );
      expect(
        buildCompletionRequest(
          {...agent, 'endpoint': 'https://example.test/v1'},
          prompt,
          'test-key',
          2000,
        ).body.containsKey('reasoning'),
        isFalse,
      );
    },
  );

  test(
    'empty DeepSeek response preserves usage and finish reason, not hidden reasoning',
    () {
      final reply = decodeCompletion(
        {'provider': 'aitunnel'},
        {
          'choices': [
            {
              'finish_reason': 'length',
              'message': {'content': null, 'reasoning_content': 'hidden'},
            },
          ],
          'usage': {'prompt_tokens': 2426, 'completion_tokens': 2000},
        },
      );
      expect(reply.text, isEmpty);
      expect(reply.output, 2000);
      expect(reply.finishReason, 'length');
    },
  );

  test('official GPT API puts its limit in max_completion_tokens', () {
    final req = buildCompletionRequest(
      {'provider': 'openai', 'model': 'gpt-5'},
      prompt,
      'test-key',
      400,
    );
    expect(req.body['max_completion_tokens'], 400);
    expect((req.body['messages'] as List).first['role'], 'developer');
  });
  test('Anthropic separates system prompt and uses Messages API', () {
    final req = buildCompletionRequest(
      {'provider': 'anthropic', 'model': 'claude-test'},
      prompt,
      'test-key',
      400,
    );
    expect(req.url.toString(), 'https://api.anthropic.com/v1/messages');
    expect(req.headers['x-api-key'], 'test-key');
    expect(req.body['system'], 'Роль');
    expect((req.body['messages'] as List).length, 3);
    final reply = decodeCompletion(
      {'provider': 'anthropic'},
      {
        'content': [
          {'type': 'thinking', 'text': 'hidden'},
          {'type': 'text', 'text': 'visible'},
        ],
        'usage': {
          'input_tokens': 10,
          'output_tokens': 3,
          'cache_read_input_tokens': 20,
        },
      },
    );
    expect(reply.text, 'visible');
    expect(reply.input, 30);
    expect(reply.output, 3);
  });
  test('Gemini counts thinking tokens but does not expose thinking', () {
    final req = buildCompletionRequest(
      {'provider': 'gemini', 'model': 'models/gemini-test'},
      prompt,
      'key',
      400,
    );
    expect(req.url.path, '/v1beta/models/gemini-test:generateContent');
    expect(req.headers['x-goog-api-key'], 'key');
    final reply = decodeCompletion(
      {'provider': 'gemini'},
      {
        'candidates': [
          {
            'content': {
              'parts': [
                {'thought': true, 'text': 'hidden'},
                {'text': 'visible'},
              ],
            },
          },
        ],
        'usageMetadata': {
          'promptTokenCount': 11,
          'candidatesTokenCount': 4,
          'thoughtsTokenCount': 7,
        },
      },
    );
    expect(reply.text, 'visible');
    expect(reply.output, 11);
  });
  test(
    'insecure, credential-bearing and wrong native endpoints are rejected',
    () {
      for (final (provider, endpoint) in [
        ('compatible', 'http://example.test'),
        ('compatible', 'https://u:pw@example.test/v1'),
        ('compatible', 'https://example.test/v1?key=test'),
        ('anthropic', 'https://example.test/v1'),
        ('gemini', 'https://example.test/v1beta'),
      ]) {
        expect(
          () => buildCompletionRequest(
            {'provider': provider, 'endpoint': endpoint, 'model': 'any'},
            prompt,
            'test-key',
            20,
          ),
          throwsA(isA<EngineException>()),
        );
      }
    },
  );
  test(
    'discussion ignores inline directives and only routes the final line',
    () {
      expect(parseDiscussion('пример [[STOP]] здесь').stop, false);
      expect(parseDiscussion('Тезис.\n[[NEXT: agent-2]]').next, 'agent-2');
      expect(parseDiscussion('Тезис.\n[[STOP]]').text, 'Тезис.');
      expect(parseDiscussion('[[STOP]]').stop, true);
    },
  );
  test(
    'mocked compatible response counts usage and does not expose reasoning',
    () async {
      final client = _FakeClient(200, {
        'choices': [
          {
            'message': {'content': 'Реплика', 'reasoning_content': 'hidden'},
          },
        ],
        'usage': {'prompt_tokens': 17, 'completion_tokens': 8},
      });
      final reply = await complete(
        {'provider': 'compatible', 'model': 'test'},
        prompt,
        'test-key',
        client,
        400,
      );
      expect(reply.text, 'Реплика');
      expect(reply.output, 8);
      expect(client.request.followRedirects, false);
      expect(client.request.headers.fields['authorization'], 'Bearer test-key');
      expect(jsonDecode(utf8.decode(client.request.data))['stream'], false);
    },
  );
  test(
    'redirect never followed and provider errors do not display raw body',
    () async {
      final client = _FakeClient(307, {'error': 'private-context test-key'});
      await expectLater(
        complete(
          {'provider': 'compatible', 'model': 'test'},
          prompt,
          'test-key',
          client,
          400,
        ),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('перенаправить') &&
                !e.toString().contains('private-context') &&
                !e.toString().contains('test-key'),
          ),
        ),
      );
      expect(client.calls, 1);
      expect(client.request.followRedirects, false);
    },
  );
  test('demo responds without remote key or connection', () async {
    final client = HttpClient();
    try {
      final reply = await complete(
        {'provider': 'demo'},
        prompt,
        '',
        client,
        300,
      );
      expect(reply.text, startsWith('[Демо]'));
      expect(reply.text, isNot(contains('[[STOP]]')));
      expect(reply.input, 0);
    } finally {
      client.close(force: true);
    }
  });
}

class _FakeClient implements HttpClient {
  _FakeClient(int status, Map body) : request = _FakeRequest(status, body);
  int calls = 0;
  final _FakeRequest request;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    calls++;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(int status, Map body) : response = _FakeResponse(status, body);
  final _FakeResponse response;
  @override
  final _FakeHeaders headers = _FakeHeaders();
  @override
  bool followRedirects = true;
  List<int> data = [];
  @override
  void add(List<int> data) => this.data = data;
  @override
  Future<HttpClientResponse> close() async => response;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  final fields = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    fields[name] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.statusCode, this.body);
  @override
  final int statusCode;
  final Map body;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(jsonEncode(body))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
