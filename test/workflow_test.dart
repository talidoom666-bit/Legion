import 'dart:async';
import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion/controller.dart';
import 'package:legion/engine.dart';
import 'package:legion/main.dart';
import 'package:legion/storage.dart';

class MemoryStore extends LocalStore {
  Data state = {};
  final log = <String, List<Data>>{};
  int seq = 0;
  @override
  Future<Data> open() async => state;
  @override
  Future<void> save(Data next) async => state = readData(jsonEncode(next));
  @override
  Future<Data> add(String chat, Data message) async {
    final row = {...message, 'seq': ++seq};
    log.putIfAbsent(chat, () => []).add(row);
    return row;
  }

  @override
  Future<List<Data>> history(
    String chat, {
    int? before,
    int? limit = 100,
  }) async {
    final rows = (log[chat] ?? [])
        .where((row) => before == null || (row['seq'] as int) < before)
        .toList();
    return limit == null || rows.length <= limit
        ? rows
        : rows.sublist(rows.length - limit);
  }

  @override
  Future<void> removeChat(String id, Data next) async {
    log.remove(id);
    await save(next);
  }
}

void main() {
  test('addressed turn only requests the specified model', () async {
    final l = Legion(
      local: MemoryStore(),
      completion: (a, m, k, c, t) async => Reply('Ответ ${a['handle']}'),
    );
    await l.start();
    await l.select('demo');
    l.chat!['mode'] = 0;
    await l.send('Вопрос @echo', {});
    expect(l.messages.map((e) => e['text']), ['Вопрос @echo', 'Ответ echo']);
    l.dispose();
  });

  test(
    'ordered turn sends previous replies but scopes profile, memory and stories',
    () async {
      final calls = <Data>[];
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          calls.add(readData(m[1]['content']));
          return Reply('реплика ${a['name']}');
        },
      );
      await l.start();
      await l.select('demo');
      l.agents.first['memory'] = 'личная заметка Новой';
      l.cards = [
        {
          'id': 'profile',
          'kind': 'profile',
          'title': 'Обо мне',
          'text': 'отдельный профиль',
        },
        {
          'id': 'show',
          'kind': 'story',
          'title': 'История',
          'text': 'открытая история',
        },
        {
          'id': 'hide',
          'kind': 'story',
          'title': 'Другая',
          'text': 'секретная история',
        },
      ];
      l.chat!['profileFor'] = ['demo_nova'];
      l.chat!['cards'] = ['show'];
      await l.send('Обсудим', {});
      expect(calls.length, 2);
      expect(jsonEncode(calls.first), contains('отдельный профиль'));
      expect(jsonEncode(calls.first), contains('личная заметка Новой'));
      expect(jsonEncode(calls.last), isNot(contains('отдельный профиль')));
      expect(jsonEncode(calls.last), isNot(contains('личная заметка Новой')));
      expect(jsonEncode(calls.last), contains('открытая история'));
      expect(jsonEncode(calls.last), isNot(contains('секретная история')));
      expect(jsonEncode(calls.last), contains('реплика Нова'));
      l.dispose();
    },
  );

  test(
    'discussion cycles in order and stops at cap; memory is proposed, not saved',
    () async {
      final calls = <String>[];
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          calls.add(a['handle'] as String);
          return Reply(
            'Ответ\n[[MEMORY: сохранить только после согласия]]\n[[NEXT: ${a['handle'] == 'nova' ? 'echo' : 'nova'}]]',
          );
        },
      );
      await l.start();
      await l.select('demo');
      l.chat!['mode'] = 2;
      l.replies = 3;
      await l.send('Вопрос', {});
      expect(calls, ['nova', 'echo', 'nova']);
      expect(l.messages.last['text'], 'Ответ');
      expect(l.messages.last['memory'], 'сохранить только после согласия');
      expect(l.agents.first['memory'], isEmpty);
      expect(l.notice, contains('лимит'));
      l.dispose();
    },
  );

  test(
    'stop does not append the abandoned response or launch next agent',
    () async {
      final started = Completer<void>(), race = Completer<Reply>();
      var calls = 0;
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) {
          calls++;
          started.complete();
          return race.future;
        },
      );
      await l.start();
      await l.select('demo');
      final turn = l.send('Вопрос', {});
      await started.future;
      l.stop();
      race.complete(const Reply('опоздавший ответ'));
      await turn;
      expect(calls, 1);
      expect(l.messages.length, 1);
      expect(l.busy, false);
      l.dispose();
    },
  );

  test(
    'strict budget blocks before dispatch when projected cost is too high',
    () async {
      var calls = 0;
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          calls++;
          return const Reply('Ответ');
        },
      );
      await l.start();
      await l.select('demo');
      l.agents.first.addAll({
        'provider': 'compatible',
        'inRate': 1000,
        'outRate': 1000,
      });
      l.budget = .0001;
      await l.send('вопрос', {});
      expect(calls, 0);
      expect(l.notice, contains('превысить бюджет'));
      l.dispose();
    },
  );

  testWidgets(
    'phone-size widget: open demo, send question, view replies and switch context tab',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async => Reply('Ответ от ${a['name']}'),
      );
      await l.start();
      await tester.pumpWidget(LegionApp(model: l));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Философский клуб'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Вопрос для двух агентов');
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      expect(find.text('Вопрос для двух агентов'), findsOneWidget);
      expect(find.text('Ответ от Нова'), findsOneWidget);
      expect(find.text('Ответ от Эхо'), findsOneWidget);
      await tester.tap(find.byTooltip('К чатам'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Контекст'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Истории'));
      await tester.pumpAndSettle();
      expect(find.text('Добавить историю'), findsOneWidget);
      await tester.tap(find.text('Добавить историю'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Закрытая заметка');
      await tester.enterText(find.byType(TextField).last, 'Тестовый контекст');
      await tester.ensureVisible(find.text('Сохранить карточку'));
      await tester.tap(find.text('Сохранить карточку'));
      await tester.pumpAndSettle();
      expect(find.text('Закрытая заметка'), findsOneWidget);
      expect(l.chats.first['cards'], isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      l.dispose();
    },
  );

  testWidgets('settings rows open full explanations and local demo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final l = Legion(local: MemoryStore());
    await l.start();
    await tester.pumpWidget(LegionApp(model: l));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    for (final label in ['Хранение на устройстве', 'Что уходит в сеть']) {
      final row = find.text(label);
      await tester.scrollUntilVisible(
        row,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Понятно'), findsOneWidget);
      await tester.tap(find.text('Понятно'));
      await tester.pumpAndSettle();
    }
    final row = find.text('Проверка без ключа');
    await tester.scrollUntilVisible(
      row,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Демо без сети: ответы будут тестовыми.'), findsOneWidget);
    expect(l.members.every((a) => a['provider'] == 'demo'), true);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    l.dispose();
  });

  test(
    'request keeps instructions above old limit and preserves the final emoji cluster',
    () async {
      final store = MemoryStore();
      final long = List.filled(agentPromptLimit - 1, 'я').join() + '👩‍🎨';
      String? sent;
      final l = Legion(
        local: store,
        completion: (a, m, k, c, t) async {
          sent = m.first['content'];
          return const Reply('OK');
        },
      );
      await l.start();
      await l.select('demo');
      l.chat!['mode'] = 0;
      l.agents.first['prompt'] = long;
      await l.persist();
      expect(records(store.state['agents']).first['prompt'], long);
      await l.send('вопрос @nova', {});
      expect(sent, contains(long));
      l.dispose();
    },
  );

  testWidgets(
    'instruction field accepts a 4,000 character paste without changing its height',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = Legion(local: MemoryStore());
      await l.start();
      await tester.pumpWidget(LegionApp(model: l));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Агенты'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Нова'));
      await tester.pumpAndSettle();
      final field = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.labelText == 'Характер и инструкции',
      );
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final control = tester.widget<TextField>(field);
      expect(control.maxLines, 4);
      expect(control.maxLength, 12000);
      final long = List.filled(4000, 'я').join();
      await tester.enterText(field, long);
      await tester.pumpAndSettle();
      expect(control.controller!.text, long);
      await tester.pumpWidget(const SizedBox.shrink());
      l.dispose();
    },
  );

  test(
    'empty first agent hands over and does not retry if named again',
    () async {
      final calls = <String>[], requests = <String>[];
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          final handle = a['handle'] as String;
          calls.add(handle);
          requests.add(m[1]['content']!);
          if (handle != 'nova' && m.first['content']!.contains('Круг 2'))
            return const Reply('[[STOP]]');
          return switch (handle) {
            'nova' => const Reply(
              '',
              input: 2426,
              output: 2000,
              finishReason: 'length',
            ),
            'echo' => const Reply('Моя реплика\n[[NEXT: nova]]'),
            _ => const Reply('Мой вывод.'),
          };
        },
      );
      await l.start();
      await l.select('demo');
      l.agents.add({
        'id': 'demo_third',
        'name': 'Третий',
        'provider': 'demo',
        'handle': 'third',
      });
      l.chat!['members'] = ['demo_nova', 'demo_echo', 'demo_third'];
      l.chat!['mode'] = 2;
      l.replies = 6;
      await l.send('Начнём', {});
      expect(calls, ['nova', 'echo', 'third', 'echo', 'third']);
      expect(requests[1], isNot(contains('Лимит токенов исчерпан')));
      expect(requests[2], contains('Моя реплика'));
      expect(l.messages[1]['kind'], 'provider_status');
      expect(l.messages[1]['text'], contains('исчерпан'));
      expect(l.messages[1]['output'], 2000);
      l.dispose();
    },
  );

  test(
    'discussion with only empty agents stops after one attempt per agent',
    () async {
      final calls = <String>[];
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          calls.add(a['handle'] as String);
          return const Reply('', finishReason: 'stop');
        },
      );
      await l.start();
      await l.select('demo');
      l.chat!['mode'] = 2;
      l.replies = 10;
      await l.send('Начнём', {});
      expect(calls, ['nova', 'echo']);
      expect(l.notice, contains('Нет других агентов'));
      l.dispose();
    },
  );

  test('GPT via ChatGPT sign-in or AITunnel is ordered last, stably', () {
    final agents = <Data>[
      {'id': 'g1', 'provider': 'chatgpt', 'model': 'automatic'},
      {'id': 'd', 'provider': 'aitunnel', 'model': 'deepseek-v4.1-flash'},
      {'id': 'g2', 'provider': 'aitunnel', 'model': 'openai/gpt-6.2-sol'},
      {'id': 'm', 'provider': 'aitunnel', 'model': 'mistral-5-flash'},
    ];
    expect(discussionOrder(agents).map((a) => a['id']), ['d', 'm', 'g1', 'g2']);
    expect(agents.map((a) => a['id']), ['g1', 'd', 'g2', 'm']);
  });

  test(
    'GPT is last each round; early STOP and missing NEXT do not end debate',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'getKey' ? 'fixture-key' : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final order = <String>[], requests = <String>[];
      final l = Legion(
        local: MemoryStore(),
        completion: (a, m, k, c, t) async {
          final handle = a['handle'] as String;
          order.add(handle);
          requests.add(m[1]['content']!);
          final system = m.first['content']!;
          if (system.contains('Первый круг'))
            return Reply(
              'Первая реплика $handle' + (handle == 'nova' ? '\n[[STOP]]' : ''),
            );
          if (system.contains('Круг 2') && handle == 'echo')
            return const Reply('У меня новый аргумент.');
          return const Reply('[[STOP]]');
        },
      );
      await l.start();
      await l.select('demo');
      l.agents.add({
        'id': 'g',
        'name': 'GPT',
        'handle': 'gpt',
        'provider': 'aitunnel',
        'model': 'gpt-6.2-sol',
      });
      l.chat!['members'] = ['g', 'demo_nova', 'demo_echo'];
      l.chat!['mode'] = 2;
      l.replies = 12;
      await l.send('Начнём', {});
      expect(order, [
        'nova',
        'echo',
        'gpt',
        'nova',
        'echo',
        'gpt',
        'nova',
        'echo',
        'gpt',
      ]);
      expect(
        requests[2],
        allOf(contains('Первая реплика nova'), contains('Первая реплика echo')),
      );
      expect(
        l.messages.where((m) => m['round'] == 1 && m['voteStop'] == true),
        isEmpty,
      );
      expect(
        l.messages.where((m) => m['round'] == 2 && m['voteStop'] == true),
        hasLength(2),
      );
      expect(
        l.messages.where((m) => m['round'] == 3 && m['voteStop'] == true),
        hasLength(3),
      );
      expect(l.notice, contains('Все агенты'));
      l.dispose();
    },
  );
}
