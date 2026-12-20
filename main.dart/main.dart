import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:path_provider/path_provider.dart';

const geminiKey = String.fromEnvironment('GEMINI_API_KEY');
const groqKey = String.fromEnvironment('GROQ_API_KEY');
const routerKey = String.fromEnvironment('OPENROUTER_API_KEY');
final navKey = GlobalKey<NavigatorState>();
bool ghostArmed = false;
bool sessionUnlocked = false;
const home = MethodChannel('hsisa/home');

void main() => runApp(const HsisaApp());

class HsisaApp extends StatefulWidget {
  const HsisaApp({super.key});
  @override
  State<HsisaApp> createState() => _AppState();
}

class _AppState extends State<HsisaApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s != AppLifecycleState.resumed) return;
    var pending = false;
    try {
      pending = await home.invokeMethod<bool>('consumeLock') ?? false;
    } catch (_) {}
    if (pending) {
      sessionUnlocked = false;
      navKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const GhostPage()),
        (r) => false,
      );
    }
  }
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B12),
      ),
      home: const ChatPage(),
    );
  }
}

Future<String?> aiText(String prompt, {String? system, int tokens = 500}) async {
  if (geminiKey.isNotEmpty) {
    for (final model in ['gemini-3-flash', 'gemini-2.5-flash']) {
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiKey',
        ));
        req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        req.headers.set('x-goog-api-key', geminiKey);
        req.add(utf8.encode(jsonEncode({
          if (system != null)
            'systemInstruction': {'parts': [{'text': system}]},
          'contents': [{'role': 'user', 'parts': [{'text': prompt}]}],
          'generationConfig': {'maxOutputTokens': tokens},
        })));
        final res = await req.close().timeout(const Duration(seconds: 20));
        final txt = await res.transform(utf8.decoder).join();
        if (res.statusCode == 200) {
          final data = jsonDecode(txt) as Map<String, dynamic>;
          final parts = (data['candidates'] as List?)?.first['content']?['parts'] as List?;
          final out = parts?.map((p) => p['text'] ?? '').join().trim() ?? '';
          if (out.isNotEmpty) return out;
        }
      } catch (_) {} finally {
        client.close();
      }
    }
  }
  for (final cfg in [
    ['https://api.groq.com/openai/v1/chat/completions', groqKey],
    ['https://openrouter.ai/api/v1/chat/completions', routerKey],
  ]) {
    if (cfg[1].isEmpty) continue;
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(cfg[0]));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      req.add(utf8.encode(jsonEncode({
        'model': 'openai/gpt-oss-120b',
        'max_tokens': tokens,
        'messages': [
          if (system != null) {'role': 'system', 'content': system},
          {'role': 'user', 'content': prompt},
        ],
      })));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final txt = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final data = jsonDecode(txt) as Map<String, dynamic>;
        final out = (data['choices'] as List?)?.first['message']?['content'] ?? '';
        if (out.toString().trim().isNotEmpty) return out.toString().trim();
      }
    } catch (_) {} finally {
      client.close();
    }
  }
  return null;
}

Future<Uint8List?> aiImage(String prompt, Uint8List? input) async {
  if (geminiKey.isEmpty) return null;
  for (final model in ['gemini-3-pro-image', 'gemini-2.5-flash-image']) {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiKey',
      ));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set('x-goog-api-key', geminiKey);
      req.add(utf8.encode(jsonEncode({
        'contents': [{'role': 'user', 'parts': [
          {'text': prompt},
          if (input != null)
            {'inlineData': {'mimeType': 'image/jpeg', 'data': base64Encode(input)}},
        ]}],
        'generationConfig': {'responseModalities': ['TEXT', 'IMAGE']},
      })));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final txt = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final data = jsonDecode(txt) as Map<String, dynamic>;
        final parts = (data['candidates'] as List?)?.first['content']?['parts'] as List?;
        for (final part in parts ?? []) {
          final b64 = part['inlineData']?['data'];
          if (b64 != null) return base64Decode(b64);
        }
      }
    } catch (_) {} finally {
      client.close();
    }
  }
  return null;
}

class Msg {
  final String text;
  final bool user;
  final Uint8List? image;
  const Msg(this.text, this.user, [this.image]);
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatState();
}

class _ChatState extends State<ChatPage> {
  final controller = TextEditingController();
  final scroll = ScrollController();
  int mode = 0;
  XFile? selected;
  bool loading = false;
  final messages = <Msg>[
    const Msg('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور، ونبدلو تصاورك.', false),
  ];

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  Future<void> send() async {
    if (loading) return;
    final text = controller.text.trim();
    if (text.isEmpty) return;
    if (text == '/hsisa') {
      controller.clear();
      Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage()));
      return;
    }
    final image = selected == null ? null : await selected!.readAsBytes();
    controller.clear();
    setState(() {
      messages.add(Msg(text, true, image));
      selected = null;
      loading = true;
    });
    bottom();
    try {
      if (mode == 0) {
        final out = await aiText(text,
            system: 'أنت Hsisa، جاوب بالدارجة إلا هضر معاك بالدارجة. كن مختصراً.');
        if (mounted) {
          setState(() => messages.add(Msg(out ?? 'السيرفر عامر، عاود من بعد.', false)));
        }
      } else {
        final bytes = await aiImage(text, image);
        if (bytes != null) {
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/hsisa_vault/tsawer');
          await dir.create(recursive: true);
          await File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg')
              .writeAsBytes(bytes);
        }
        if (mounted) {
          setState(() => messages.add(Msg(
              bytes == null ? 'السيرفر عامر، عاود من بعد.' : 'ها هي التصويرة، في /k في tsawer.',
              false, bytes)));
        }
      }
    } catch (_) {
      if (mounted) setState(() => messages.add(const Msg('وقع خطأ، عاود جرب.', false)));
    } finally {
      if (mounted) setState(() => loading = false);
      bottom();
    }
  }

  Widget modeBtn(String label, int value, IconData icon) {
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => mode = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: mode == value ? const Color(0xFF7C3AED) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label)],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF141422),
        title: const Text('Hsisa'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              modeBtn('هضرة', 0, Icons.chat),
              modeBtn('صاوب تصويرة', 1, Icons.image),
              modeBtn('بدل تصويرة', 2, Icons.edit),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: messages.length + (loading ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == messages.length) return const Text('Hsisa كيفكر...');
                final msg = messages[i];
                return Align(
                  alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(context).size.width * 0.85),
                    decoration: BoxDecoration(
                      color: msg.user
                          ? const Color(0xFF7C3AED)
                          : const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (msg.image != null) Image.memory(msg.image!),
                        if (msg.image != null) const SizedBox(height: 8),
                        SelectableText(msg.text,
                            style: const TextStyle(fontSize: 16, height: 1.5)),
                        if (!msg.user)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            TextButton(
                              onPressed: () =>
                                  Clipboard.setData(ClipboardData(text: msg.text)),
                              child: const Text('Copy'),
                            ),
                            if (msg.image != null)
                              TextButton(
                                onPressed: () async {
                                  try {
                                    await Gal.putImageBytes(msg.image!,
                                        name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}');
                                  } catch (_) {}
                                },
                                child: const Text('Save'),
                              ),
                          ]),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (selected != null)
            Row(children: [
              Image.file(File(selected!.path), width: 55, height: 55, fit: BoxFit.cover),
              const Expanded(child: Text('التصويرة واجدة')),
              IconButton(
                  onPressed: () => setState(() => selected = null),
                  icon: const Icon(Icons.close)),
            ]),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                IconButton.filled(
                  onPressed: () async {
                    final img =
                        await ImagePicker().pickImage(source: ImageSource.gallery);
                    if (img != null) {
                      setState(() {
                        selected = img;
                        mode = 2;
                      });
                    }
                  },
                  icon: const Icon(Icons.add_photo_alternate),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: controller,
                    onSubmitted: (_) => send(),
                    decoration: InputDecoration(
                      hintText: 'كتب هنا...',
                      filled: true,
                      fillColor: const Color(0xFF1E1E2E),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: loading ? null : send,
                  icon: const Icon(Icons.send),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override
  State<GhostPage> createState() => _GhostState();
}

class _GhostState extends State<GhostPage> with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7);
  static Color dim = const Color(0xFF7C3AED);
  static const green = Color(0xFF22C55E);
  static const infoBlue = Color(0xFF29B6F6);

  bool locked = !sessionUnlocked;
  bool exitMode = false;
  bool busy = false;
  bool showIntro = false;
  bool live = false;
  bool filesMode = false;
  bool naming = false;
  bool noting = false;
  bool shift = false;
  bool xMode = false;
  bool xKeyboard = false;
  bool launchMode = false;
  int introPhase = 0;
  int reveal = sessionUnlocked ? 5 : 0;
  int playerIndex = 0;
  int kbMode = 0;
  int xCounter = 0;
  double font = 12.5;
  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  String lastGen = '';
  String pendingAction = '';
  String wGrey = '';
  String wGreen = '';
  List<dynamic> pending = [];
  List<dynamic> allApps = [];
  DateTime now = DateTime.now();
  Timer? clockTimer;
  Timer? xTimer;
  late final AnimationController globeAnim;
  final scroll = ScrollController();
  final introLines = <String>[];
  final xLines = <String>[];
  final players = List.generate(12, (_) => AudioPlayer());
  final glass = AudioPlayer();
  final tts = FlutterTts();
  Directory? vault;
  List<String> folders = [];
  String? openFolder;
  List<File> vaultFiles = [];

  final lines = sessionUnlocked
      ? <String>['Ghost Console version 2.0-h', '', 'Type /ch for commands', '']
      : <String>[];

  bool checkPw(String t) =>
      sha256.convert(utf8.encode(t)).toString() ==
      sha256.convert(utf8.encode('_hsisa_')).toString();

  void keySound() {
    HapticFeedback.lightImpact();
    final p = players[playerIndex++ % players.length];
    p.stop()
        .then((_) => p.play(AssetSource('key.mp3'), mode: PlayerMode.lowLatency))
        .catchError((_) {});
  }

  Future<void> shatter() async {
    glass.stop().then((_) => glass.play(AssetSource('glass.mp3'))).catchError((_) {});
    for (var i = 0; i < 8; i++) {
      HapticFeedback.heavyImpact();
      await Future.delayed(const Duration(milliseconds: 110));
    }
  }

  Future<void> loadVault() async {
    final docs = await getApplicationDocumentsDirectory();
    vault = Directory('${docs.path}/hsisa_vault');
    if (!await vault!.exists()) await vault!.create(recursive: true);
    folders = vault!.listSync().whereType<Directory>()
        .map((d) => d.path.split('/').last).toList()..sort();
    if (openFolder != null) {
      final dir = Directory('${vault!.path}/$openFolder');
      vaultFiles = dir.existsSync() ? dir.listSync().whereType<File>().toList() : [];
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    globeAnim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
    loadVault();
    if (sessionUnlocked) {
      InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true)
          .then((a) {
        if (mounted) setState(() => allApps = a);
      }).catchError((_) {});
    }
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !locked && !showIntro && !xMode && !launchMode) {
        setState(() => now = DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    clockTimer?.cancel();
    xTimer?.cancel();
    globeAnim.dispose();
    scroll.dispose();
    tts.stop();
    for (final p in players) p.dispose();
    glass.dispose();
    super.dispose();
  }

  Widget movingMap(double size) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: globeAnim,
        builder: (context, child) {
          return CustomPaint(
            size: Size(size, size),
            painter: RadarPainter(globeAnim.value),
          );
        },
      ),
    );
  }

  void toggleX() {
    if (xMode) {
      xTimer?.cancel();
      setState(() { xMode = false; xKeyboard = false; });
      add('X MODE :: OFF');
      return;
    }
    setState(() { xMode = true; xKeyboard = false; xLines.clear(); });
    final rnd = Random();
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (!mounted || !xMode) return;
      setState(() {
        for (var i = 0; i < 10; i++) {
          xCounter++;
          final body = List.generate(60, (_) => chars[rnd.nextInt(chars.length)]).join();
          xLines.add('${xCounter.toRadixString(16).padLeft(6, '0')} $body');
        }
        if (xLines.length > 100) xLines.removeRange(0, xLines.length - 100);
      });
    });
  }

  void add(String t) => addMany([t]);
  void addMany(List<String> ls) {
    setState(() {
      lines.addAll(ls);
      if (lines.length > 900) lines.removeRange(0, lines.length - 900);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void updateLive() {
    if (locked || filesMode) return;
    final line = 'ghost@hsisa:~\$ $input▌';
    setState(() {
      if (live && lines.isNotEmpty) {
        lines[lines.length - 1] = line;
      } else {
        lines.add(line);
        live = true;
      }
    });
  }

  void removeLive() {
    if (live && lines.isNotEmpty) setState(() => lines.removeLast());
    live = false;
  }

  Future<void> typeOut(List<String> ls) async {
    for (final line in ls) {
      if (!mounted) return;
      if (line.isEmpty) { add(''); continue; }
      final words = line.split(' ');
      add(words.first);
      keySound();
      var shown = words.first;
      for (var i = 1; i < words.length; i++) {
        if (!mounted) return;
        shown += ' ${words[i]}';
        setState(() => lines[lines.length - 1] = shown);
        keySound();
        await Future.delayed(const Duration(milliseconds: 45));
      }
    }
  }

  void press(String key) {
    if (busy || showIntro) return;
    keySound();
    if (key == '⌫') {
      if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1));
    } else if (key == 'SPACE') {
      setState(() => input += ' ');
    } else if (key == '⇧') {
      setState(() => shift = !shift);
      return;
    } else if (key == '123') {
      setState(() => kbMode = 1);
      return;
    } else if (key == '#+=') {
      setState(() => kbMode = 2);
      return;
    } else if (key == 'ABC') {
      setState(() => kbMode = 0);
      return;
    } else {
      setState(() => input += shift && kbMode == 0 ? key.toUpperCase() : key);
    }
    updateLive();
  }

  Future<void> speak() async {
    final h = DateTime.now().hour;
    final greet = h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
    try {
      await tts.setLanguage('en-US');
      await tts.setPitch(0.7);
      await tts.setSpeechRate(0.45);
      await tts.speak('Access granted. Welcome back, Hsisa. $greet.');
    } catch (_) {}
  }

  Future<void> startReveal() async {
    speak();
    for (var i = 1; i <= 5; i++) {
      if (!mounted) return;
      setState(() => reveal = i);
      keySound();
      await Future.delayed(const Duration(milliseconds: 450));
    }
    await typeOut([
      'Initializing quantum encryption...', 'Access granted.',
      'Ghost Console version 2.0-h', '', 'users {', '  hsisa: {',
      '    uid: 1001', '    home: /home/hsisa', '  }',
      '  ghost: {', '    uid: 1337', '    home: /home/ghost',
      '  }', '}', '', 'Type /ch for commands', '',
    ]);
  }

  Future<void> playIntro() async {
    setState(() {
      showIntro = true; introPhase = 0; introLines.clear();
      reveal = 0; wGrey = ''; wGreen = '';
    });
    final rnd = Random();
    String hex(int n) => List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    final boot = List.generate(500, (i) {
      return '[${(i * 0.02).toStringAsFixed(3)}] loading ${hex(8)} :: OK ${hex(12)}';
    });
    final watch = Stopwatch()..start();
    for (var i = 0; i < boot.length; i += 5) {
      if (!mounted) return;
      setState(() => introLines.addAll(boot.sublist(i, min(i + 5, boot.length))));
      keySound();
      final wait = (i + 5) * 20 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
    }
    if (!mounted) return;
    setState(() => introPhase = 2);
    const grey = 'GHOST-UI online hsisa';
    for (var i = 1; i <= grey.length; i++) {
      if (!mounted) return;
      setState(() => wGrey = grey.substring(0, i));
      keySound();
      await Future.delayed(const Duration(milliseconds: 90));
    }
    await Future.delayed(const Duration(milliseconds: 350));
    const gr = 'system online';
    for (var i = 1; i <= gr.length; i++) {
      if (!mounted) return;
      setState(() => wGreen = gr.substring(0, i));
      keySound();
      await Future.delayed(const Duration(milliseconds: 90));
    }
    await Future.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    setState(() => introPhase = 3);
    shatter();
    await Future.delayed(const Duration(milliseconds: 950));
    if (mounted) setState(() => showIntro = false);
    await startReveal();
  }

  Future<void> submit() async {
    final text = input.trim();
    setState(() => input = '');
    if (naming) {
      setState(() => naming = false);
      if (text.isNotEmpty && vault != null) {
        await Directory('${vault!.path}/$text').create(recursive: true);
        await loadVault();
      }
      return;
    }
    if (noting) {
      setState(() => noting = false);
      if (text.isNotEmpty && vault != null && openFolder != null) {
        await File('${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt')
            .writeAsString(text);
        await loadVault();
      }
      return;
    }
    if (!locked) {
      removeLive();
      await runCommand(text);
      return;
    }
    if (!checkPw(text)) {
      HapticFeedback.heavyImpact();
      setState(() => lockMsg = 'ACCESS DENIED // TRY AGAIN');
      return;
    }
    if (exitMode) {
      ghostArmed = false;
      sessionUnlocked = false;
      try { await home.invokeMethod('openHomeSettings'); } catch (_) {}
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const ChatPage()),
          (r) => false,
        );
      }
      return;
    }
    var isHome = false;
    try { isHome = await home.invokeMethod<bool>('requestHome') ?? false; } catch (_) {}
    if (!isHome) {
      setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME');
      return;
    }
    ghostArmed = true;
    sessionUnlocked = true;
    setState(() {
      locked = false; showIntro = true; introPhase = 0;
      introLines.clear(); reveal = 0;
    });
    try {
      allApps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false, withIcon: true);
    } catch (_) {}
    await playIntro();
  }

  Future<void> launchApp(dynamic app) async {
    if (busy) {
      add('BUSY :: tsanna chwiya');
      return;
    }
    keySound();
    removeLive();
    setState(() {
      busy = true;
      filesMode = false;
      xMode = false;
      xKeyboard = false;
      launchMode = true;
    });
    xTimer?.cancel();
    final rnd = Random();
    String hex(int n) => List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    add('----- LAUNCH SEQUENCE :: ${app.name} ----- ${hex(16)}');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 71; i++) {
      if (!mounted) return;
      addMany(List.generate(7, (_) =>
          'handshake 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} token ${hex(18)} :: OK'));
      if (i % 3 == 0) keySound();
      final wait = (i + 1) * 70 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
    }
    try { await home.invokeMethod('allowOnce', {'package': app.packageName}); } catch (_) {}
    var opened = false;
    try {
      opened = await home.invokeMethod<bool>('launch', {'package': app.packageName}) ?? false;
    } catch (e) {
      add('LAUNCH ERROR :: $e');
    }
    if (!opened) {
      add('MA T7ALCH :: ${app.name} (${app.packageName})');
      try {
        await InstalledApps.startApp(app.packageName);
        add('T7AL B TARI9A 2 :: ${app.name}');
      } catch (e) {
        add('ERROR: $e');
      }
    } else {
      add('OPENED :: ${app.name}');
    }
    if (mounted) {
      setState(() {
        busy = false;
        launchMode = false;
      });
    }
  }

  List<dynamic> findApps(String code) {
    return allApps.where((a) {
      final n = a.name.toLowerCase().trim();
      return n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[1];
    }).toList();
  }

  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lp = [];
    try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
    final pkgs = lp.map((e) => e.toString()).toList();
    if (pkgs.contains(app.packageName)) {
      pkgs.remove(app.packageName);
      add('🔓 UNLOCKED :: ${app.name}');
    } else {
      pkgs.add(app.packageName);
      add('🔒 LOCKED :: ${app.name}');
      try { await home.invokeMethod('openAccessibility'); } catch (_) {}
    }
    try { await home.invokeMethod('setLocked', {'packages': pkgs}); } catch (_) {}
  }

  void choose(List<dynamic> found, String action) {
    pending = found;
    pendingAction = action;
    add('Found ${found.length} apps, type number:');
    for (var i = 0; i < found.length; i++) add('${i + 1}. ${found[i].name}');
  }

  Widget infoCircle(String label, String value, double part) {
    return SizedBox(
      width: 104,
      height: 104,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(size: const Size(104, 104), painter: ArcPainter(part)),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label,
                  style: const TextStyle(
                      color: infoBlue, fontFamily: 'monospace', fontSize: 11)),
              Text(value,
                  style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 24,
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> showAppInfo(dynamic app) async {
    List<dynamic> lp = [];
    try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
    final isLocked = lp.contains(app.packageName);
    final ts = app.installedTimestamp;
    final installed = ts == null || ts == 0
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(ts);
    final rnd = Random(app.packageName.hashCode);
    final bars = List.generate(8, (_) => 0.25 + rnd.nextDouble() * 0.75);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(),
        child: Container(
          width: double.infinity,
          height: double.infinity,
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(22, 42, 22, 24),
          child: Column(
            children: [
              const Text(
                'INFORMATION',
                style: TextStyle(
                  color: infoBlue,
                  fontFamily: 'monospace',
                  fontSize: 22,
                  letterSpacing: 5,
                ),
              ),
              const SizedBox(height: 30),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 190,
                    height: 190,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: infoBlue, width: 2),
                    ),
                    child: app.icon == null
                        ? const Icon(Icons.apps, color: infoBlue, size: 80)
                        : ClipOval(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Image.memory(app.icon, fit: BoxFit.contain),
                            ),
                          ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: SizedBox(
                      height: 210,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          for (final value in bars)
                            Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text('${(value * 100).round()}',
                                    style: const TextStyle(
                                        color: infoBlue,
                                        fontFamily: 'monospace',
                                        fontSize: 10)),
                                const SizedBox(height: 4),
                                Container(
                                  width: 13,
                                  height: 165 * value,
                                  decoration: BoxDecoration(
                                    border: Border.all(color: infoBlue),
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [
                                        infoBlue.withOpacity(0.95),
                                        infoBlue.withOpacity(0.12),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text(
                app.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                app.packageName,
                style: const TextStyle(
                    color: infoBlue, fontFamily: 'monospace', fontSize: 12),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  infoCircle('VERSION', '${app.versionCode}', 0.72),
                  infoCircle('YEAR', '${installed.year}', 0.55),
                  infoCircle(
                    isLocked ? 'LOCKED' : 'OPEN',
                    app.isSystemApp == true ? 'SYS' : 'USR',
                    isLocked ? 0.9 : 0.35,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                'version: ${app.versionName}\n'
                'installed: ${installed.toString().substring(0, 16)}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: infoBlue, fontFamily: 'monospace', height: 1.6),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      launchApp(app);
                    },
                    child: const Text('فتح',
                        style: TextStyle(color: infoBlue, fontSize: 18)),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await toggleLock(app);
                    },
                    child: Text(isLocked ? 'حل' : 'سد',
                        style: const TextStyle(color: infoBlue, fontSize: 18)),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('رجوع',
                        style: TextStyle(color: Colors.white70, fontSize: 18)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> loadApps() async {
    if (allApps.isNotEmpty) return true;
    try {
      allApps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false, withIcon: true);
    } catch (e) {
      add('ERROR apps: $e');
      return false;
    }
    return allApps.isNotEmpty;
  }

  Future<void> runCommand(String raw) async {
    var text = raw.trim();
    var lower = text.toLowerCase();
    if (lower.startsWith('/')) {
      text = text.substring(1);
      lower = lower.substring(1);
    }
    if (text.isEmpty) return;
    if (lower == 'x') { toggleX(); return; }
    if (pending.isNotEmpty) {
      final n = int.tryParse(text);
      if (n != null && n >= 1 && n <= pending.length) {
        final app = pending[n - 1];
        final act = pendingAction;
        pending = [];
        pendingAction = '';
        if (act == 'lock') {
          await toggleLock(app);
        } else if (act == 'info') {
          showAppInfo(app);
        } else {
          await launchApp(app);
        }
        return;
      }
      pending = [];
      pendingAction = '';
    }
    const exact = {
      'k': 'hsisa/', 'ch': 'help', 'ms': 'clear', 'c': 'copy',
      'kh': 'khr', 'd': 'flash', 'b': 'sys', 'kt': 'notes',
      'md': '9fal list', 'a': 'apps', 'h': 'hal', 'sk': 'sakat',
    };
    if (exact.containsKey(lower)) {
      text = exact[lower]!;
      lower = text;
    }
    for (final p in [
      ['f ', 'play go '], ['s ', '9fal '], ['n ', 'note '],
      ['sw ', 'comment '], ['hd ', 'hder '], ['ln ', 'loun '], ['kf ', 'khat '],
    ]) {
      if (lower.startsWith(p[0])) {
        text = p[1] + text.substring(p[0].length);
        lower = text.toLowerCase();
        break;
      }
    }
    if (lower == 'hsisa/' || lower == 'hsisa') {
      setState(() { filesMode = !filesMode; openFolder = null; });
      keySound();
      if (filesMode) await loadVault();
      return;
    }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') {
      addMany([
        '/k files, /f im open, /s wp lock',
        '/x full code, tap screen, /x wp info',
        '/md locked, /h unlock all, /d flash, /sk silent',
        '/b battery, /a apps, /n note, /kt notes',
        '/sw code, /c copy, /hd chat AI',
        '/ms clear, /kh exit, /ln azra9, /kf kbir',
      ]);
      return;
    }
    if (lower.startsWith('x ')) {
      final code = lower.substring(2).trim();
      if (code.length < 2) { add('Usage: /x wp'); return; }
      if (!await loadApps()) return;
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); return; }
      if (found.length > 1) { choose(found, 'info'); return; }
      showAppInfo(found.first);
      return;
    }
    if (lower.startsWith('loun ')) {
      final name = lower.substring(5).trim();
      const themes = {
        'azra9': Color(0xFF38BDF8), 'akhdar': Color(0xFF22C55E),
        'ahmar': Color(0xFFEF4444), 'banafsaji': Color(0xFFA855F7),
        'asfar': Color(0xFFFACC15),
      };
      final col = themes[name];
      if (col == null) {
        add('Themes: azra9 akhdar ahmar banafsaji asfar');
      } else {
        setState(() { purple = col; dim = col.withOpacity(0.75); });
        add('THEME :: $name');
      }
      return;
    }
    if (lower.startsWith('khat ')) {
      final name = lower.substring(5).trim();
      setState(() => font = name == 'kbir' ? 16 : name == 'sghir' ? 10.5 : 12.5);
      return;
    }
    if (lower == 'clear') { setState(() => lines.clear()); live = false; return; }
    if (lower == 'copy') {
      if (lastGen.isEmpty) {
        add('Nothing to copy. Use /sw first.');
      } else {
        await Clipboard.setData(ClipboardData(text: lastGen));
        add('COPIED ✅');
      }
      return;
    }
    if (lower == 'khr') {
      sessionUnlocked = false;
      setState(() {
        locked = true; exitMode = true; lockMsg = 'ENTER EXIT CODE';
        reveal = 0; filesMode = false; xMode = false;
      });
      xTimer?.cancel();
      return;
    }
    if (lower == 'flash') {
      var on = false;
      try { on = await home.invokeMethod<bool>('flash') ?? false; } catch (_) {}
      add(on ? 'FLASH :: ON 🔦' : 'FLASH :: OFF');
      return;
    }
    if (lower == 'sakat') {
      var s = false;
      try { s = await home.invokeMethod<bool>('sakat') ?? false; } catch (_) {}
      add(s ? 'SILENT :: ON 🔇' : 'SILENT :: OFF 🔊');
      return;
    }
    if (lower == 'sys') {
      var level = -1;
      try { level = await Battery().batteryLevel; } catch (_) {}
      addMany(['BATTERY :: $level%', 'APPS :: ${allApps.length}']);
      return;
    }
    if (lower.startsWith('note ')) {
      try {
        await home.invokeMethod('noteAdd', {'note': text.substring(5).trim()});
        add('NOTE SAVED 🔒');
      } catch (e) { add('ERROR note: $e'); }
      return;
    }
    if (lower == 'notes') {
      var n = '';
      try { n = await home.invokeMethod<String>('notesGet') ?? ''; } catch (_) {}
      if (n.trim().isEmpty) {
        add('No notes. Use /n + text');
      } else {
        addMany(n.trim().split('\n'));
      }
      return;
    }
    if (lower == 'hal') {
      try { await home.invokeMethod('setLocked', {'packages': <String>[]}); } catch (_) {}
      add('ALL APPS UNLOCKED 🔓');
      return;
    }
    if (lower.startsWith('hder ') || lower.startsWith('comment ')) {
      final isCode = lower.startsWith('comment ');
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      setState(() => busy = true);
      add('HSISA AI :: thinking...');
      final out = await aiText(
        prompt,
        system: isCode
            ? 'Reply with ONLY complete code, no explanation.'
            : 'أنت Hsisa داخل terminal. جاوب بالدارجة إلا هضر معاك بالدارجة.',
        tokens: isCode ? 3000 : 500,
      );
      if (out == null) {
        add('ERROR: server busy');
      } else {
        if (isCode) lastGen = out;
        await typeOut(out.split('\n'));
        if (isCode) add('Type /c to copy');
      }
      if (mounted) setState(() => busy = false);
      return;
    }
    if (!await loadApps()) return;
    if (lower == 'apps') {
      await typeOut(allApps.map((a) => a.name.toString()).toList());
      return;
    }
    if (lower == '9fal list') {
      List<dynamic> lp = [];
      try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
      if (lp.isEmpty) add('No locked apps. Use /s wp');
      for (final pkg in lp) {
        final a = allApps.where((x) => x.packageName == pkg).toList();
        add('🔒 ${a.isEmpty ? pkg : a.first.name}');
      }
      return;
    }
    if (lower.startsWith('9fal')) {
      final code = lower.substring(4).trim();
      if (code.length < 2) { add('Usage: /s wp'); return; }
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); return; }
      if (found.length > 1) { choose(found, 'lock'); return; }
      await toggleLock(found.first);
      return;
    }
    if (lower.startsWith('play go')) {
      final code = lower.substring(7).trim();
      if (code.length < 2) { add('Usage: /f im'); return; }
      final found = findApps(code);
      add('L9IT ${found.length} :: ${found.map((a) => a.name).join(', ')}');
      if (found.isEmpty) { add('No app for "$code"'); return; }
      if (found.length > 1) { choose(found, 'open'); return; }
      await launchApp(found.first);
      return;
    }
    final found = allApps
        .where((a) => a.name.toLowerCase().contains(lower))
        .toList();
    if (found.isEmpty) { add('App not found: $lower'); return; }
    if (found.length > 1) { choose(found, 'open'); return; }
    await launchApp(found.first);
  }

  Widget chip(String label, VoidCallback fn) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: fn,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: purple.withOpacity(0.8)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label,
              style: const TextStyle(color: Colors.white, fontFamily: 'monospace')),
        ),
      ),
    );
  }

  Widget systemResult() {
    final q = input.trim().toLowerCase();
    const cmds = ['/k', '/f ', '/s ', '/x', '/x ', '/md', '/h', '/d', '/b', '/a', '/ch'];
    final cs = q.startsWith('/') ? cmds.where((c) => c.startsWith(q)).toList() : <String>[];
    final sugg = (locked || q.isEmpty || q.startsWith('/'))
        ? <dynamic>[]
        : allApps.where((a) => a.name.toLowerCase().contains(q)).take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Text('SYSTEM RESULT',
              style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 12)),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              if (cs.isNotEmpty)
                for (final c in cs)
                  chip(c.trim(), () {
                    keySound();
                    setState(() => input = c);
                    updateLive();
                  })
              else if (sugg.isEmpty) ...[
                chip('/a', () => runCommand('a')),
                chip('/d', () => runCommand('d')),
                chip('/b', () => runCommand('b')),
                chip('/kt', () => runCommand('kt')),
              ] else
                for (final app in sugg) chip(app.name, () => launchApp(app)),
            ],
          ),
        ),
      ],
    );
  }

  Widget vaultBtn(String label, VoidCallback fn) {
    return InkWell(
      onTap: fn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          border: Border.all(color: purple),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12)),
      ),
    );
  }

  Widget filesScreen() {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
          child: openFolder == null
              ? Column(children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text('WORLD VIEW // /k',
                        style: TextStyle(color: Colors.white70,
                            fontFamily: 'monospace', letterSpacing: 2)),
                  ),
                  const SizedBox(height: 8),
                  movingMap(190),
                  const SizedBox(height: 10),
                  if (naming)
                    Text('سمي الملف: $input▌',
                        style: const TextStyle(color: green, fontFamily: 'monospace'))
                  else
                    vaultBtn('+ ملف جديد', () {
                      keySound();
                      setState(() { naming = true; input = ''; });
                    }),
                  const SizedBox(height: 12),
                  Expanded(
                    child: folders.isEmpty
                        ? Center(
                            child: Text('ما كاين حتى ملف دابا\nصاوب أول ملف وسميه',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: dim, fontFamily: 'monospace')),
                          )
                        : Wrap(
                            spacing: 14,
                            runSpacing: 16,
                            alignment: WrapAlignment.center,
                            children: [
                              for (final name in folders)
                                InkWell(
                                  onTap: () async {
                                    keySound();
                                    setState(() => openFolder = name);
                                    await loadVault();
                                  },
                                  onLongPress: () async {
                                    if (vault == null) return;
                                    await Directory('${vault!.path}/$name')
                                        .delete(recursive: true);
                                    await loadVault();
                                  },
                                  child: SizedBox(
                                    width: 62,
                                    child: Column(children: [
                                      const Icon(Icons.folder,
                                          color: Colors.white, size: 46),
                                      Text(name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontFamily: 'monospace',
                                              fontSize: 11)),
                                    ]),
                                  ),
                                ),
                            ],
                          ),
                  ),
                ])
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(children: [
                      InkWell(
                        onTap: () => setState(() => openFolder = null),
                        child: Text('← رجوع',
                            style: TextStyle(color: purple, fontFamily: 'monospace')),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(openFolder!,
                          style: const TextStyle(
                              color: Colors.white, fontFamily: 'monospace'))),
                      vaultBtn('+ تصويرة', () async {
                        if (vault == null) return;
                        final img = await ImagePicker()
                            .pickImage(source: ImageSource.gallery);
                        if (img == null) return;
                        await File(
                                '${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.jpg')
                            .writeAsBytes(await img.readAsBytes());
                        await loadVault();
                      }),
                      const SizedBox(width: 5),
                      vaultBtn('+ مذكرة', () {
                        setState(() { noting = true; input = ''; });
                      }),
                    ]),
                  ),
                  if (noting)
                    Text('المذكرة: $input▌',
                        style: const TextStyle(color: green, fontFamily: 'monospace')),
                  Expanded(
                    child: vaultFiles.isEmpty
                        ? Center(
                            child: Text('هاد الملف خاوي',
                                style: TextStyle(color: dim, fontFamily: 'monospace')),
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.all(10),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                            ),
                            itemCount: vaultFiles.length,
                            itemBuilder: (context, i) {
                              final file = vaultFiles[i];
                              final isNote = file.path.endsWith('.txt');
                              return InkWell(
                                onTap: () async {
                                  if (isNote) {
                                    final t = await file.readAsString();
                                    if (!mounted) return;
                                    showDialog(
                                      context: context,
                                      builder: (_) => AlertDialog(
                                        backgroundColor: const Color(0xFF141422),
                                        content: SelectableText(t,
                                            style: const TextStyle(color: Colors.white)),
                                      ),
                                    );
                                  } else {
                                    showDialog(
                                      context: context,
                                      builder: (_) => Dialog(
                                        backgroundColor: Colors.black,
                                        child: Image.file(file, fit: BoxFit.contain),
                                      ),
                                    );
                                  }
                                },
                                onLongPress: () async {
                                  await file.delete();
                                  await loadVault();
                                },
                                child: isNote
                                    ? Container(
                                        color: const Color(0xFF1E1E2E),
                                        child: Icon(Icons.sticky_note_2, color: purple),
                                      )
                                    : Image.file(file, fit: BoxFit.cover),
                              );
                            },
                          ),
                  ),
                ]),
        ),
      ),
    );
  }

  Widget codeLines(List<String> src, Color Function(int) colorOf) {
    final w = MediaQuery.of(context).size.width;
    final shown = src.length > 48 ? src.sublist(src.length - 48) : src;
    return Container(
      width: w,
      height: double.infinity,
      color: Colors.black,
      alignment: Alignment.bottomLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < shown.length; i++)
            SizedBox(
              width: w,
              child: FittedBox(
                fit: BoxFit.fitWidth,
                alignment: Alignment.centerLeft,
                child: Text(
                  shown[i].isEmpty ? ' ' : shown[i],
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    color: colorOf(i),
                    fontFamily: 'monospace',
                    fontSize: 14,
                    height: 1.25,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget fullLines() {
    return Expanded(
      child: codeLines(lines, (i) => i % 7 == 0 ? Colors.white : purple),
    );
  }

  Widget xScreen() {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          keySound();
          setState(() => xKeyboard = !xKeyboard);
        },
        child: codeLines(xLines, (i) => i % 7 == 0 ? Colors.white : purple),
      ),
    );
  }

  Widget keyBtn(String label, {int flex = 1}) {
    final shown = shift && kbMode == 0 && label.length == 1
        ? label.toUpperCase()
        : label;
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: () => press(label),
        child: Container(
          height: 52,
          alignment: Alignment.center,
          child: label == 'SPACE'
              ? Container(
                  height: 44,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    border: Border.all(color: purple),
                    borderRadius: BorderRadius.circular(8),
                  ),
                )
              : Text(shown,
                  style: TextStyle(
                      color: purple,
                      fontFamily: 'monospace',
                      fontSize: label.length > 2 ? 15 : 21)),
        ),
      ),
    );
  }

  Widget keyboard() {
    final rows = kbMode == 1
        ? [
            ['1','2','3','4','5','6','7','8','9','0'],
            ['-','/',':',';','(',')','@','&','.','⌫'],
            ['#+=',',','?','!','_','+','=','*','%'],
          ]
        : kbMode == 2
            ? [
                ['[',']','{','}','#','%','^','*','+','='],
                ['_','\\','|','~','<','>','€','£','¥','⌫'],
                ['123','.',',','?','!','@','&','(',')'],
              ]
            : [
                ['q','w','e','r','t','y','u','i','o','p'],
                ['a','s','d','f','g','h','j','k','l','_'],
                ['⇧','z','x','c','v','b','n','m','⌫'],
              ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Column(children: [
        for (final row in rows)
          Row(children: [for (final k in row) keyBtn(k)]),
        Row(children: [
          keyBtn('/'),
          keyBtn(kbMode == 0 ? '123' : 'ABC', flex: 2),
          keyBtn('SPACE', flex: 5),
          keyBtn(kbMode == 2 ? 'ABC' : '#+=', flex: 2),
        ]),
      ]),
    );
  }

  Widget lockScreen() {
    return Expanded(
      child: Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Container(
          width: 300,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
          decoration: BoxDecoration(
            border: Border.all(color: purple, width: 1.6),
            boxShadow: [BoxShadow(color: purple.withOpacity(0.35), blurRadius: 22)],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock, color: purple, size: 52),
              const SizedBox(height: 16),
              Text(exitMode ? 'GHOST // EXIT LOCK' : 'GHOST // LOCKED',
                  style: TextStyle(color: purple, fontFamily: 'monospace', letterSpacing: 2)),
              const SizedBox(height: 10),
              Text(lockMsg,
                  style: const TextStyle(color: Colors.white70, fontFamily: 'monospace')),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(border: Border.all(color: dim)),
                alignment: Alignment.center,
                child: Text(
                  input.isEmpty ? '_ _ _ _ _ _ _' : '●' * input.length,
                  style: const TextStyle(
                      color: Colors.white, fontFamily: 'monospace', fontSize: 24),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget welcome() {
    final w = MediaQuery.of(context).size.width;
    return SizedBox(
      width: w,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: w,
            child: Text('$wGrey${wGreen.isEmpty ? '▌' : ''}',
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Color(0xFF9CA3AF), fontFamily: 'monospace', fontSize: 21)),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: w,
            child: Text(wGreen.isEmpty ? ' ' : '$wGreen▌',
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 19)),
          ),
        ],
      ),
    );
  }

  Widget introScreen() {
    final size = MediaQuery.of(context).size;
    if (introPhase == 0) {
      return SizedBox(
        width: size.width,
        height: size.height,
        child: codeLines(introLines, (_) => Colors.redAccent),
      );
    }
    if (introPhase == 2) {
      return Container(
        color: Colors.black,
        width: size.width,
        height: size.height,
        alignment: Alignment.center,
        child: welcome(),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 950),
      curve: Curves.easeIn,
      builder: (context, t, child) {
        return Container(
          color: Colors.black,
          width: size.width,
          height: size.height,
          child: Stack(children: [
            Positioned.fill(
              child: Transform.translate(
                offset: Offset(0, t * 260),
                child: Opacity(
                  opacity: 1 - t,
                  child: Align(alignment: Alignment.center, child: welcome()),
                ),
              ),
            ),
            Positioned.fill(child: CustomPaint(painter: ShatterPainter(t))),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final time =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sec = now.second.toString().padLeft(2, '0');
    const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {},
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Column(children: [
              if (locked) lockScreen(),
              if (!locked && launchMode) fullLines(),
              if (!locked && !launchMode && xMode) xScreen(),
              if (!locked && !launchMode && !xMode && filesMode) filesScreen(),
              if (!locked && !launchMode && !xMode && !filesMode) ...[
                if (reveal >= 5)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        movingMap(175),
                        const Spacer(),
                        RepaintBoundary(
                          child: SizedBox(
                            width: 165,
                            height: 165,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                CustomPaint(
                                  size: const Size(165, 165),
                                  painter: ClockPainter(now, purple),
                                ),
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(days[now.weekday - 1],
                                        style: TextStyle(
                                            color: purple, fontFamily: 'monospace')),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(time,
                                            style: TextStyle(
                                                color: purple,
                                                fontFamily: 'monospace',
                                                fontSize: 27,
                                                fontWeight: FontWeight.bold)),
                                        const SizedBox(width: 3),
                                        Text(sec,
                                            style: TextStyle(
                                                color: purple, fontFamily: 'monospace')),
                                      ],
                                    ),
                                    Text('${now.day}',
                                        style: TextStyle(
                                            color: purple, fontFamily: 'monospace')),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const SizedBox(height: 181),
                if (reveal >= 3)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('⚒ console',
                          style: TextStyle(color: purple, fontFamily: 'monospace')),
                    ),
                  )
                else
                  const SizedBox(height: 26),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: reveal >= 3
                        ? Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                                border: Border.all(color: dim.withOpacity(0.7))),
                            child: ListView.builder(
                              controller: scroll,
                              itemCount: lines.length,
                              itemBuilder: (context, i) => Text(
                                lines[i],
                                style: TextStyle(
                                    color: purple,
                                    fontFamily: 'monospace',
                                    fontSize: font,
                                    height: 1.35),
                              ),
                            ),
                          )
                        : const SizedBox(),
                  ),
                ),
                if (reveal >= 4) systemResult() else const SizedBox(height: 64),
              ],
              if (!launchMode &&
                  (!xMode || xKeyboard) &&
                  (locked || reveal >= 2))
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        locked ? '●' * input.length : 'ghost@hsisa:~\$ $input▌',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: purple, fontFamily: 'monospace', fontSize: 15),
                      ),
                    ),
                    InkWell(
                      onTap: submit,
                      child: Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: BoxDecoration(
                          border: Border.all(color: purple),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text('⏎',
                            style: TextStyle(color: purple, fontSize: 18)),
                      ),
                    ),
                  ]),
                ),
              if (!launchMode &&
                  (!xMode || xKeyboard) &&
                  (locked || reveal >= 2))
                keyboard(),
            ]),
            if (showIntro) Positioned.fill(child: introScreen()),
          ]),
        ),
      ),
    );
  }
}

class ClockPainter extends CustomPainter {
  final DateTime now;
  final Color color;
  ClockPainter(this.now, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;
    final paint = Paint()
      ..color = color.withOpacity(0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, r, paint);
    canvas.drawCircle(center, r * 0.82, paint);
    for (var i = 0; i < 60; i++) {
      final a = i * pi / 30;
      final big = i % 5 == 0;
      canvas.drawLine(
        center + Offset(cos(a) * (r - (big ? 10 : 5)), sin(a) * (r - (big ? 10 : 5))),
        center + Offset(cos(a) * r, sin(a) * r),
        Paint()..color = color..strokeWidth = big ? 2 : 1,
      );
    }
    void hand(double angle, double length, double width) {
      canvas.drawLine(
        center,
        center + Offset(cos(angle - pi / 2) * length, sin(angle - pi / 2) * length),
        Paint()..color = color..strokeWidth = width..strokeCap = StrokeCap.round,
      );
    }
    hand((now.hour % 12 + now.minute / 60) * pi / 6, r * 0.45, 3);
    hand((now.minute + now.second / 60) * pi / 30, r * 0.65, 2);
    hand(now.second * pi / 30, r * 0.75, 1);
  }
  @override
  bool shouldRepaint(ClockPainter old) => old.now != now || old.color != color;
}

class RadarPainter extends CustomPainter {
  final double t;
  RadarPainter(this.t);

  static const blue = Color(0xFF29B6F6);
  static const bright = Color(0xFF7DD3FC);

  // Offset(lon, lat)
  static const continents = <List<Offset>>[
    [Offset(-168,66),Offset(-155,71),Offset(-140,70),Offset(-125,70),Offset(-110,68),Offset(-95,69),Offset(-85,66),Offset(-80,62),Offset(-78,58),Offset(-82,55),Offset(-85,50),Offset(-80,45),Offset(-70,44),Offset(-66,45),Offset(-70,42),Offset(-74,39),Offset(-76,35),Offset(-80,32),Offset(-81,26),Offset(-84,30),Offset(-89,30),Offset(-94,29),Offset(-97,26),Offset(-97,22),Offset(-94,18),Offset(-90,21),Offset(-87,21),Offset(-88,16),Offset(-83,9),Offset(-79,9),Offset(-83,15),Offset(-90,14),Offset(-95,16),Offset(-102,18),Offset(-105,20),Offset(-110,24),Offset(-114,29),Offset(-117,33),Offset(-122,37),Offset(-124,42),Offset(-124,47),Offset(-130,54),Offset(-145,60),Offset(-155,58),Offset(-162,60)],
    [Offset(-58,64),Offset(-45,60),Offset(-32,68),Offset(-22,70),Offset(-25,76),Offset(-35,80),Offset(-50,80),Offset(-58,76)],
    [Offset(-79,9),Offset(-72,12),Offset(-64,10),Offset(-52,5),Offset(-44,-3),Offset(-35,-8),Offset(-39,-13),Offset(-40,-21),Offset(-48,-26),Offset(-52,-33),Offset(-58,-39),Offset(-65,-41),Offset(-65,-45),Offset(-67,-50),Offset(-68,-55),Offset(-71,-54),Offset(-73,-46),Offset(-73,-37),Offset(-71,-30),Offset(-70,-20),Offset(-70,-18),Offset(-75,-15),Offset(-77,-12),Offset(-80,-5),Offset(-80,1),Offset(-77,4)],
    [Offset(-10,36),Offset(-9,43),Offset(-2,48),Offset(0,46),Offset(-5,48),Offset(-1,50),Offset(3,52),Offset(8,54),Offset(8,57),Offset(12,56),Offset(18,56),Offset(21,60),Offset(25,60),Offset(23,65),Offset(25,71),Offset(32,70),Offset(40,67),Offset(45,68),Offset(55,68),Offset(68,69),Offset(80,73),Offset(95,76),Offset(110,74),Offset(125,72),Offset(140,72),Offset(155,70),Offset(170,66),Offset(178,65),Offset(170,60),Offset(162,58),Offset(156,51),Offset(142,50),Offset(141,45),Offset(135,35),Offset(129,33),Offset(122,31),Offset(120,25),Offset(110,20),Offset(108,12),Offset(104,8),Offset(100,6),Offset(98,10),Offset(97,16),Offset(92,16),Offset(91,22),Offset(88,22),Offset(86,20),Offset(80,15),Offset(77,8),Offset(73,16),Offset(72,20),Offset(66,25),Offset(61,25),Offset(57,27),Offset(52,26),Offset(50,29),Offset(48,30),Offset(43,12),Offset(39,15),Offset(35,28),Offset(36,36),Offset(30,36),Offset(27,37),Offset(23,36),Offset(19,40),Offset(15,38),Offset(12,44),Offset(7,44),Offset(3,43),Offset(0,39),Offset(-2,37)],
    [Offset(130,31),Offset(133,34),Offset(137,35),Offset(140,36),Offset(141,40),Offset(142,44),Offset(140,42),Offset(139,38),Offset(136,35),Offset(132,33)],
    [Offset(-17,15),Offset(-16,21),Offset(-13,27),Offset(-9,31),Offset(-6,35),Offset(0,36),Offset(10,37),Offset(11,34),Offset(20,32),Offset(30,31),Offset(32,31),Offset(34,28),Offset(35,24),Offset(38,21),Offset(40,15),Offset(43,12),Offset(48,11),Offset(51,12),Offset(51,10),Offset(48,5),Offset(42,-2),Offset(40,-8),Offset(39,-15),Offset(36,-20),Offset(33,-26),Offset(28,-33),Offset(20,-35),Offset(17,-32),Offset(15,-27),Offset(13,-18),Offset(12,-15),Offset(13,-10),Offset(9,-1),Offset(9,4),Offset(4,6),Offset(-2,5),Offset(-8,5),Offset(-13,8),Offset(-17,12)],
    [Offset(43,-12),Offset(49,-13),Offset(50,-16),Offset(47,-24),Offset(45,-25),Offset(44,-17)],
    [Offset(95,5),Offset(100,0),Offset(105,-6),Offset(110,-7),Offset(115,-8),Offset(120,-10),Offset(125,-9),Offset(131,-4),Offset(136,-2),Offset(141,-3),Offset(146,-6),Offset(150,-9),Offset(147,-9),Offset(142,-8),Offset(136,-7),Offset(132,-11),Offset(126,-14),Offset(122,-17),Offset(118,-20),Offset(113,-22),Offset(113,-26),Offset(115,-34),Offset(118,-35),Offset(124,-33),Offset(130,-32),Offset(136,-35),Offset(140,-38),Offset(145,-38),Offset(150,-37),Offset(153,-30),Offset(153,-25),Offset(151,-20),Offset(149,-20),Offset(146,-19),Offset(143,-15),Offset(142,-11),Offset(142,-17),Offset(141,-13),Offset(136,-12),Offset(135,-15),Offset(132,-11),Offset(126,-14),Offset(122,-17),Offset(118,-20),Offset(113,-22),Offset(110,-20),Offset(105,-10),Offset(100,-2)],
    [Offset(167,-45),Offset(172,-41),Offset(174,-37),Offset(178,-37),Offset(176,-40),Offset(174,-41),Offset(169,-46)],
    [Offset(-180,-70),Offset(-120,-72),Offset(-60,-68),Offset(0,-70),Offset(60,-68),Offset(120,-66),Offset(180,-70),Offset(180,-90),Offset(-180,-90)],
  ];

  static const dots = [
    Offset(-100, 40),
    Offset(-60, -15),
    Offset(20, 5),
    Offset(78, 21),
    Offset(134, -25),
  ];

  Offset project(Offset lonLat, Offset center, double r) {
    final angle = (110 - lonLat.dx) * pi / 180;
    final dist = (90 - lonLat.dy) / 165 * r;
    return center + Offset(cos(angle) * dist, sin(angle) * dist);
  }

  void label(Canvas canvas, String text, Offset pos, double size, {bool right = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: bright, fontFamily: 'monospace', fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, right ? pos - Offset(tp.width, 0) : pos);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;
    final grid = Paint()
      ..color = blue.withOpacity(0.18)
      ..strokeWidth = 0.6;
    for (var i = 0; i <= 12; i++) {
      final p = i * size.width / 12;
      canvas.drawLine(Offset(p, 0), Offset(p, size.height), grid);
      canvas.drawLine(Offset(0, p), Offset(size.width, p), grid);
    }
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFF02141F).withOpacity(0.92));
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));
    for (final continent in continents) {
      final path = Path();
      for (var i = 0; i < continent.length; i++) {
        final point = project(continent[i], center, r);
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      path.close();
      canvas.drawPath(path, Paint()..color = blue.withOpacity(0.55));
      canvas.drawPath(
        path,
        Paint()
          ..color = bright
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
    }
    final sweep = t * pi * 2 - pi / 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r),
      sweep - 1.05,
      1.05,
      true,
      Paint()
        ..shader = SweepGradient(
          startAngle: sweep - 1.05,
          endAngle: sweep,
          colors: [blue.withOpacity(0), bright.withOpacity(0.55)],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
    canvas.drawLine(
      center,
      center + Offset(cos(sweep) * r, sin(sweep) * r),
      Paint()..color = bright..strokeWidth = 1.8,
    );
    for (final f in [0.18, 0.34, 0.5, 0.66, 0.82, 0.93, 1.0]) {
      canvas.drawCircle(
        center,
        r * f,
        Paint()
          ..color = blue.withOpacity(0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }
    for (var i = 0; i < 36; i++) {
      final a = i * pi / 18;
      canvas.drawLine(
        center,
        center + Offset(cos(a) * r, sin(a) * r),
        Paint()
          ..color = blue.withOpacity(i % 3 == 0 ? 0.45 : 0.22)
          ..strokeWidth = 0.7,
      );
    }
    for (var i = 0; i < dots.length; i++) {
      final blink = (sin(t * pi * 10 + i * 1.7) + 1) / 2;
      final point = project(dots[i], center, r);
      canvas.drawCircle(
        point,
        2.6,
        Paint()..color = Colors.white.withOpacity(0.2 + blink * 0.8),
      );
      canvas.drawCircle(
        point,
        5.5,
        Paint()
          ..color = bright.withOpacity(blink * 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    for (var i = 0; i < 36; i++) {
      final deg = i * 10;
      final a = deg * pi / 180 - pi / 2;
      canvas.save();
      canvas.translate(
        center.dx + cos(a) * (r - 8),
        center.dy + sin(a) * (r - 8),
      );
      canvas.rotate(a + pi / 2);
      final tp = TextPainter(
        text: TextSpan(
          text: '$deg',
          style: TextStyle(color: bright, fontFamily: 'monospace', fontSize: size.width / 30),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
    canvas.restore();
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = bright
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final fs = size.width / 24;
    label(canvas, 'AUTOTUNE', const Offset(2, 2), fs);
    label(canvas, 'HDG', Offset(size.width - 2, 2), fs, right: true);
    label(canvas, 'A/C AUTO', Offset(2, size.height - fs - 3), fs);
    label(canvas, 'WPT', Offset(size.width - 2, size.height - fs - 3), fs, right: true);
  }

  @override
  bool shouldRepaint(RadarPainter old) => old.t != t;
}

class ArcPainter extends CustomPainter {
  final double part;
  ArcPainter(this.part);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(3, 3, size.width - 6, size.height - 6);
    canvas.drawArc(
      rect,
      0,
      pi * 2,
      false,
      Paint()
        ..color = const Color(0xFF29B6F6).withOpacity(0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawArc(
      rect,
      -pi / 2,
      pi * 2 * part,
      false,
      Paint()
        ..color = const Color(0xFF29B6F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }
  @override
  bool shouldRepaint(ArcPainter old) => old.part != part;
}

class ShatterPainter extends CustomPainter {
  final double t;
  ShatterPainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final rnd = Random(7);
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.85 * (1 - t))
      ..strokeWidth = 1.4;
    for (var i = 0; i < 42; i++) {
      final a = rnd.nextDouble() * pi * 2;
      final d1 = rnd.nextDouble() * 40 + t * 80;
      final d2 = d1 + 30 + rnd.nextDouble() * 160;
      canvas.drawLine(
        center + Offset(cos(a) * d1, sin(a) * d1),
        center + Offset(cos(a) * d2, sin(a) * d2),
        paint,
      );
    }
  }
  @override
  bool shouldRepaint(ShatterPainter old) => old.t != t;
}
