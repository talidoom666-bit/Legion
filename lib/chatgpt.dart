import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'engine.dart';
import 'storage.dart';

const _issuer = 'https://auth.openai.com';
const _resource = 'https://api.openai.com/v1';
const _scope =
    'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
const _vault = 'legion.chatgpt.v1';
const callbackPath = '/auth/callback';

String base64urlNoPad(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');
String _random(int bytes) {
  final rng = Random.secure();
  return base64urlNoPad(List.generate(bytes, (_) => rng.nextInt(256)));
}

String _host() {
  final rng = Random.secure();
  final b = List.generate(16, (_) => rng.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final s = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return 'urn:uuid:${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

String _encodeForm(Map<String, String> fields) => fields.entries
    .map(
      (entry) =>
          '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
    )
    .join('&');
bool _granted(String scope) =>
    scope.split(RegExp(r'\s+')).contains('chatgpt.tokens.use.direct');
String _field(Map? data, String key) =>
    data?[key] is String ? data![key] as String : '';
bool _bearer(String value) =>
    value.isNotEmpty &&
    value.length <= 16000 &&
    RegExp(r'^[A-Za-z0-9._~+/-]+=*$').hasMatch(value);
bool _clientId(String value) =>
    RegExp(r'^oaiapp_[A-Za-z0-9_-]{1,198}$').hasMatch(value);
int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

Uri chatGptAuthorization({
  required Uri redirect,
  required String host,
  required String state,
  required String nonce,
  required String verifier,
  String? clientId,
  String? hint,
  bool consent = false,
}) => Uri.parse('$_issuer/api/accounts/authorize').replace(
  queryParameters: {
    'client_id': clientId ?? 'dynamic_agent_client',
    if (clientId == null) 'agent_name_hint': 'LEGION',
    'ext_agent_host_id': host,
    'response_type': 'code',
    'redirect_uri': redirect.toString(),
    'scope': _scope,
    'resource': _resource,
    'state': state,
    'nonce': nonce,
    'code_challenge_method': 'S256',
    'code_challenge': base64urlNoPad(
      sha256.convert(ascii.encode(verifier)).bytes,
    ),
    if (hint != null && hint.isNotEmpty) 'id_token_hint': hint,
    if (consent) 'prompt': 'consent',
  },
);

bool callbackMatches(Uri callback, String state) {
  final q = callback.queryParametersAll;
  return callback.path == callbackPath &&
      q['state']?.length == 1 &&
      q['state']!.single == state &&
      (q['code']?.length ?? 0) <= 1 &&
      (q['client_id']?.length ?? 0) <= 1 &&
      (q['error']?.length ?? 0) <= 1 &&
      !(q.containsKey('code') && q.containsKey('error'));
}

/// Checks trusted claims after the JWT signature has been verified.
String verifiedSubject(
  Data claims, {
  required String client,
  String? nonce,
  required int now,
}) {
  final audience = claims['aud'];
  final validAud =
      audience == client ||
      (audience is List &&
          audience.contains(client) &&
          (audience.length == 1 || claims['azp'] == client));
  if (claims['iss'] != _issuer ||
      !validAud ||
      (claims['azp'] != null && claims['azp'] != client) ||
      claims['exp'] is! int ||
      (claims['exp'] as int) <= now ||
      (claims['nbf'] != null &&
          (claims['nbf'] is! int || (claims['nbf'] as int) > now + 30)) ||
      (nonce != null && claims['nonce'] != nonce) ||
      _field(claims, 'sub').isEmpty) {
    throw const EngineException(
      'OpenAI не подтвердил данные входа. Попробуй войти снова.',
    );
  }
  return claims['sub'] as String;
}

Future<HttpClientResponse> _request(
  HttpClient client,
  Uri uri, {
  String? access,
  Map<String, String>? form,
  Data? json,
  String? accept,
}) async {
  final request =
      await (form != null || json != null
              ? client.postUrl(uri)
              : client.getUrl(uri))
          .timeout(const Duration(seconds: 20));
  request.followRedirects = false;
  if (access != null) {
    if (!_bearer(access))
      throw const EngineException('Войди через ChatGPT ещё раз.');
    request.headers.set('Authorization', 'Bearer $access');
  }
  request.headers.set('Accept', accept ?? 'application/json');
  if (form != null) {
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.add(utf8.encode(_encodeForm(form)));
  } else if (json != null) {
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(json)));
  }
  return request.close().timeout(const Duration(seconds: 45));
}

Future<Data> _readJson(HttpClientResponse response) async {
  final bytes = <int>[];
  await for (final chunk in response.timeout(const Duration(seconds: 25))) {
    if (bytes.length + chunk.length > 1024 * 1024)
      throw const EngineException('Ответ OpenAI слишком большой.');
    bytes.addAll(chunk);
  }
  return bytes.isEmpty ? {} : readData(utf8.decode(bytes));
}

EngineException _failure(int status) => switch (status) {
  401 || 403 => const EngineException(
    'ChatGPT не подтвердил доступ. Проверь разрешение на использование подписки или войди заново.',
  ),
  429 => const EngineException(
    'Сработал лимит ChatGPT. Проверь расход подписки.',
  ),
  400 => const EngineException(
    'OpenAI не принял запрос. Проверь доступность модели или повтори вход.',
  ),
  >= 500 => const EngineException('OpenAI временно недоступен.'),
  _ => EngineException('Запрос к OpenAI не выполнен (HTTP $status).'),
};

class ChatGptPlan {
  final _accounts = <Data>[];
  final _refresh = <String, Future<String>>{};
  bool _loaded = false;
  bool connecting = false;
  String? _hostId;
  Completer<Map<String, String>>? _callback;
  List<Data> get accounts => _accounts
      .map(
        (x) => {
          'client': x['client'],
          'email': x['email'],
          'authorized':
              _granted(_field(x, 'scope')) && _field(x, 'access').isNotEmpty,
        },
      )
      .toList();
  bool hasPermission(String id) =>
      accounts.any((a) => a['client'] == id && a['authorized'] == true);
  Data? _find(String id) =>
      _accounts.where((x) => x['client'] == id).firstOrNull;
  Future<void> load() async {
    if (_loaded) return;
    final raw = await device.invokeMethod<String>('getKey', {'id': _vault});
    final data = readData(raw);
    _hostId = data['host'] as String?;
    _accounts
      ..clear()
      ..addAll(records(data['accounts']));
    _loaded = true;
  }

  Future<void> _save() async {
    final ok = await device.invokeMethod<bool>('setKey', {
      'id': _vault,
      'key': jsonEncode({'host': _hostId, 'accounts': _accounts}),
    });
    if (ok != true)
      throw const EngineException(
        'Не удалось сохранить вход в защищённом хранилище.',
      );
  }

  Future<void> _replace(Data record) async {
    final i = _accounts.indexWhere((x) => x['client'] == record['client']);
    final previous = i < 0 ? null : _accounts[i];
    if (i < 0) {
      _accounts.add(record);
    } else {
      _accounts[i] = record;
    }
    try {
      await _save();
    } catch (_) {
      if (i < 0) {
        _accounts.remove(record);
      } else {
        _accounts[i] = previous!;
      }
      rethrow;
    }
  }

  void cancel() {
    final pending = _callback;
    if (pending != null && !pending.isCompleted) pending.complete({});
  }

  Future<String?> signIn({String? existing}) async {
    if (connecting) throw const EngineException('Вход уже открыт в браузере.');
    connecting = true;
    HttpServer? server;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      await load();
      final old = existing == null ? null : _find(existing);
      if (existing != null && (old == null || !_clientId(existing)))
        throw const EngineException('Выбранный аккаунт не найден.');
      if (old == null && _accounts.length >= 6)
        throw const EngineException(
          'Сначала удали одну сохранённую запись ChatGPT.',
        );
      if (_hostId == null) {
        _hostId = _host();
        await _save();
      }
      final nonce = _random(24), state = _random(32), verifier = _random(48);
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
      final port = server.port;
      final redirect = Uri.parse('http://127.0.0.1:$port$callbackPath');
      final pending = Completer<Map<String, String>>();
      _callback = pending;
      server.listen((request) async {
        final valid =
            request.method == 'GET' &&
            request.headers.value(HttpHeaders.hostHeader) ==
                '127.0.0.1:$port' &&
            callbackMatches(request.uri, state) &&
            !pending.isCompleted;
        final params = valid
            ? request.uri.queryParameters
            : const <String, String>{};
        final good =
            valid &&
            _field(params, 'code').isNotEmpty &&
            !params.containsKey('error') &&
            _field(params, 'code').length < 8192;
        request.response
          ..statusCode = valid ? 200 : 404
          ..headers.contentType = ContentType('text', 'plain', charset: 'utf-8')
          ..headers.set('Cache-Control', 'no-store')
          ..headers.set('Referrer-Policy', 'no-referrer')
          ..headers.set('X-Content-Type-Options', 'nosniff')
          ..write(
            valid
                ? 'Вернись в LEGION, чтобы увидеть результат подключения.'
                : 'Not found',
          );
        try {
          await request.response.close();
        } finally {
          if (valid && !pending.isCompleted)
            pending.complete(good ? params : {});
        }
      });
      final uri = chatGptAuthorization(
        redirect: redirect,
        host: _hostId!,
        state: state,
        nonce: nonce,
        verifier: verifier,
        clientId: existing,
        hint: old == null ? null : _field(old, 'id'),
        consent: old != null && !_granted(_field(old, 'scope')),
      );
      final opened = await device.invokeMethod<bool>('openChatGptPage', {
        'url': uri.toString(),
      });
      if (opened != true)
        throw const EngineException('Не удалось открыть браузер Android.');
      final grant = await pending.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () =>
            throw const EngineException('Время входа вышло. Попробуй снова.'),
      );
      if (grant.isEmpty) return null;
      final id = grant['client_id'] ?? existing;
      if (id == null ||
          !_clientId(id) ||
          (existing != null && id != existing) ||
          (existing == null && _find(id) != null)) {
        throw const EngineException('OpenAI не подтвердил регистрацию LEGION.');
      }
      final credentials = await _exchange(client, {
        'grant_type': 'authorization_code',
        'client_id': id,
        'code': grant['code']!,
        'redirect_uri': redirect.toString(),
        'code_verifier': verifier,
        'resource': _resource,
      });
      final identity = await _verifyIdentity(
        client,
        _field(credentials, 'id_token'),
        id,
        nonce: nonce,
      );
      if (old != null && identity['sub'] != old['sub'])
        throw const EngineException(
          'Выбран другой аккаунт ChatGPT. Добавь его отдельно.',
        );
      final scope = _field(credentials, 'scope');
      final record = _record(id, identity, credentials, scope);
      await _replace(record);
      return id;
    } on TimeoutException {
      throw const EngineException(
        'OpenAI не ответил вовремя. Попробуй ещё раз.',
      );
    } on SocketException {
      throw const EngineException(
        'Не удалось связаться с OpenAI. Проверь сеть.',
      );
    } finally {
      connecting = false;
      _callback = null;
      await server?.close(force: true);
      client.close(force: true);
    }
  }

  Data _record(
    String id,
    Data identity,
    Data token,
    String scope, [
    Data? previous,
  ]) {
    final access = _field(token, 'access_token'),
        refresh = _field(token, 'refresh_token');
    final life = token['expires_in'];
    if (_field(token, 'token_type').toLowerCase() != 'bearer' ||
        !_bearer(access) ||
        life is! int ||
        life <= 0 ||
        life > 31536000 ||
        (refresh.isNotEmpty && !_bearer(refresh))) {
      throw const EngineException('OpenAI вернул неполные данные подключения.');
    }
    return {
      'client': id,
      'sub': identity['sub'],
      'email': _field(identity, 'email').isEmpty
          ? _field(previous, 'email')
          : _field(identity, 'email'),
      'scope': scope,
      'access': access,
      'refresh': refresh.isEmpty ? _field(previous, 'refresh') : refresh,
      'id': _field(token, 'id_token').isEmpty
          ? _field(previous, 'id')
          : _field(token, 'id_token'),
      'exp': _now() + life,
    };
  }

  Future<Data> _exchange(HttpClient client, Map<String, String> form) async {
    final response = await _request(
      client,
      Uri.parse('$_issuer/api/accounts/oauth/token'),
      form: form,
    );
    if (response.statusCode != 200) {
      await response.listen((_) {}).cancel();
      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        throw const EngineException(
          'OpenAI не принял данные входа. Повтори вход через ChatGPT.',
        );
      }
      throw _failure(response.statusCode);
    }
    return _readJson(response);
  }

  Future<Data> _verifyIdentity(
    HttpClient client,
    String jwt,
    String id, {
    String? nonce,
  }) async {
    try {
      final pieces = jwt.split('.');
      if (jwt.length > 16000 || pieces.length != 3) return _badIdentity();
      final h = readData(
        utf8.decode(base64Url.decode(base64Url.normalize(pieces[0]))),
      );
      if (h['alg'] != 'RS256' ||
          _field(h, 'kid').isEmpty ||
          h.containsKey('crit'))
        return _badIdentity();
      final response = await _request(
        client,
        Uri.parse('$_issuer/.well-known/jwks.json'),
      );
      if (response.statusCode != 200) {
        await response.listen((_) {}).cancel();
        throw _failure(response.statusCode);
      }
      final keys = records((await _readJson(response))['keys']);
      final key = keys
          .where(
            (k) =>
                k['kid'] == h['kid'] &&
                k['kty'] == 'RSA' &&
                (k['use'] == null || k['use'] == 'sig') &&
                (k['alg'] == null || k['alg'] == 'RS256'),
          )
          .firstOrNull;
      if (key == null) return _badIdentity();
      final ok = await device.invokeMethod<bool>('verifyChatGptSignature', {
        'n': key['n'],
        'e': key['e'],
        'data': '${pieces[0]}.${pieces[1]}',
        'signature': pieces[2],
      });
      if (ok != true) return _badIdentity();
      final claims = readData(
        utf8.decode(base64Url.decode(base64Url.normalize(pieces[1]))),
      );
      verifiedSubject(claims, client: id, nonce: nonce, now: _now());
      return claims;
    } on FormatException {
      return _badIdentity();
    }
  }

  Never _badIdentity() => throw const EngineException(
    'Не удалось проверить подпись OpenAI. Попробуй войти снова.',
  );

  Future<String> access(String id) async {
    await load();
    final selected = _find(id);
    if (selected == null ||
        !_granted(_field(selected, 'scope')) ||
        _field(selected, 'access').isEmpty) {
      throw const EngineException(
        'Подключи аккаунт ChatGPT с разрешением на использование подписки.',
      );
    }
    if ((selected['exp'] as int? ?? 0) > _now() + 90)
      return _field(selected, 'access');
    final pending = _refresh[id];
    if (pending != null) return pending;
    final future = _renew(selected, id);
    _refresh[id] = future;
    try {
      return await future;
    } finally {
      _refresh.remove(id);
    }
  }

  Future<String> _renew(Data old, String id) async {
    final refresh = _field(old, 'refresh');
    if (refresh.isEmpty)
      throw const EngineException(
        'Срок входа истёк. Войди через ChatGPT ещё раз.',
      );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final data = await _exchange(client, {
        'grant_type': 'refresh_token',
        'client_id': id,
        'refresh_token': refresh,
        'resource': _resource,
      });
      final jwt = _field(data, 'id_token');
      final identity = jwt.isEmpty
          ? old
          : await _verifyIdentity(client, jwt, id);
      if (identity['sub'] != old['sub']) return _badIdentity();
      final scope = data.containsKey('scope')
          ? _field(data, 'scope')
          : _field(old, 'scope');
      final next = _record(id, identity, data, scope, old);
      await _replace(next);
      if (!_granted(scope))
        throw const EngineException(
          'OpenAI не предоставил разрешение на использование подписки.',
        );
      return _field(next, 'access');
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> signOut(String id, {bool forget = false}) async {
    await load();
    try {
      await _refresh[id];
    } catch (_) {}
    final old = _find(id);
    if (old == null) return true;
    final refresh = _field(old, 'refresh');
    bool revoked = refresh.isEmpty && _field(old, 'access').isEmpty;
    if (refresh.isNotEmpty) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6);
      try {
        final info = await _request(
          client,
          Uri.parse('$_issuer/.well-known/openid-configuration'),
        );
        if (info.statusCode == 200) {
          final meta = await _readJson(info);
          final endpoint = Uri.tryParse(_field(meta, 'revocation_endpoint'));
          if (meta['issuer'] == _issuer &&
              endpoint != null &&
              endpoint.scheme == 'https' &&
              endpoint.authority == 'auth.openai.com' &&
              endpoint.userInfo.isEmpty &&
              !endpoint.hasQuery &&
              !endpoint.hasFragment) {
            final response = await _request(
              client,
              endpoint,
              form: {
                'token': refresh,
                'token_type_hint': 'refresh_token',
                'client_id': id,
              },
            );
            revoked = response.statusCode == 200;
            await response.listen((_) {}).cancel();
          }
        } else {
          await info.listen((_) {}).cancel();
        }
      } catch (_) {
      } finally {
        client.close(force: true);
      }
    }
    if (forget) {
      _accounts.remove(old);
      try {
        await _save();
      } catch (_) {
        _accounts.add(old);
        rethrow;
      }
    } else {
      await _replace({'client': id, 'sub': old['sub'], 'email': old['email']});
    }
    return revoked;
  }

  Future<List<Data>> models(String id) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final response = await _request(
        client,
        Uri.parse('$_resource/models'),
        access: await access(id),
      );
      if (response.statusCode != 200) {
        await response.listen((_) {}).cancel();
        throw _failure(response.statusCode);
      }
      return records((await _readJson(response))['models'])
          .where(
            (model) =>
                model['visibility'] == 'list' &&
                _field(model, 'slug').isNotEmpty,
          )
          .map(
            (model) => {
              'slug': model['slug'],
              'name': _field(model, 'display_name').isEmpty
                  ? model['slug']
                  : model['display_name'],
            },
          )
          .toList();
    } finally {
      client.close(force: true);
    }
  }
}

Data chatGptBody(String model, List<Map<String, String>> messages) => {
  'model': model,
  'instructions': messages
      .where((m) => m['role'] == 'system')
      .map((m) => m['content'] ?? '')
      .join('\n\n'),
  'input': messages.where((m) => m['role'] != 'system').toList(),
  'store': false,
  'stream': true,
};

/// Only user-visible text and usage from a completed Responses stream.
Future<Reply> readChatGptStream(Stream<String> lines) async {
  final data = <String>[];
  var bytes = 0;
  final visible = StringBuffer();
  await for (final line in lines) {
    bytes += line.length;
    if (bytes > 2 * 1024 * 1024)
      throw const EngineException('Ответ OpenAI слишком большой.');
    if (line.startsWith('data:')) {
      data.add(line.substring(5).trimLeft());
      continue;
    }
    if (line.isNotEmpty || data.isEmpty) continue;
    final joined = data.join('\n');
    data.clear();
    if (joined == '[DONE]') break;
    final event = readData(joined);
    final type = event['type'];
    if (type == 'response.output_text.delta')
      visible.write(_field(event, 'delta'));
    if (type == 'response.failed' ||
        type == 'response.incomplete' ||
        type == 'error') {
      throw const EngineException(
        'ChatGPT не завершил ответ. Проверь лимит и доступность модели.',
      );
    }
    if (type == 'response.completed') {
      final response = event['response'] as Map?;
      return _completedReply(response, visible.toString());
    }
  }
  throw const EngineException(
    'Соединение с ChatGPT закрылось до конца ответа.',
  );
}

Reply _completedReply(Map? response, [String streamed = '']) {
  final visible = StringBuffer(streamed);
  final usage = response?['usage'] as Map?;
  final input = usage?['input_tokens'], output = usage?['output_tokens'];
  if (visible.isEmpty) {
    for (final item in records(
      response?['output'],
    ).where((i) => i['type'] == 'message' && i['role'] == 'assistant')) {
      for (final part in records(
        item['content'],
      ).where((p) => p['type'] == 'output_text')) {
        visible.writeln(_field(part, 'text'));
      }
    }
  }
  return Reply(
    visible.toString().trim(),
    input: input is int && input >= 0 ? input : null,
    output: output is int && output >= 0 ? output : null,
  );
}

const _subscriptionErrors = <String, String>{
  'subscription_sharing_user_not_eligible':
      'Этот аккаунт или рабочее пространство не может использовать подписку в LEGION.',
  'subscription_sharing_usage_limit_exceeded':
      'Достигнут лимит ChatGPT или лимит LEGION в настройках использования.',
  'subscription_sharing_usage_unavailable':
      'OpenAI временно не может проверить лимит подписки.',
  'subscription_sharing_unsupported_capability':
      'OpenAI не поддерживает один из параметров запроса для этой модели.',
  'subscription_sharing_route_not_supported':
      'OpenAI не разрешил этот способ запроса для подписки.',
  'subscription_sharing_invalid_user':
      'OpenAI не смог подтвердить аккаунт подписки.',
  'subscription_sharing_user_unavailable':
      'Данные аккаунта временно недоступны на стороне OpenAI.',
  'chatpass_v2_scope_not_authorized':
      'В разрешении OpenAI нет доступа к использованию подписки.',
  'chatpass_v2_invalid_authorization_context':
      'OpenAI не принял разрешение на использование подписки.',
  'model_not_found': 'Модель не найдена или недоступна на этом аккаунте.',
  'rate_limit_exceeded': 'Достигнут лимит запросов OpenAI.',
};

String _safeRequestId(String? raw) {
  final value = raw?.trim() ?? '';
  return RegExp(r'^req_[A-Za-z0-9_-]{1,80}$').hasMatch(value) ? value : '';
}

EngineException _inferenceFailure(
  int status,
  String shape, {
  String? knownCode,
  String? requestId,
}) {
  final reason =
      _subscriptionErrors[knownCode] ??
      (status == 200
          ? 'LEGION получил от OpenAI ответ в неожиданном формате.'
          : _failure(status).message);
  final id = _safeRequestId(requestId);
  return EngineException(
    '$reason [HTTP $status · $shape'
    '${_subscriptionErrors.containsKey(knownCode) ? ' · $knownCode' : ''}'
    '${id.isNotEmpty ? ' · $id' : ''}]',
  );
}

/// Use the payload to distinguish the official event protocol from gateways
/// that send the same events under another MIME type. Never display raw
/// non-protocol responses, redirects, provider messages or HTML.
Future<Reply> decodePlanHttp({
  required Stream<String> lines,
  required int status,
  String? contentType,
  String? requestId,
}) async {
  final it = StreamIterator(lines);
  final mime = contentType?.toLowerCase().split(';').first.trim();
  String shape = mime == 'text/event-stream'
      ? 'SSE'
      : mime == 'application/json'
      ? 'JSON'
      : mime == 'text/html'
      ? 'HTML'
      : 'другой формат';
  try {
    var first = '';
    for (var i = 0; i < 32 && await it.moveNext(); i++) {
      first = it.current.replaceFirst('\uFEFF', '').trimLeft();
      if (first.isNotEmpty) break;
    }
    if (first.isEmpty)
      throw _inferenceFailure(status, 'пустой ответ', requestId: requestId);
    final stream =
        first.startsWith('data:') ||
        first.startsWith('event:') ||
        first.startsWith(':') ||
        first.startsWith('id:') ||
        first.startsWith('retry:');
    if (stream) {
      shape = 'SSE';
      if (status != 200)
        throw _inferenceFailure(status, shape, requestId: requestId);
      Stream<String> tail() async* {
        yield first;
        while (await it.moveNext()) {
          yield it.current;
        }
      }

      try {
        return await readChatGptStream(tail());
      } on EngineException catch (e) {
        // The text here is generated by our own parser, never the upstream body.
        final id = _safeRequestId(requestId);
        throw EngineException(
          '${e.message} [HTTP 200 · SSE${id.isEmpty ? '' : ' · $id'}]',
        );
      }
    }
    if (first.startsWith('{')) {
      shape = 'JSON';
      final body = StringBuffer(first);
      final limit = status == 200 ? 2 * 1024 * 1024 : 32 * 1024;
      while (await it.moveNext()) {
        if (body.length + it.current.length + 1 > limit)
          throw _inferenceFailure(
            status,
            'слишком большой JSON',
            requestId: requestId,
          );
        body.writeln();
        body.write(it.current);
      }
      if (body.length > limit)
        throw _inferenceFailure(
          status,
          'слишком большой JSON',
          requestId: requestId,
        );
      final data = readData(body.toString());
      final error = data['error'];
      if (status == 200 &&
          error == null &&
          data['object'] == 'response' &&
          data['status'] == 'completed') {
        final reply = _completedReply(data);
        if (reply.text.isNotEmpty ||
            reply.input != null ||
            reply.output != null)
          return reply;
      }
      final code = error is Map ? _field(error, 'code') : '';
      throw _inferenceFailure(
        status,
        shape,
        knownCode: code,
        requestId: requestId,
      );
    }
    if (first.startsWith('<')) shape = 'HTML';
    throw _inferenceFailure(status, shape, requestId: requestId);
  } on FormatException {
    throw _inferenceFailure(status, shape, requestId: requestId);
  } on TypeError {
    throw _inferenceFailure(status, shape, requestId: requestId);
  } finally {
    await it.cancel();
  }
}

Future<Reply> completeFromPlan(
  String token,
  HttpClient client,
  String model,
  List<Map<String, String>> messages,
) async {
  final response = await _request(
    client,
    Uri.parse('$_resource/responses'),
    access: token,
    json: chatGptBody(model, messages),
    accept: 'text/event-stream',
  );
  return decodePlanHttp(
    lines: response
        .timeout(const Duration(seconds: 90))
        .transform(utf8.decoder)
        .transform(const LineSplitter()),
    status: response.statusCode,
    contentType: response.headers[HttpHeaders.contentTypeHeader]?.firstOrNull,
    requestId: response.headers['x-request-id']?.firstOrNull,
  ).timeout(const Duration(minutes: 3));
}
