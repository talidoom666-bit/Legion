// Flutter's built-in Material library is used to keep the project buildable on stable SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'controller.dart';
import 'engine.dart';
import 'storage.dart';

const ink = Color(0xff20242f),
    slate = Color(0xff2c3240),
    mist = Color(0xff3c465b),
    subdued = Color(0xffa1abbc),
    paper = Color(0xffe5e1da),
    copper = Color(0xffce997c);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LegionApp());
}

ThemeData look(bool dark) {
  final background = dark ? ink : const Color(0xfff5f2ee);
  final surface = dark ? slate : const Color(0xffebe6df);
  final primary = dark ? copper : const Color(0xff80482d);
  final text = dark ? paper : ink;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: copper,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: primary,
        onPrimary: dark ? ink : Colors.white,
        surface: background,
        onSurface: text,
        surfaceContainer: surface,
        onSurfaceVariant: dark ? subdued : const Color(0xff555d6c),
        outline: dark ? const Color(0xff687385) : const Color(0xff807b77),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    fontFamily: 'Manrope',
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(17),
        borderSide: BorderSide.none,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: surface),
  );
}

class LegionApp extends StatefulWidget {
  const LegionApp({super.key, this.model});
  final Legion? model;
  @override
  State<LegionApp> createState() => _LegionAppState();
}

class _LegionAppState extends State<LegionApp> {
  late final Legion model = widget.model ?? Legion();
  @override
  void initState() {
    super.initState();
    if (!model.ready) model.start();
  }

  @override
  void dispose() {
    if (widget.model == null) model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, child) => MaterialApp(
      title: 'LEGION',
      debugShowCheckedModeBanner: false,
      theme: look(false),
      darkTheme: look(true),
      themeMode: [
        ThemeMode.system,
        ThemeMode.light,
        ThemeMode.dark,
      ][model.theme],
      home: Desk(model: model),
    ),
  );
}

class Desk extends StatefulWidget {
  const Desk({super.key, required this.model});
  final Legion model;
  @override
  State<Desk> createState() => _DeskState();
}

class _DeskState extends State<Desk> {
  Legion get m => widget.model;
  final input = TextEditingController(), focus = FocusNode();
  final scroll = ScrollController();
  final chosen = <String>{};
  var tab = 0;
  bool profiles = true;
  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  bool get dark => Theme.of(context).brightness == Brightness.dark;
  Color get muted => Theme.of(context).colorScheme.onSurfaceVariant;
  void flash(String s) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Подтвердить'),
            ),
          ],
        ),
      ) ??
      false;
  void open(String id) {
    setState(() {
      chosen.clear();
      input.clear();
    });
    m.select(id);
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients)
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOut,
        );
    });
  }

  void submit() {
    final text = input.text.trim();
    if (text.isEmpty) return;
    if (m.loading) {
      flash('Подожди, история загружается.');
      return;
    }
    final recipients = Set<String>.from(chosen);
    input.clear();
    setState(chosen.clear);
    m.send(text, recipients);
    bottom();
  }

  Widget inputField(
    TextEditingController c,
    String label, {
    int? maxLines = 1,
    int? maxLength,
    bool secret = false,
    TextInputType? type,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: TextField(
        controller: c,
        maxLines: maxLines,
        maxLength: maxLength,
        obscureText: secret,
        autocorrect: !secret,
        enableSuggestions: !secret,
        decoration: InputDecoration(labelText: label, counterText: ''),
        keyboardType: type,
      ),
    );
  }

  Future<void> sheet(
    String title,
    Widget Function(StateSetter, BuildContext) content,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, rebuild) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
          child: FractionallySizedBox(
            heightFactor: .89,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(19, 0, 19, 24),
                  children: [
                    Text(
                      title,
                      style: Theme.of(c).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 17),
                    content(rebuild, c),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> editRoom([Data? old]) async {
    final title = TextEditingController(text: str(old, 'title'));
    final people = ids(old?['members']).toSet(),
        cards = ids(old?['cards']).toSet(),
        profile = ids(old?['profileFor']).toSet();
    String? error;
    if (old == null && m.agents.length < 3)
      people.addAll(m.agents.map((a) => a['id'] as String));
    await sheet(
      old == null ? 'Новый чат' : 'Настройки чата',
      (refresh, c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          inputField(title, 'Название', maxLength: 70),
          const Text(
            'Участники',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          if (m.agents.isEmpty)
            const Text('Сначала добавь агента в разделе «Агенты».'),
          ...m.agents.map(
            (a) => CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: people.contains(a['id']),
              title: Text(str(a, 'name')),
              subtitle: Text('@${a['handle']}'),
              secondary: avatar(a),
              onChanged: (v) => refresh(
                () => v == true
                    ? people.add(a['id'] as String)
                    : people.remove(a['id']),
              ),
            ),
          ),
          const Divider(),
          const Text(
            'Карточки историй · видны всем участникам',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          if (!m.cards.any((c) => c['kind'] == 'story'))
            const Text(
              'Карточек пока нет. Их можно добавить во вкладке «Контекст».',
            ),
          ...m.cards
              .where((x) => x['kind'] == 'story')
              .map(
                (x) => CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(str(x, 'title')),
                  value: cards.contains(x['id']),
                  onChanged: (v) => refresh(
                    () => v == true
                        ? cards.add(x['id'] as String)
                        : cards.remove(x['id']),
                  ),
                ),
              ),
          if (m.cards.any((c) => c['kind'] == 'profile')) ...[
            const Divider(),
            const Text(
              'Профиль «Обо мне» · отправлять выбранным агентам',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ...m.agents
                .where((a) => people.contains(a['id']))
                .map(
                  (a) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(str(a, 'name')),
                    value: profile.contains(a['id']),
                    onChanged: (v) => refresh(
                      () => v == true
                          ? profile.add(a['id'] as String)
                          : profile.remove(a['id']),
                    ),
                  ),
                ),
          ],
          Text(
            'В группах другие агенты могут увидеть детали в ответах собеседников. В запрос попадёт до 3 500 знаков карточки и до 8 000 знаков карточек суммарно.',
            style: TextStyle(color: muted),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          const SizedBox(height: 15),
          FilledButton(
            onPressed: () async {
              if (title.text.trim().isEmpty || people.isEmpty) {
                refresh(
                  () => error = 'Укажи название и хотя бы одного участника.',
                );
                return;
              }
              final room = old ?? {'id': idNew(), 'mode': 1};
              if (old == null) m.chats.add(room);
              m.stop(null);
              room.addAll({
                'title': title.text.trim(),
                'members': people.toList(),
                'cards': cards.toList(),
                'profileFor': profile.intersection(people).toList(),
              });
              Navigator.pop(c);
              await m.persist();
              if (mounted) open(room['id'] as String);
            },
            child: Text(old == null ? 'Создать чат' : 'Сохранить'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => title.dispose());
  }

  Future<String?> chatGptAccounts({bool pick = false}) async {
    try {
      await m.plan.load();
    } catch (_) {
      flash('Не удалось открыть хранилище аккаунтов.');
      return null;
    }
    if (!mounted) return null;
    String? selected, error;
    var working = false;
    await sheet('Подписка ChatGPT', (refresh, c) {
      Future<void> connect([String? previous]) async {
        refresh(() {
          working = true;
          error = null;
        });
        try {
          final id = await m.plan.signIn(existing: previous);
          if (!c.mounted) return;
          if (id == null) {
            refresh(() => error = 'Вход отменён.');
          } else if (!m.plan.hasPermission(id)) {
            refresh(
              () => error =
                  'Вход выполнен без доступа к подписке. Нажми «Войти снова» и проверь разрешение OpenAI.',
            );
          } else if (pick) {
            selected = id;
            Navigator.pop(c);
          }
        } on EngineException catch (e) {
          if (c.mounted) refresh(() => error = e.message);
        } catch (_) {
          if (c.mounted)
            refresh(
              () => error =
                  'Не удалось завершить вход. Проверь сеть и обнови браузер.',
            );
        } finally {
          if (c.mounted) refresh(() => working = false);
        }
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Вход откроется на странице OpenAI. Выбери личный аккаунт и отдельно разреши LEGION использовать подписку. История ChatGPT не импортируется.',
          ),
          const SizedBox(height: 12),
          for (final a in m.plan.accounts) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 9, 13, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a['email'].toString().isEmpty
                          ? 'Аккаунт ChatGPT'
                          : a['email'] as String,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      a['authorized'] == true
                          ? 'Доступ к подписке получен'
                          : 'Нет активного доступа',
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        if (pick && a['authorized'] == true)
                          TextButton(
                            onPressed: working
                                ? null
                                : () {
                                    selected = a['client'] as String;
                                    Navigator.pop(c);
                                  },
                            child: const Text('Выбрать'),
                          ),
                        TextButton(
                          onPressed: working
                              ? null
                              : () => connect(a['client'] as String),
                          child: const Text('Войти снова'),
                        ),
                        TextButton(
                          onPressed: working
                              ? null
                              : () async {
                                  if (!await confirm(
                                    'Отключить аккаунт?',
                                    'LEGION перестанет отправлять запросы от этого аккаунта. Чаты сохранятся.',
                                  ))
                                    return;
                                  if (!c.mounted) return;
                                  m.stop(null);
                                  refresh(() {
                                    working = true;
                                    error = null;
                                  });
                                  try {
                                    final done = await m.plan.signOut(
                                      a['client'] as String,
                                      forget: a['authorized'] != true,
                                    );
                                    if (c.mounted && !done)
                                      refresh(
                                        () => error =
                                            'Доступ на телефоне удалён. Отзыв на стороне OpenAI не подтверждён: отключи LEGION в настройках ChatGPT, если нужно.',
                                      );
                                  } catch (_) {
                                    if (c.mounted)
                                      refresh(
                                        () => error =
                                            'Не удалось обновить хранилище.',
                                      );
                                  } finally {
                                    if (c.mounted)
                                      refresh(() => working = false);
                                  }
                                },
                          child: Text(
                            a['authorized'] == true ? 'Выйти' : 'Убрать запись',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (working) ...[
            const LinearProgressIndicator(),
            const Text('Заверши вход в браузере, затем вернись в LEGION.'),
            TextButton(
              onPressed: m.plan.cancel,
              child: const Text('Отменить ожидание'),
            ),
          ],
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          FilledButton(
            onPressed: working ? null : () => connect(),
            child: const Text('Продолжить с ChatGPT'),
          ),
          TextButton(
            onPressed: () => device
                .invokeMethod<bool>('openChatGptPage', {
                  'url': 'https://chatgpt.com/settings/usage',
                })
                .catchError((Object _) {
                  flash('Не удалось открыть браузер.');
                  return false;
                }),
            child: const Text('Лимит приложения в ChatGPT'),
          ),
        ],
      );
    });
    m.plan.cancel();
    return selected;
  }

  Future<Data?> pickPlanModel(String account) async {
    if (!mounted) return null;
    Data? selected;
    final catalog = m.plan.models(account);
    await sheet(
      'Модели подписки',
      (refresh, c) => FutureBuilder<List<Data>>(
        future: catalog,
        builder: (c, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const LinearProgressIndicator();
          if (snapshot.hasError)
            return Text(
              snapshot.error is EngineException
                  ? (snapshot.error as EngineException).message
                  : 'Не удалось получить список моделей. Проверь сеть и вход в ChatGPT.',
            );
          if (snapshot.data!.isEmpty)
            return const Text(
              'OpenAI пока не вернул доступные модели для этого аккаунта.',
            );
          return Column(
            children: [
              for (final model in snapshot.data!)
                ListTile(
                  title: Text(str(model, 'name')),
                  subtitle: Text(str(model, 'slug')),
                  onTap: () {
                    selected = model;
                    Navigator.pop(c);
                  },
                ),
            ],
          );
        },
      ),
    );
    return selected;
  }

  Future<void> editAgent([Data? old]) async {
    final id = old?['id'] as String? ?? idNew();
    final name = TextEditingController(text: str(old, 'name')),
        handle = TextEditingController(text: str(old, 'handle'));
    final endpoint = TextEditingController(
          text: str(old, 'endpoint', baseUrls['aitunnel']!),
        ),
        model = TextEditingController(text: str(old, 'model')),
        key = TextEditingController();
    final prompt = TextEditingController(text: str(old, 'prompt')),
        memory = TextEditingController(text: str(old, 'memory')),
        glyph = TextEditingController(text: str(old, 'avatar'));
    final ins = TextEditingController(text: str(old, 'inRate')),
        outs = TextEditingController(text: str(old, 'outRate'));
    var provider = str(old, 'provider', 'aitunnel'),
        shade =
            old?['color'] as int? ?? colors[m.agents.length % colors.length];
    var deepseekEffort = str(old, 'deepseekEffort', 'low') == 'default'
        ? 'default'
        : 'low';
    var forget = false, saving = false;
    var planClient = str(old, 'chatgptClient'),
        modelName = str(old, 'modelName');
    final fromPlan = old?['provider'] == 'chatgpt';
    if (fromPlan) {
      try {
        await m.plan.load();
      } catch (_) {
        flash('Не удалось открыть аккаунт ChatGPT.');
      }
      if (!mounted) return;
    }
    String? error;
    await sheet(
      old == null ? 'Новый агент' : 'Настройки агента',
      (refresh, c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          inputField(name, 'Имя', maxLength: 35),
          inputField(handle, 'Имя для @ (латиница, цифры, _)', maxLength: 24),
          inputField(glyph, 'Аватар: буква или эмодзи', maxLength: 3),
          Wrap(
            spacing: 8,
            children: colors
                .map(
                  (n) => ChoiceChip(
                    label: Icon(
                      shade == n ? Icons.check : Icons.circle,
                      color: Color(n),
                      size: 18,
                    ),
                    selected: shade == n,
                    onSelected: (_) => refresh(() => shade = n),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: provider,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Сервис'),
            items: serviceLabels.entries
                .map(
                  (e) => DropdownMenuItem(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v == null) return;
              refresh(() {
                if (v != provider &&
                    (v == 'chatgpt' || provider == 'chatgpt')) {
                  model.clear();
                  modelName = '';
                  planClient = '';
                }
                provider = v;
                endpoint.text = baseUrls[v] ?? '';
                key.clear();
                forget = false;
              });
            },
          ),
          const SizedBox(height: 12),
          if (provider == 'chatgpt') ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.person_outline),
              onPressed: () async {
                final chosen = await chatGptAccounts(pick: true);
                if (chosen == null || !c.mounted) return;
                refresh(() {
                  if (chosen != planClient) {
                    model.clear();
                    modelName = '';
                  }
                  planClient = chosen;
                  error = null;
                });
                final picked = await pickPlanModel(chosen);
                if (picked != null && c.mounted)
                  refresh(() {
                    model.text = str(picked, 'slug');
                    modelName = str(picked, 'name');
                  });
              },
              label: Text(
                m.plan.hasPermission(planClient)
                    ? 'Аккаунт ChatGPT подключён'
                    : 'Подключить аккаунт ChatGPT',
              ),
            ),
            if (m.plan.hasPermission(planClient))
              OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome_outlined),
                onPressed: () async {
                  final picked = await pickPlanModel(planClient);
                  if (picked != null && c.mounted)
                    refresh(() {
                      model.text = str(picked, 'slug');
                      modelName = str(picked, 'name');
                    });
                },
                label: Text(modelName.isEmpty ? 'Выбрать модель' : modelName),
              ),
            const Text(
              'Запросы расходуют лимит подписки. Рублёвый бюджет LEGION и настройка токенов на ответ к ChatGPT не применяются; «Стоп» и лимит реплик действуют.',
            ),
          ],
          if (provider != 'demo' && provider != 'chatgpt') ...[
            inputField(model, 'Точный ID модели из каталога', maxLength: 100),
            if (provider == 'aitunnel')
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: model,
                builder: (context, value, child) =>
                    !isAitunnelDeepSeek(value.text)
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 11),
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('deepseek-$deepseekEffort'),
                          initialValue: deepseekEffort,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Рассуждение DeepSeek',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'low',
                              child: Text('Короткое'),
                            ),
                            DropdownMenuItem(
                              value: 'default',
                              child: Text('Как у модели'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) refresh(() => deepseekEffort = v);
                          },
                        ),
                      ),
              ),
            inputField(
              endpoint,
              'Базовый HTTPS-адрес API',
              maxLength: 270,
              type: TextInputType.url,
            ),
            inputField(
              key,
              old == null ? 'API-ключ' : 'Новый API-ключ (необязательно)',
              secret: true,
            ),
            if (old != null)
              CheckboxListTile(
                value: forget,
                title: const Text('Удалить сохранённый ключ'),
                onChanged: (v) => refresh(() => forget = v ?? false),
              ),
            const Text(
              'Без ключа запрос не уйдёт. Сообщения и выбранный контекст передаются этому сервису. Не вставляй ключ в промпт.',
            ),
            const SizedBox(height: 11),
            inputField(
              ins,
              'Ввод: ₽ за 1 млн токенов',
              type: const TextInputType.numberWithOptions(decimal: true),
            ),
            inputField(
              outs,
              'Вывод: ₽ за 1 млн токенов',
              type: const TextInputType.numberWithOptions(decimal: true),
            ),
            const Text(
              'Заполни оба тарифа для оценки расходов и лимита. Ноль означает бесплатный тариф.',
            ),
          ],
          const SizedBox(height: 14),
          inputField(
            prompt,
            'Характер и инструкции',
            maxLines: 4,
            maxLength: agentPromptLimit,
          ),
          inputField(memory, 'Память агента', maxLines: 5, maxLength: 4000),
          const Text(
            'Эти заметки получает только этот агент. Ты можешь их изменить или стереть.',
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    final alias = handle.text.trim().toLowerCase();
                    final uri = Uri.tryParse(endpoint.text.trim());
                    final valid =
                        uri != null &&
                        uri.scheme == 'https' &&
                        uri.host.isNotEmpty &&
                        uri.userInfo.isEmpty &&
                        !uri.hasQuery &&
                        !uri.hasFragment;
                    final a = double.tryParse(ins.text.replaceAll(',', '.')),
                        b = double.tryParse(outs.text.replaceAll(',', '.'));
                    String? issue;
                    if (name.text.trim().isEmpty ||
                        !RegExp(r'^[a-z0-9_]{1,24}$').hasMatch(alias)) {
                      issue = 'Заполни имя и адрес @ латиницей.';
                    } else if (m.agents.any(
                      (x) => x['id'] != id && x['handle'] == alias,
                    )) {
                      issue = 'Этот адрес @ уже используется.';
                    } else if (provider == 'chatgpt' &&
                        (!m.plan.hasPermission(planClient) ||
                            model.text.trim().isEmpty)) {
                      issue =
                          'Подключи аккаунт с разрешением на подписку и выбери модель.';
                    } else if (provider != 'demo' &&
                        provider != 'chatgpt' &&
                        (!valid || model.text.trim().isEmpty)) {
                      issue =
                          'Нужны ID модели и HTTPS-адрес без логина, параметров и якоря.';
                    } else if (provider != 'chatgpt' &&
                        (ins.text.trim().isNotEmpty ||
                            outs.text.trim().isNotEmpty) &&
                        (a == null ||
                            b == null ||
                            !a.isFinite ||
                            !b.isFinite ||
                            a < 0 ||
                            b < 0)) {
                      issue =
                          'Укажи два неотрицательных тарифа или оставь оба поля пустыми.';
                    }
                    if (issue != null) {
                      refresh(() => error = issue);
                      return;
                    }
                    refresh(() => saving = true);
                    final data = old ?? {'id': id};
                    final changed =
                        old != null &&
                        (provider != old['provider'] ||
                            endpoint.text.trim() != old['endpoint']);
                    try {
                      if (key.text.trim().isNotEmpty || forget || changed) {
                        await device.invokeMethod<void>('setKey', {
                          'id': id,
                          'key':
                              (forget ||
                                  provider == 'demo' ||
                                  provider == 'chatgpt')
                              ? ''
                              : key.text.trim(),
                        });
                      }
                      if (old == null) m.agents.add(data);
                      data.addAll({
                        'name': name.text.trim(),
                        'handle': alias,
                        'avatar': glyph.text.trim(),
                        'color': shade,
                        'provider': provider,
                        'endpoint': endpoint.text.trim(),
                        'model': model.text.trim(),
                        'deepseekEffort': deepseekEffort,
                        'modelName': provider == 'chatgpt' ? modelName : null,
                        'chatgptClient': provider == 'chatgpt'
                            ? planClient
                            : null,
                        'prompt': prompt.text.trim(),
                        'memory': memory.text.trim(),
                        'inRate': a,
                        'outRate': b,
                      });
                      await m.persist();
                      if (c.mounted) Navigator.pop(c);
                    } catch (_) {
                      if (c.mounted)
                        refresh(() {
                          error =
                              'Не удалось обновить ключ в хранилище Android.';
                          saving = false;
                        });
                    }
                  },
            child: Text(saving ? 'Сохранение…' : 'Сохранить'),
          ),
          if (old != null)
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!await confirm(
                        'Удалить агента?',
                        'Его профиль, ключ и память удалятся. Старые реплики останутся в чатах.',
                      ))
                        return;
                      try {
                        await device.invokeMethod<void>('setKey', {
                          'id': id,
                          'key': '',
                        });
                        m.agents.removeWhere((x) => x['id'] == id);
                        await m.persist();
                        if (c.mounted) Navigator.pop(c);
                      } catch (_) {
                        flash('Не удалось удалить ключ.');
                      }
                    },
              child: const Text('Удалить агента'),
            ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final ctl in [
        name,
        handle,
        endpoint,
        model,
        key,
        prompt,
        memory,
        glyph,
        ins,
        outs,
      ]) {
        ctl.dispose();
      }
    });
  }

  Future<void> editCard(bool personal, [Data? old]) async {
    final title = TextEditingController(
      text: str(old, 'title', personal ? 'Обо мне' : ''),
    );
    final body = TextEditingController(text: str(old, 'text'));
    String? error;
    await sheet(
      personal ? 'Общий контекст' : 'Карточка истории',
      (refresh, c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!personal) inputField(title, 'Название истории', maxLength: 70),
          OutlinedButton.icon(
            onPressed: () async {
              try {
                final txt = await device.invokeMethod<String>('importText');
                if (txt == null || !c.mounted) return;
                if (body.text.trim().isNotEmpty &&
                    !await confirm(
                      'Заменить текст?',
                      'Импорт заменит текст в этом редакторе.',
                    ))
                  return;
                if (c.mounted)
                  refresh(() {
                    body.text = txt;
                    error = null;
                  });
              } catch (_) {
                if (c.mounted)
                  refresh(
                    () => error =
                        'Не удалось открыть TXT или MD в UTF-8. Лимит: 128 КБ.',
                  );
              }
            },
            icon: const Icon(Icons.upload_file),
            label: const Text('Загрузить TXT / Markdown'),
          ),
          const SizedBox(height: 10),
          inputField(body, 'Текст для моделей', maxLines: 10),
          const Text(
            'Хранится на телефоне. Перед отправкой карточку можно включить в настройках конкретного чата. Длинный текст сохраняется полностью, в запрос попадёт только его начало.',
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (title.text.trim().isEmpty ||
                  body.text.trim().isEmpty ||
                  body.text.length > 131072) {
                refresh(
                  () => error =
                      'Заполни название и текст. Максимум 131 072 знака.',
                );
                return;
              }
              final data =
                  old ??
                  {'id': idNew(), 'kind': personal ? 'profile' : 'story'};
              if (old == null) m.cards.add(data);
              data.addAll({
                'title': title.text.trim(),
                'text': body.text.trim(),
              });
              Navigator.pop(c);
              await m.persist();
            },
            child: const Text('Сохранить карточку'),
          ),
          if (old != null)
            TextButton(
              onPressed: () async {
                if (!await confirm(
                  'Удалить карточку?',
                  'Она исчезнет из библиотеки. Уже отправленные сообщения не меняются.',
                ))
                  return;
                m.cards.removeWhere((x) => x['id'] == old['id']);
                for (final room in m.chats) {
                  if (personal) {
                    room['profileFor'] = <String>[];
                  } else {
                    room['cards'] = ids(room['cards'])..remove(old['id']);
                  }
                }
                if (c.mounted) Navigator.pop(c);
                await m.persist();
              },
              child: const Text('Удалить карточку'),
            ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      title.dispose();
      body.dispose();
    });
  }

  Future<void> editLimits() async {
    final n = TextEditingController(text: '${m.replies}'),
        o = TextEditingController(text: '${m.outputMax}'),
        b = TextEditingController(text: '${m.budget}');
    String? error;
    await sheet(
      'Лимиты обсуждения',
      (refresh, c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          inputField(
            n,
            'Реплик за обсуждение (1–20)',
            type: TextInputType.number,
          ),
          inputField(
            o,
            'Токенов вывода на ответ (64–4000)',
            type: TextInputType.number,
          ),
          inputField(
            b,
            'Бюджет на запуск, ₽ (0 — выключен)',
            type: const TextInputType.numberWithOptions(decimal: true),
          ),
          const Text(
            'Для API по ключу приложение оценивает следующий запрос до отправки и останавливается, если он может выйти за бюджет. Это не гарантия счета сервиса: тарифы задаются вручную; уже отправленный запрос может быть оплачен даже после остановки.',
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              final nn = int.tryParse(n.text),
                  oo = int.tryParse(o.text),
                  bb = double.tryParse(b.text.replaceAll(',', '.'));
              if (nn == null ||
                  nn < 1 ||
                  nn > 20 ||
                  oo == null ||
                  oo < 64 ||
                  oo > 4000 ||
                  bb == null ||
                  bb < 0 ||
                  !bb.isFinite) {
                refresh(() => error = 'Проверь пределы и бюджет.');
                return;
              }
              m.replies = nn;
              m.outputMax = oo;
              m.budget = bb;
              Navigator.pop(c);
              await m.persist();
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      n.dispose();
      o.dispose();
      b.dispose();
    });
  }

  Future<void> shareHistory() async {
    final room = m.chat;
    if (room == null) return;
    try {
      final rows = await m.store.history(room['id'] as String, limit: null);
      final result = StringBuffer('# ${str(room, 'title')}\n\n');
      for (final x in rows) {
        result.writeln(
          '## ${str(x, 'name')} · ${str(x, 'at')}\n\n${str(x, 'text')}\n',
        );
      }
      await device.invokeMethod<bool>('exportText', {
        'name': 'LEGION-chat.md',
        'text': result.toString(),
      });
    } catch (_) {
      flash('Не удалось сохранить переписку.');
    }
  }

  Color agentColor(Data data) {
    final c = Color(data['color'] as int? ?? colors[0]);
    return dark ? c : Color.lerp(c, ink, .55)!;
  }

  Widget avatar(Data a) {
    final tone = Color(a['color'] as int? ?? colors[0]);
    final glyph = str(a, 'avatar').trim(), name = str(a, 'name').trim();
    final display = glyph.isNotEmpty
        ? glyph.characters.take(2).toString()
        : name.isEmpty
        ? '?'
        : name.characters.first.toUpperCase();
    return CircleAvatar(
      radius: 18,
      backgroundColor: tone,
      foregroundColor: ink,
      child: Text(
        display,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
    );
  }

  Widget sectionLead(
    String eyebrow,
    String title,
    String desc,
    IconData icon,
    VoidCallback? action,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 12, 19, 21),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow,
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 29,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (action != null)
                FilledButton.tonal(onPressed: action, child: Icon(icon)),
            ],
          ),
          const SizedBox(height: 3),
          Text(desc, style: TextStyle(color: muted, height: 1.55)),
        ],
      ),
    );
  }

  Widget tile({
    required IconData icon,
    required String title,
    required String sub,
    VoidCallback? action,
    Widget? leading,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: ListTile(
          leading: leading ?? Icon(icon),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: action == null ? null : const Icon(Icons.chevron_right),
          onTap: action,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 15,
            vertical: 5,
          ),
        ),
      ),
    );
  }

  Future<void> infoDialog(String title, List<String> paragraphs) async {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final paragraph in paragraphs)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(paragraph),
              ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  }

  Future<void> storageInfo() => infoDialog('Хранение на устройстве', const [
    'Переписка, карточки контекста, профили и память агентов хранятся в локальной базе на телефоне. Их можно открыть без интернета.',
    'API-ключи и данные входа ChatGPT лежат отдельно, в зашифрованном хранилище Android. В экспорт переписки они не попадают.',
    'При обычном обновлении приложения данные сохраняются. Удаление приложения стирает локальные данные. Полного резервного копирования пока нет: нужную переписку можно сохранить в Markdown через меню чата.',
  ]);

  Future<void> networkInfo() => infoDialog('Что уходит в сеть', const [
    'Для каждого ответа LEGION передаёт выбранному сервису последние реплики с именами авторов, инструкции и заметки отвечающего агента, а также карточки, которые ты подключила к этому чату. «Обо мне» отправляется только выбранным агентам.',
    'Через AITunnel данные идут через AITunnel к поставщику модели. Через подписку ChatGPT запрос направляется прямо в OpenAI. Правила обработки данных зависят от сервиса.',
    'Другие агенты в группе видят общие реплики: если участник повторил личную деталь, она может попасть в следующий запрос даже после отключения карточки.',
    'Переписка целиком, невыбранные карточки и память других агентов не отправляются. Ключи и данные входа хранятся отдельно, не попадают в сообщения и экспорт. В демо-режиме запросы в сеть не уходят.',
  ]);

  Future<void> openDemo() async {
    Data? room;
    for (final candidate in m.chats) {
      final participants = ids(candidate['members']);
      if (participants.length >= 2 &&
          participants.every(
            (id) => m.find(m.agents, id)?['provider'] == 'demo',
          )) {
        room = candidate;
        break;
      }
    }
    if (room == null) {
      final demos = m.agents
          .where((a) => a['provider'] == 'demo')
          .take(2)
          .toList();
      final nameList = ['Нова', 'Эхо'];
      while (demos.length < 2) {
        final id = idNew(), i = demos.length;
        final agent = {
          'id': id,
          'name': nameList[i],
          'provider': 'demo',
          'color': colors[i],
          'avatar': i == 0 ? 'Н' : 'Э',
          'handle': 'demo_${id.split('_').last}',
          'memory': '',
          'prompt': '',
        };
        m.agents.add(agent);
        demos.add(agent);
      }
      room = {
        'id': idNew(),
        'title': 'Философский клуб · демо',
        'members': demos.map((a) => a['id']).toList(),
        'cards': <String>[],
        'mode': 1,
      };
      m.chats.add(room);
      await m.persist();
    }
    if (!mounted) return;
    setState(() => tab = 0);
    open(room['id'] as String);
  }

  Widget homeSection() {
    switch (tab) {
      case 0:
        return ListView(
          children: [
            sectionLead(
              'КОМНАТЫ',
              'Чаты',
              'Разные модели, один разговор.',
              Icons.add,
              () => editRoom(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                children: [
                  if (m.chats.isEmpty)
                    tile(
                      icon: Icons.forum_outlined,
                      title: 'Пока тихо',
                      sub: 'Создай групповой или личный чат.',
                    ),
                  ...m.chats.reversed.map((r) {
                    final n = ids(
                      r['members'],
                    ).where((id) => m.find(m.agents, id) != null).length;
                    return tile(
                      icon: Icons.forum_outlined,
                      title: str(r, 'title'),
                      sub: n == 1 ? 'Личный чат' : 'Группа · агентов: $n',
                      action: () => open(r['id'] as String),
                    );
                  }),
                ],
              ),
            ),
          ],
        );
      case 1:
        return ListView(
          children: [
            sectionLead(
              'СОБЕСЕДНИКИ',
              'Агенты',
              'Модель, характер и своя память у каждого.',
              Icons.person_add_alt_1,
              () => editAgent(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                children: [
                  ...m.agents.map(
                    (a) => tile(
                      icon: Icons.person_outline,
                      leading: avatar(a),
                      title: str(a, 'name'),
                      sub:
                          '@${a['handle']} · ${serviceLabels[a['provider']] ?? a['provider']}',
                      action: () => editAgent(a),
                    ),
                  ),
                  if (m.agents.isEmpty)
                    tile(
                      icon: Icons.person_outline,
                      title: 'Нет агентов',
                      sub: 'Добавь модель или агент для демо.',
                    ),
                ],
              ),
            ),
          ],
        );
      case 2:
        final hasProfile = m.cards
            .where((x) => x['kind'] == 'profile')
            .firstOrNull;
        return ListView(
          children: [
            sectionLead(
              'ЛИЧНАЯ БИБЛИОТЕКА',
              'Контекст',
              'Файлы не отправляются, пока ты не подключишь их к чату.',
              Icons.add,
              () => editCard(profiles, profiles ? hasProfile : null),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('Обо мне')),
                      ButtonSegment(value: false, label: Text('Истории')),
                    ],
                    selected: {profiles},
                    onSelectionChanged: (v) =>
                        setState(() => profiles = v.single),
                  ),
                  const SizedBox(height: 15),
                  if (profiles)
                    tile(
                      icon: Icons.badge_outlined,
                      title: hasProfile == null
                          ? 'Добавить профиль'
                          : 'Обо мне',
                      sub: hasProfile == null
                          ? 'Как с тобой говорить и что о тебе знать.'
                          : '${str(hasProfile, 'text').length} знаков · назначается по агентам',
                      action: () => editCard(true, hasProfile),
                    ),
                  if (!profiles) ...[
                    ...m.cards
                        .where((x) => x['kind'] == 'story')
                        .map(
                          (x) => tile(
                            icon: Icons.bookmark_outline,
                            title: str(x, 'title'),
                            sub:
                                '${str(x, 'text').length} знаков · подключается к чату',
                            action: () => editCard(false, x),
                          ),
                        ),
                    if (!m.cards.any((x) => x['kind'] == 'story'))
                      tile(
                        icon: Icons.note_add_outlined,
                        title: 'Добавить историю',
                        sub: 'TXT, Markdown или текст вручную.',
                        action: () => editCard(false),
                      ),
                  ],
                ],
              ),
            ),
          ],
        );
      default:
        return ListView(
          children: [
            sectionLead(
              'LEGION · 0.2.4',
              'Настройки',
              'Без регистрации, рекламы и собственного сервера.',
              Icons.settings,
              null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Тема',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<int>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: 0, label: Text('Системная')),
                              ButtonSegment(value: 1, label: Text('Светлая')),
                              ButtonSegment(value: 2, label: Text('Тёмная')),
                            ],
                            selected: {m.theme},
                            onSelectionChanged: (set) {
                              m.theme = set.single;
                              m.persist();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  tile(
                    icon: Icons.account_circle_outlined,
                    title: 'Подписка ChatGPT',
                    sub: 'Подключить аккаунт, проверить разрешение или выйти.',
                    action: () => chatGptAccounts(),
                  ),
                  tile(
                    icon: Icons.toll,
                    title: 'Расходы и лимиты',
                    sub:
                        '${m.replies} авт. реплик · ${m.outputMax} токенов на ответ · ${m.budget > 0 ? '${m.budget} ₽' : 'без лимита в ₽'}',
                    action: editLimits,
                  ),
                  tile(
                    icon: Icons.lock_outline,
                    title: 'Хранение на устройстве',
                    sub: 'Где лежат переписка, память и ключи.',
                    action: storageInfo,
                  ),
                  tile(
                    icon: Icons.cloud_outlined,
                    title: 'Что уходит в сеть',
                    sub:
                        'Какие данные получают OpenAI, AITunnel и другие сервисы.',
                    action: networkInfo,
                  ),
                  tile(
                    icon: Icons.science_outlined,
                    title: 'Проверка без ключа',
                    sub:
                        'Открыть демо-чат. Работает без интернета и не расходует подписку.',
                    action: openDemo,
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }

  Widget bubble(Data row) {
    final user = row['role'] == 'user';
    final memory = str(row, 'memory');
    final active = m.find(m.agents, row['agent'] as String?);
    final input = row['input'],
        output = row['output'],
        cost = row['cost'] as num?;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: user
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          if (!user) ...[avatar(row), const SizedBox(width: 8)],
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 580),
              padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
              decoration: BoxDecoration(
                color: user
                    ? (dark ? mist : const Color(0xffddd8d1))
                    : (dark ? slate : const Color(0xffeee9e2)),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(user ? 17 : 5),
                  topRight: Radius.circular(user ? 5 : 17),
                  bottomLeft: const Radius.circular(17),
                  bottomRight: const Radius.circular(17),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!user)
                    Text(
                      str(row, 'name'),
                      style: TextStyle(
                        color: agentColor(row),
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  if (!user) const SizedBox(height: 4),
                  if (str(row, 'text').isNotEmpty)
                    SelectableText(
                      str(row, 'text'),
                      style: const TextStyle(fontSize: 15, height: 1.52),
                    ),
                  if (input != null || output != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${input ?? '—'} ↗  ·  ${output ?? '—'} ↙${cost == null ? '' : '  ·  ≈ ${cost.toStringAsFixed(4)} ₽'}',
                        style: TextStyle(fontSize: 10, color: muted),
                      ),
                    ),
                  if (memory.isNotEmpty && active != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'В память: $memory',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    if (str(active, 'memory').split('\n').contains(memory))
                      const Text(
                        'Сохранено в памяти',
                        style: TextStyle(fontSize: 11),
                      )
                    else
                      TextButton.icon(
                        onPressed: () async {
                          if (!await confirm(
                            'Сохранить заметку?',
                            'Она будет передаваться агенту ${active['name']} в других его чатах.',
                          ))
                            return;
                          final next = [
                            str(active, 'memory'),
                            memory,
                          ].where((s) => s.isNotEmpty).join('\n');
                          if (next.length > 4000) {
                            flash(
                              'Память заполнена. Освободи место в настройках агента.',
                            );
                            return;
                          }
                          active['memory'] = next;
                          await m.persist();
                        },
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: const Text('Запомнить'),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> mentions() async {
    final list = m.members;
    if (list.isEmpty) {
      flash('Сначала добавь агента в этот чат.');
      return;
    }
    await sheet(
      'Кому ответить',
      (refresh, c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Адресный режим. Можно выбрать нескольких собеседников.'),
          ...list.map(
            (a) => CheckboxListTile(
              value: chosen.contains(a['id']),
              secondary: avatar(a),
              title: Text('@${a['handle']}'),
              subtitle: Text(str(a, 'name')),
              onChanged: (v) => refresh(
                () => v == true
                    ? chosen.add(a['id'] as String)
                    : chosen.remove(a['id']),
              ),
            ),
          ),
          FilledButton(
            onPressed: () {
              m.chat?['mode'] = 0;
              Navigator.pop(c);
              m.persist();
            },
            child: const Text('Готово'),
          ),
        ],
      ),
    );
    if (mounted) setState(() {});
  }

  Widget chatScreen() {
    final room = m.chat!;
    final mode = room['mode'] as int? ?? 1;
    final activeCards = ids(
      room['cards'],
    ).map((id) => m.find(m.cards, id)).whereType<Data>().toList();
    final profileFor = ids(room['profileFor'])
        .map((id) => m.find(m.agents, id))
        .whereType<Data>()
        .map((a) => str(a, 'name'))
        .toList();
    final members = m.members;
    final usageIn = m.messages.fold<int>(
      0,
      (n, x) => n + (x['input'] as int? ?? 0),
    );
    final usageOut = m.messages.fold<int>(
      0,
      (n, x) => n + (x['output'] as int? ?? 0),
    );
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'К чатам',
          onPressed: () => m.select(null),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              str(room, 'title'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
            ),
            Text(
              'Агентов: ${members.length}',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Действия чата',
            onSelected: (v) async {
              if (v == 'settings') {
                await editRoom(room);
              }
              if (v == 'export') {
                await shareHistory();
              }
              if (v == 'delete' &&
                  await confirm(
                    'Удалить чат?',
                    'Переписка удалится только с этого телефона.',
                  ))
                await m.remove();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'settings',
                child: Text('Участники и контекст'),
              ),
              PopupMenuItem(
                value: 'export',
                child: Text('Выгрузить переписку'),
              ),
              PopupMenuItem(value: 'delete', child: Text('Удалить чат')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  child: TextButton.icon(
                    onPressed: () => editRoom(room),
                    icon: const Icon(Icons.bookmark_border, size: 17),
                    label: Text(
                      activeCards.isEmpty && profileFor.isEmpty
                          ? 'Контекст не подключён'
                          : [
                              ...activeCards.map((c) => str(c, 'title')),
                              if (profileFor.isNotEmpty)
                                'Обо мне → ${profileFor.join(', ')}',
                            ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (usageIn > 0 || usageOut > 0)
                  Text(
                    'В загруженной ленте: $usageIn вх. / $usageOut вых. токенов',
                    style: TextStyle(fontSize: 10, color: muted),
                  ),
                Expanded(
                  child: m.messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(25),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.forum_outlined,
                                  size: 41,
                                  color: muted,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  m.loading ? 'Загружаю…' : 'С чего начнём?',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 21,
                                  ),
                                ),
                                if (members.isNotEmpty &&
                                    members.every(
                                      (a) => a['provider'] == 'demo',
                                    )) ...[
                                  const Text(
                                    'Демо без сети: ответы будут тестовыми.',
                                    textAlign: TextAlign.center,
                                  ),
                                  OutlinedButton(
                                    onPressed: () {
                                      input.text =
                                          'Может ли существовать сознание без эмоций?';
                                      focus.requestFocus();
                                    },
                                    child: const Text(
                                      'Вставить пример вопроса',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          reverse: true,
                          controller: scroll,
                          padding: const EdgeInsets.fromLTRB(13, 10, 13, 12),
                          itemCount: m.messages.length + (m.more ? 1 : 0),
                          itemBuilder: (_, i) => i == m.messages.length
                              ? TextButton(
                                  onPressed: m.loading ? null : m.older,
                                  child: const Text('Ещё сообщения'),
                                )
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: bubble(
                                    m.messages[m.messages.length - 1 - i],
                                  ),
                                ),
                        ),
                ),
                if (m.speaking != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 3, 14, 2),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        m.discussionRound == null
                            ? '${m.speaking} отвечает…'
                            : 'Круг ${m.discussionRound} · ${m.speaking} отвечает…',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                  ),
                if (m.notice != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 3, 14, 4),
                    child: Text(
                      m.notice!,
                      style: TextStyle(color: muted, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                  child: Row(
                    children: List.generate(
                      3,
                      (i) => Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: mode == i
                              ? FilledButton(
                                  style: FilledButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: () => {},
                                  child: Text(
                                    labels[i],
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                )
                              : FilledButton.tonal(
                                  style: FilledButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: m.busy
                                      ? null
                                      : () {
                                          room['mode'] = i;
                                          m.persist();
                                        },
                                  child: Text(
                                    labels[i],
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (mode == 0 && chosen.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 5,
                        children: members
                            .where((a) => chosen.contains(a['id']))
                            .map(
                              (a) => InputChip(
                                label: Text('@${a['handle']}'),
                                onDeleted: () =>
                                    setState(() => chosen.remove(a['id'])),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 5, 12, 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: input,
                          focusNode: focus,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: 12000,
                          textInputAction: TextInputAction.newline,
                          decoration: InputDecoration(
                            hintText: 'Сообщение…',
                            counterText: '',
                            prefixIcon: IconButton(
                              onPressed: m.busy ? null : mentions,
                              tooltip: 'Выбрать через @',
                              icon: const Icon(Icons.alternate_email),
                            ),
                          ),
                        ),
                      ),
                      if (m.busy) ...[
                        const SizedBox(width: 6),
                        IconButton.filledTonal(
                          tooltip: 'Стоп',
                          onPressed: () => m.stop(),
                          icon: const Icon(Icons.stop_rounded),
                        ),
                      ],
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: m.busy ? 'Вмешаться и отправить' : 'Отправить',
                        onPressed: m.loading ? null : submit,
                        icon: const Icon(Icons.send_outlined),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!m.ready)
      return Scaffold(
        body: Center(
          child: m.failure == null
              ? const CircularProgressIndicator()
              : Text(m.failure!),
        ),
      );
    if (m.chat != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) m.select(null);
        },
        child: chatScreen(),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.hub_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 24,
            ),
            const SizedBox(width: 9),
            const Text(
              'LEGION',
              style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.w900),
            ),
          ],
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: homeSection(),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            label: 'Чаты',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            label: 'Агенты',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmarks_outlined),
            label: 'Контекст',
          ),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Настройки'),
        ],
      ),
    );
  }
}
