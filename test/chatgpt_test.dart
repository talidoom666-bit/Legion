import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion/chatgpt.dart';
import 'package:legion/engine.dart';

void main() {
  test('official dynamic OAuth uses PKCE S256 (RFC 7636 test vector)', () {
    final url = chatGptAuthorization(
      redirect: Uri.parse('http://127.0.0.1:19855/auth/callback'),
      host: 'opaque-host',
      state: 'pending-state',
      nonce: 'pending-nonce',
      verifier: 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
    );
    final q = url.queryParameters;
    expect(url.host, 'auth.openai.com');
    expect(q['code_challenge'], 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
    expect(q['scope'], contains('chatgpt.tokens.use.direct'));
    expect(q['client_id'], 'dynamic_agent_client');
    expect(q['resource'], 'https://api.openai.com/v1');
    expect(q['agent_name_hint'], 'LEGION');
    expect(q, isNot(contains('code_verifier')));
  });

  test('reauthorization uses issued client, never dynamic agent name', () {
    final q = chatGptAuthorization(
      redirect: Uri.parse('http://127.0.0.1:19100/auth/callback'),
      host: 'same-host',
      state: 's',
      nonce: 'n',
      verifier: 'secret',
      clientId: 'oaiapp_fixture',
      consent: true,
    ).queryParameters;
    expect(q['client_id'], 'oaiapp_fixture');
    expect(q['prompt'], 'consent');
    expect(q, isNot(contains('agent_name_hint')));
  });

  test(
    'callback matches state once, rejects duplicate and mixed error/code fields',
    () {
      const base = 'http://127.0.0.1:19100';
      bool ok(String part) => callbackMatches(Uri.parse('$base$part'), 'good');
      expect(ok('/auth/callback?state=good&code=x&client_id=oaiapp_1'), true);
      expect(ok('/auth/callback?state=wrong&code=x'), false);
      expect(ok('/auth/callback?state=good&state=good&code=x'), false);
      expect(ok('/auth/callback?state=good&code=a&code=b'), false);
      expect(ok('/auth/callback?state=good&code=a&error=access_denied'), false);
      expect(ok('/elsewhere?state=good&code=x'), false);
    },
  );

  test('ID token claims bind to issuer, client, nonce, expiry and subject', () {
    final good = <String, dynamic>{
      'iss': 'https://auth.openai.com',
      'aud': 'oaiapp_fixture',
      'exp': 110,
      'sub': 'verified-subject',
      'nonce': 'nonce',
    };
    String verify(Map<String, dynamic> x) =>
        verifiedSubject(x, client: 'oaiapp_fixture', nonce: 'nonce', now: 100);
    expect(verify(good), 'verified-subject');
    for (final x in [
      {'exp': 100},
      {'nonce': 'wrong'},
      {'iss': 'https://example.com'},
      {'aud': 'wrong'},
      {'sub': ''},
      {
        'aud': ['oaiapp_fixture', 'another-client'],
      },
      {'azp': 'another-client'},
    ]) {
      expect(() => verify({...good, ...x}), throwsA(isA<EngineException>()));
    }
  });

  test(
    'subscription Responses request does not send fields unsupported in preview',
    () {
      final body = chatGptBody('model-example', [
        {'role': 'system', 'content': 'instruction'},
        {'role': 'user', 'content': 'hello'},
      ]);
      expect(body, {
        'model': 'model-example',
        'instructions': 'instruction',
        'input': [
          {'role': 'user', 'content': 'hello'},
        ],
        'store': false,
        'stream': true,
      });
    },
  );
  Stream<String> events(List<Map<String, dynamic>> records) =>
      Stream.fromIterable(
        records.expand((x) => ['data: ${jsonEncode(x)}', '']),
      );

  test(
    'parses an SSE stream, only visible text, confirms completion and usage',
    () async {
      final reply = await readChatGptStream(
        events([
          {'type': 'response.reasoning_text.delta', 'delta': 'do not show'},
          {'type': 'response.output_text.delta', 'delta': 'Привет'},
          {'type': 'response.output_text.delta', 'delta': '!'},
          {
            'type': 'response.completed',
            'response': {
              'usage': {'input_tokens': 42, 'output_tokens': 7},
            },
          },
        ]),
      );
      expect(reply.text, 'Привет!');
      expect(reply.input, 42);
      expect(reply.output, 7);
    },
  );

  test(
    'rejects failed or truncated streams; never returns partial replies as complete',
    () async {
      await expectLater(
        readChatGptStream(
          events([
            {'type': 'response.output_text.delta', 'delta': 'partial'},
          ]),
        ),
        throwsA(isA<EngineException>()),
      );
      await expectLater(
        readChatGptStream(
          events([
            {
              'type': 'response.failed',
              'response': {
                'error': {'message': 'provider detail'},
              },
            },
          ]),
        ),
        throwsA(
          isA<EngineException>().having(
            (e) => e.message,
            'safe message',
            isNot(contains('provider detail')),
          ),
        ),
      );
    },
  );

  test('decodes an actual event stream even when labeled plain text', () async {
    final reply = await decodePlanHttp(
      lines: Stream.fromIterable([
        '\uFEFF',
        ': heartbeat',
        '',
        'event: response.output_text.delta',
        'data: {"type":"response.output_text.delta","delta":"Hi"}',
        '',
        'data: {"type":"response.completed","response":{"usage":{"input_tokens":3,"output_tokens":1}}}',
        '',
      ]),
      status: 200,
      contentType: 'text/plain; charset=UTF-8',
    );
    expect(reply.text, 'Hi');
    expect(reply.output, 1);
  });

  test(
    'accepts a completed JSON response but not arbitrary or incomplete JSON',
    () async {
      final data = {
        'object': 'response',
        'status': 'completed',
        'output': [
          {
            'type': 'reasoning',
            'content': [
              {'type': 'output_text', 'text': 'hidden'},
            ],
          },
          {
            'type': 'message',
            'role': 'assistant',
            'content': [
              {'type': 'output_text', 'text': 'visible'},
            ],
          },
        ],
        'usage': {'input_tokens': 2, 'output_tokens': 7},
      };
      final reply = await decodePlanHttp(
        lines: Stream.value(jsonEncode(data)),
        status: 200,
        contentType: 'application/json',
      );
      expect(reply.text, 'visible');
      expect(reply.output, 7);
      await expectLater(
        decodePlanHttp(
          lines: Stream.value(jsonEncode({...data, 'status': 'incomplete'})),
          status: 200,
          contentType: 'application/json',
        ),
        throwsA(isA<EngineException>()),
      );
    },
  );

  test(
    'labels HTML even when the header claims SSE and never echoes the page',
    () async {
      await expectLater(
        decodePlanHttp(
          lines: Stream.value('<html>example-token</html>'),
          status: 200,
          contentType: 'text/event-stream; charset=utf-8',
          requestId: 'req_fixture',
        ),
        throwsA(
          isA<EngineException>().having(
            (e) => e.message,
            'safe diagnostic',
            allOf(
              contains('HTTP 200 · HTML · req_fixture'),
              isNot(contains('example-token')),
            ),
          ),
        ),
      );
    },
  );

  test(
    'shows documented subscription error without raw message or secret header',
    () async {
      await expectLater(
        decodePlanHttp(
          status: 403,
          lines: Stream.value(
            jsonEncode({
              'error': {
                'code': 'subscription_sharing_user_not_eligible',
                'message': 'private body',
              },
            }),
          ),
          contentType: 'application/json',
          requestId: 'SecretToken',
        ),
        throwsA(
          isA<EngineException>().having(
            (e) => e.message,
            'safe diagnostic',
            allOf(
              contains('HTTP 403 · JSON'),
              contains('subscription_sharing_user_not_eligible'),
              isNot(contains('private body')),
              isNot(contains('SecretToken')),
            ),
          ),
        ),
      );
    },
  );
}
