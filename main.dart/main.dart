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
import 'package:webview_flutter/webview_flutter.dart';

const geminiKey = String.fromEnvironment('GEMINI_API_KEY');
const groqKey = String.fromEnvironment('GROQ_API_KEY');
const routerKey = String.fromEnvironment('OPENROUTER_API_KEY');
final navKey = GlobalKey<NavigatorState>();
bool ghostArmed = false;
bool sessionUnlocked = false;
String aiProvider = 'auto';
const home = MethodChannel('hsisa/home');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations(
    [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
  );
  runApp(const HsisaApp());
}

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
    if (s != AppLifecycleState.resumed) {
      return;
    }
    var p = false;
    try {
      p = await home.invokeMethod<bool>('consumeLock') ?? false;
    } catch (_) {}
    if (p) {
      sessionUnlocked = false;
      navKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const GhostPage()),
        (r) => false,
      );
    }
  }

  @override
  Widget build(BuildContext c) {
    return MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: const ChatPage(),
    );
  }
}

Future<String?> aiText(
  String prompt, {
  String? system,
  int tokens = 500,
}) async {
  if ((aiProvider == 'auto' || aiProvider == 'gemini') &&
      geminiKey.isNotEmpty) {
    for (final m in ['gemini-3-flash', 'gemini-2.5-flash']) {
      final cl = HttpClient();
      try {
        final q = await cl.postUrl(
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey',
          ),
        );
        q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        q.headers.set('x-goog-api-key', geminiKey);
        q.add(
          utf8.encode(
            jsonEncode({
              if (system != null)
                'systemInstruction': {
                  'parts': [
                    {'text': system}
                  ]
                },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              'generationConfig': {'maxOutputTokens': tokens},
            }),
          ),
        );
        final r = await q.close().timeout(const Duration(seconds: 20));
        final t = await r.transform(utf8.decoder).join();
        if (r.statusCode == 200) {
          final d = jsonDecode(t) as Map<String, dynamic>;
          final parts =
              (d['candidates'] as List?)?.first['content']?['parts'] as List?;
          final o =
              parts?.map((e) => e['text'] ?? '').join().trim() ?? '';
          if (o.isNotEmpty) {
            return o;
          }
        }
      } catch (_) {} finally {
        cl.close();
      }
    }
  }
  final cfgs = <List<String>>[];
  if (aiProvider == 'auto' || aiProvider == 'groq') {
    cfgs.add([
      'https://api.groq.com/openai/v1/chat/completions',
      groqKey,
    ]);
  }
  if (aiProvider == 'auto' || aiProvider == 'router') {
    cfgs.add([
      'https://openrouter.ai/api/v1/chat/completions',
      routerKey,
    ]);
  }
  for (final cfg in cfgs) {
    if (cfg[1].isEmpty) {
      continue;
    }
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse(cfg[0]));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${cfg[1]}',
      );
      q.add(
        utf8.encode(
          jsonEncode({
            'model': 'openai/gpt-oss-120b',
            'max_tokens': tokens,
            'messages': [
              if (system != null) {'role': 'system', 'content': system},
              {'role': 'user', 'content': prompt},
            ],
          }),
        ),
      );
      final r = await q.close().timeout(const Duration(seconds: 20));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final o =
            (d['choices'] as List?)?.first['message']?['content'] ?? '';
        if (o.toString().trim().isNotEmpty) {
          return o.toString().trim();
        }
      }
    } catch (_) {} finally {
      cl.close();
    }
  }
  return null;
}

Future<Uint8List?> aiImage(String prompt, Uint8List? input) async {
  if (geminiKey.isEmpty) {
    return null;
  }
  for (final m in ['gemini-3-pro-image', 'gemini-2.5-flash-image']) {
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(
        Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey',
        ),
      );
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set('x-goog-api-key', geminiKey);
      q.add(
        utf8.encode(
          jsonEncode({
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': prompt},
                  if (input != null)
                    {
                      'inlineData': {
                        'mimeType': 'image/jpeg',
                        'data': base64Encode(input),
                      }
                    },
                ],
              }
            ],
            'generationConfig': {
              'responseModalities': ['TEXT', 'IMAGE'],
            },
          }),
        ),
      );
      final r = await q.close().timeout(const Duration(seconds: 60));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final parts =
            (d['candidates'] as List?)?.first['content']?['parts'] as List?;
        for (final e in parts ?? []) {
          final b = e['inlineData']?['data'];
          if (b != null) {
            return base64Decode(b);
          }
        }
      }
    } catch (_) {} finally {
      cl.close();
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

// ===== ملف 1 - Hsisa IA - Chat =====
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
    const Msg(
      'سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور، ونبدلو تصاورك.',
      false,
    ),
  ];

  @override
  void initState() {
    super.initState();
    loadChat();
  }

  Future<File> chatFile() async {
    final d = await getApplicationDocumentsDirectory();
    return File('${d.path}/hsisa_chat.json');
  }

  Future<void> loadChat() async {
    try {
      final f = await chatFile();
      if (!await f.exists()) {
        return;
      }
      final list = jsonDecode(await f.readAsString()) as List;
      if (list.isEmpty) {
        return;
      }
      setState(() {
        messages.clear();
        for (final e in list) {
          messages.add(Msg(e['t'] ?? '', e['u'] == true));
        }
      });
      bottom();
    } catch (_) {}
  }

  Future<void> saveChat() async {
    try {
      await (await chatFile()).writeAsString(
        jsonEncode(
          messages
              .where((m) => m.image == null)
              .map((m) => {'t': m.text, 'u': m.user})
              .toList(),
        ),
      );
    } catch (_) {}
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> send() async {
    if (loading) {
      return;
    }
    final text = controller.text.trim();
    if (text.isEmpty) {
      return;
    }
    if (text == '/hsisa') {
      controller.clear();
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const GhostPage()),
      );
      return;
    }
    final image =
        selected == null ? null : await selected!.readAsBytes();
    controller.clear();
    setState(() {
      messages.add(Msg(text, true, image));
      selected = null;
      loading = true;
    });
    bottom();
    saveChat();
    try {
      if (mode == 0) {
        final h = messages.length > 11
            ? messages.sublist(messages.length - 11, messages.length - 1)
            : messages.sublist(0, messages.length - 1);
        final ctx = h
            .map((m) => '${m.user ? 'User' : 'Hsisa'}: ${m.text}')
            .join('\n');
        final o = await aiText(
          ctx.isEmpty ? text : '$ctx\nUser: $text',
          system:
              'أنت Hsisa، جاوب بالدارجة إلا هضر معاك بالدارجة. كن مختصراً وتذكر المحادثة.',
        );
        if (mounted) {
          setState(
            () => messages.add(
              Msg(o ?? 'السيرفر عامر، عاود من بعد.', false),
            ),
          );
        }
      } else {
        final b = await aiImage(text, image);
        if (b != null) {
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/hsisa_vault/tsawer');
          await dir.create(recursive: true);
          await File(
            '${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg',
          ).writeAsBytes(b);
        }
        if (mounted) {
          setState(
            () => messages.add(
              Msg(
                b == null
                    ? 'السيرفر عامر، عاود من بعد.'
                    : 'ها هي التصويرة، في /k في tsawer.',
                false,
                b,
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => messages.add(const Msg('وقع خطأ، عاود جرب.', false)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
      bottom();
      saveChat();
    }
  }

  Widget modeBtn(String l, int v) {
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => mode = v),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: mode == v
                ? const Color(0xFF7C3AED)
                : Colors.white.withOpacity(0.05),
            border: Border.all(color: Colors.white12),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            l,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }

  Widget provBtn(String l, String v) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: () => setState(() => aiProvider = v),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: aiProvider == v
                ? const Color(0xFFA855F7)
                : Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            l,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Hsisa'),
        actions: [
          IconButton(
            onPressed: () async {
              setState(() {
                messages.clear();
                messages.add(const Msg('سلام! أنا Hsisa.', false));
              });
              await saveChat();
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF160A33),
              Color(0xFF07162E),
              Colors.black,
            ],
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  modeBtn('هضرة', 0),
                  const SizedBox(width: 8),
                  modeBtn('صاوب تصويرة', 1),
                  const SizedBox(width: 8),
                  modeBtn('بدل تصويرة', 2),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  provBtn('Auto', 'auto'),
                  provBtn('Gemini', 'gemini'),
                  provBtn('Groq', 'groq'),
                  provBtn('OpenRouter', 'router'),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(16),
                itemCount: messages.length + (loading ? 1 : 0),
                itemBuilder: (c, i) {
                  if (i == messages.length) {
                    return const Text(
                      'Hsisa كيفكر...',
                      style: TextStyle(color: Colors.white70),
                    );
                  }
                  final m = messages[i];
                  return Align(
                    alignment:
                        m.user ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      padding: const EdgeInsets.all(13),
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(c).size.width * 0.85,
                      ),
                      decoration: BoxDecoration(
                        color: m.user
                            ? const Color(0xFF2563EB)
                            : const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m.image != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.memory(m.image!),
                            ),
                          if (m.image != null) const SizedBox(height: 8),
                          SelectableText(
                            m.text,
                            style: const TextStyle(
                              fontSize: 16,
                              height: 1.5,
                            ),
                          ),
                          if (!m.user)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: () => Clipboard.setData(
                                    ClipboardData(text: m.text),
                                  ),
                                  child: const Text('Copy'),
                                ),
                                if (m.image != null)
                                  TextButton(
                                    onPressed: () async {
                                      try {
                                        await Gal.putImageBytes(
                                          m.image!,
                                          name:
                                              'hsisa_${DateTime.now().millisecondsSinceEpoch}',
                                        );
                                      } catch (_) {}
                                    },
                                    child: const Text('Save'),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (selected != null)
              Row(
                children: [
                  Image.file(
                    File(selected!.path),
                    width: 55,
                    height: 55,
                    fit: BoxFit.cover,
                  ),
                  const Expanded(child: Text('التصويرة واجدة')),
                  IconButton(
                    onPressed: () => setState(() => selected = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    IconButton.filled(
                      onPressed: () async {
                        final img = await ImagePicker().pickImage(
                          source: ImageSource.gallery,
                        );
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
                        decoration: const InputDecoration(
                          hintText: 'كتب هنا...',
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    IconButton.filled(
                      onPressed: loading ? null : send,
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===== ملف 2 - Ghost / my-sWORD =====
class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override
  State<GhostPage> createState() => _GhostState();
}

class _GhostState extends State<GhostPage>
    with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7);
  static const green = Color(0xFF22C55E);
  bool locked = !sessionUnlocked;
  bool exitMode = false;
  bool busy = false;
  bool showIntro = false;
  bool live = false;
  bool filesMode = false;
  bool shift = false;
  bool xMode = false;
  bool xKeyboard = false;
  bool launchMode = false;
  bool pcMode = sessionUnlocked;
  bool pcMax = false;
  bool pcMin = false;
  int introPhase = 0;
  int pcStage = 5;
  int reveal = sessionUnlocked ? 5 : 0;
  int kbMode = 0;
  int xCounter = 0;
  int sortMode = 0;
  double font = 12.5;
  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  String lastGen = '';
  String pendingAction = '';
  String searchQuery = '';
  String pcWin = '';
  String pressedKey = '';
  Offset pcOffset = const Offset(18, 90);
  bool codeBoxOn = false;
  bool codeBoxBig = false;
  DateTime? codeStart;
  String? bigCode;
  List<dynamic> pending = [];
  List<dynamic> allApps = [];
  final cmdHistory = <String>[];
  DateTime now = DateTime.now();
  Timer? clockTimer;
  Timer? xTimer;
  late final AnimationController globeAnim;
  final scroll = ScrollController();
  final xLines = <String>[];
  final players = List.generate(12, (_) => AudioPlayer());
  final glass = AudioPlayer();
  final tts = FlutterTts();
  Directory? vault;
  List<String> folders = [];
  String? openFolder;
  List<File> vaultFiles = [];
  final lines = sessionUnlocked
      ? <String>[
          'my-sWORD version 2.0',
          '',
          'Type /ch for commands',
          '',
        ]
      : <String>[];
  double squareScale = 0.12;
  bool showSquare = false;
  int introStep = 0;
  int _toneIndex = 0;

  bool checkPw(String t) {
    return sha256.convert(utf8.encode(t)).toString() ==
        sha256.convert(utf8.encode('himm')).toString();
  }

  Uint8List _wavBytes(double freq, int ms) {
    final sampleRate = 22050;
    final total = (sampleRate * ms / 1000).round();
    final bytes = BytesBuilder();
    bytes.add(utf8.encode('RIFF'));
    bytes.addByte((36 + total * 2) & 0xFF);
    bytes.addByte(((36 + total * 2) >> 8) & 0xFF);
    bytes.addByte(((36 + total * 2) >> 16) & 0xFF);
    bytes.addByte(((36 + total * 2) >> 24) & 0xFF);
    bytes.add(utf8.encode('WAVEfmt '));
    bytes.addByte(16);
    bytes.addByte(0);
    bytes.addByte(0);
    bytes.addByte(0);
    bytes.addByte(1);
    bytes.addByte(0);
    bytes.addByte(1);
    bytes.addByte(0);
    bytes.addByte(sampleRate & 0xFF);
    bytes.addByte((sampleRate >> 8) & 0xFF);
    bytes.addByte((sampleRate >> 16) & 0xFF);
    bytes.addByte((sampleRate >> 24) & 0xFF);
    bytes.addByte((sampleRate * 2) & 0xFF);
    bytes.addByte(((sampleRate * 2) >> 8) & 0xFF);
    bytes.addByte(((sampleRate * 2) >> 16) & 0xFF);
    bytes.addByte(((sampleRate * 2) >> 24) & 0xFF);
    bytes.addByte(2);
    bytes.addByte(0);
    bytes.addByte(16);
    bytes.addByte(0);
    bytes.add(utf8.encode('data'));
    bytes.addByte((total * 2) & 0xFF);
    bytes.addByte(((total * 2) >> 8) & 0xFF);
    bytes.addByte(((total * 2) >> 16) & 0xFF);
    bytes.addByte(((total * 2) >> 24) & 0xFF);
    for (var i = 0; i < total; i++) {
      final v = (sin(2 * pi * freq * i / sampleRate) * 12000).round();
      bytes.addByte(v & 0xFF);
      bytes.addByte((v >> 8) & 0xFF);
    }
    return bytes.toBytes();
  }

  Future<void> playRate(double rate, double volume) async {
    try {
      final data = _wavBytes(400 + rate * 500, 90);
      final p = players[_toneIndex % players.length];
      _toneIndex++;
      await p.setVolume(volume.clamp(0.0, 1.0));
      await p.play(BytesSource(data));
    } catch (_) {}
  }

  void keySound() => playRate(1.35, 0.9);
  void hsisaSound() => playRate(2.2, 1.0);
  void sendSound() => playRate(0.5, 1.0);
  void skullSound() {
    HapticFeedback.heavyImpact();
    playRate(0.2, 1.0);
  }

  void squareSound(double s) => playRate(1.0 + s, 0.9);
  void writeSound() => playRate(1.8, 0.5);
  void openSound() => playRate(2.0, 1.0);
  void fileSound() => playRate(1.5, 0.8);

  void keySoundFor(String k) {
    HapticFeedback.lightImpact();
    final code = k.isEmpty ? 0 : k.codeUnitAt(0);
    playRate(1.15 + (code % 8) * 0.07, 0.9);
  }

  Future<void> loadVault() async {
    final docs = await getApplicationDocumentsDirectory();
    vault = Directory('${docs.path}/hsisa_vault');
    await vault!.create(recursive: true);
    await Directory('${vault!.path}/.trash').create(recursive: true);
    await Directory('${vault!.path}/.secrets').create(recursive: true);
    folders = vault!
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split('/').last)
        .where(
          (f) =>
              !f.startsWith('.') &&
              (searchQuery.isEmpty ||
                  f.toLowerCase().contains(searchQuery)),
        )
        .toList()
      ..sort();
    if (openFolder != null) {
      final dir = Directory('${vault!.path}/$openFolder');
      vaultFiles = dir.existsSync()
          ? dir
              .listSync()
              .whereType<File>()
              .where(
                (f) =>
                    searchQuery.isEmpty ||
                    f.path
                        .split('/')
                        .last
                        .toLowerCase()
                        .contains(searchQuery),
              )
              .toList()
          : [];
      if (sortMode == 0) {
        vaultFiles.sort((a, b) => a.path.compareTo(b.path));
      } else if (sortMode == 1) {
        vaultFiles.sort(
          (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
        );
      } else {
        vaultFiles.sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
      }
    }
    if (mounted) {
      setState(() {});
    }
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
      InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        withIcon: true,
      ).then((a) {
        if (mounted) {
          setState(() => allApps = a);
        }
      }).catchError((_) {});
    }
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !showIntro) {
        setState(() => now = DateTime.now());
      }
    });
    if (sessionUnlocked) {
      SystemChrome.setPreferredOrientations(
        [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );
    }
  }

  @override
  void dispose() {
    clockTimer?.cancel();
    xTimer?.cancel();
    globeAnim.dispose();
    scroll.dispose();
    tts.stop();
    for (final p in players) {
      p.dispose();
    }
    glass.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  Widget movingMap(double s) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: globeAnim,
        builder: (c, _) => CustomPaint(
          size: Size(s, s),
          painter: RadarPainter(globeAnim.value, purple),
        ),
      ),
    );
  }

  void toggleX() {
    if (xMode) {
      xTimer?.cancel();
      setState(() {
        xMode = false;
        xKeyboard = false;
      });
      add('X MODE :: OFF');
      return;
    }
    setState(() {
      xMode = true;
      xKeyboard = false;
      xLines.clear();
    });
    final rnd = Random();
    const chars =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || !xMode) {
        return;
      }
      setState(() {
        for (var i = 0; i < 16; i++) {
          xCounter++;
          xLines.add(
            '${xCounter.toRadixString(16).padLeft(6, '0')} ${List.generate(92, (_) => chars[rnd.nextInt(chars.length)]).join()}',
          );
        }
        if (xLines.length > 220) {
          xLines.removeRange(0, xLines.length - 220);
        }
      });
    });
  }

  void add(String t) => addMany([t]);

  void addMany(List<String> ls) {
    setState(() {
      lines.addAll(ls);
      if (lines.length > 900) {
        lines.removeRange(0, lines.length - 900);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  void updateLive() {
    if (locked || filesMode) {
      return;
    }
    final l = 'ghost@hsisa:~\$ $input▌';
    setState(() {
      if (live && lines.isNotEmpty) {
        lines[lines.length - 1] = l;
      } else {
        lines.add(l);
        live = true;
      }
    });
  }

  void removeLive() {
    if (live && lines.isNotEmpty) {
      setState(() => lines.removeLast());
    }
    live = false;
  }

  Future<void> typeOut(List<String> ls) async {
    for (final line in ls) {
      if (!mounted) {
        return;
      }
      if (line.isEmpty || line.length > 70) {
        add(line);
        continue;
      }
      add('');
      for (var i = 1; i <= line.length; i++) {
        if (!mounted) {
          return;
        }
        setState(() => lines[lines.length - 1] = line.substring(0, i));
        if (i % 2 == 0) {
          writeSound();
        }
        await Future.delayed(const Duration(milliseconds: 14));
      }
      await Future.delayed(const Duration(milliseconds: 90));
    }
  }

  void press(String k) {
    if (busy || showIntro) {
      return;
    }
    keySoundFor(k);
    setState(() => pressedKey = k);
    Future.delayed(const Duration(milliseconds: 130), () {
      if (mounted && pressedKey == k) {
        setState(() => pressedKey = '');
      }
    });
    if (k == '⌫') {
      if (input.isNotEmpty) {
        setState(() => input = input.substring(0, input.length - 1));
      }
    } else if (k == 'SPACE') {
      setState(() => input += ' ');
    } else if (k == '⇧') {
      setState(() => shift = !shift);
      return;
    } else if (k == '123') {
      setState(() => kbMode = 1);
      return;
    } else if (k == '#+=') {
      setState(() => kbMode = 2);
      return;
    } else if (k == 'ABC') {
      setState(() => kbMode = 0);
      return;
    } else {
      setState(
        () => input += shift && kbMode == 0 ? k.toUpperCase() : k,
      );
    }
    updateLive();
  }

  Future<void> speak() async {
    final h = DateTime.now().hour;
    try {
      await tts.setLanguage('en-US');
      await tts.setPitch(0.7);
      await tts.setSpeechRate(0.45);
      await tts.speak(
        'Access granted. Welcome back, Hsisa. ${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}.',
      );
    } catch (_) {}
  }

  Future<void> startReveal() async {
    speak();
    setState(() {
      introStep = 0;
      pcMode = true;
      pcStage = 0;
      lines.clear();
      squareScale = 0.12;
      showSquare = false;
    });
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) {
      return;
    }
    setState(() => introStep = 1);
    await Future.delayed(const Duration(milliseconds: 1400));
    if (!mounted) {
      return;
    }
    setState(() => introStep = 2);
    await Future.delayed(const Duration(milliseconds: 300));
    for (double s = 0.12; s <= 1.0; s += 0.10) {
      if (!mounted) {
        return;
      }
      setState(() => squareScale = s);
      squareSound(s);
      await Future.delayed(const Duration(milliseconds: 80));
    }
    if (mounted) {
      setState(() => pcStage = 5);
    }
    await typeOut(['welcome back, hsisa']);
    hsisaSound();
    await Future.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      setState(() {
        lines.clear();
        lines.addAll([
          'my-sWORD',
          'Access granted.',
          'System online :: secure channel',
          'Apps loaded :: ${allApps.length}',
          'Type /ch for commands',
          '',
        ]);
      });
    }
  }

  Future<void> playIntro() async {
    skullSound();
    setState(() {
      showIntro = true;
      introStep = 0;
      reveal = 0;
    });
    await Future.delayed(const Duration(milliseconds: 2100));
    if (!mounted) {
      return;
    }
    setState(() => showIntro = false);
    await startReveal();
  }

  Future<void> submit() async {
    sendSound();
    final text = input.trim();
    setState(() => input = '');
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
      try {
        await home.invokeMethod('openHomeSettings');
      } catch (_) {}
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
    try {
      isHome = await home.invokeMethod<bool>('requestHome') ?? false;
    } catch (_) {}
    if (!isHome) {
      setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME');
      return;
    }
    ghostArmed = true;
    sessionUnlocked = true;
    SystemChrome.setPreferredOrientations(
      [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    );
    setState(() {
      locked = false;
      showIntro = true;
      introStep = 0;
      reveal = 0;
    });
    try {
      allApps = await InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        withIcon: true,
      );
    } catch (_) {}
    await playIntro();
  }

  Future<void> launchApp(dynamic app) async {
    if (busy) {
      add('BUSY :: tsanna chwiya');
      return;
    }
    openSound();
    removeLive();
    setState(() {
      busy = true;
      filesMode = false;
      xMode = false;
      xKeyboard = false;
      launchMode = true;
      pcMode = false;
    });
    xTimer?.cancel();
    try {
      await home.invokeMethod('allowOnce', {'package': app.packageName});
    } catch (_) {}
    var opened = false;
    try {
      opened =
          await home.invokeMethod<bool>('launch', {'package': app.packageName}) ??
              false;
    } catch (_) {}
    if (!opened) {
      try {
        await InstalledApps.startApp(app.packageName);
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        busy = false;
        launchMode = false;
        pcMode = true;
        pcStage = 5;
      });
    }
  }

  List<dynamic> findApps(String code) {
    code = code.toLowerCase().replaceAll(' ', '');
    const alias = {
      'tk': ['tiktok', 'musically'],
      'wp': ['whatsapp'],
      'im': ['instagram'],
      'yt': ['youtube'],
      'fb': ['facebook'],
      'tg': ['telegram'],
      'sc': ['snapchat'],
      'gm': ['gmail'],
      'gc': ['chrome'],
      'tm': ['termux'],
      'nf': ['netflix'],
      'sp': ['spotify'],
      'dc': ['discord'],
      'cm': ['camera'],
      'gl': ['gallery', 'photos'],
      'cl': ['calculator'],
      'ck': ['clock'],
      'st': ['settings'],
      'ph': ['phone'],
      'ms': ['messages'],
      'mp': ['maps'],
      'dr': ['drive'],
      'ps': ['playstore', 'googleplay'],
    };
    final keys = alias[code] ?? [code];
    int score(dynamic a) {
      final n = a.name.toLowerCase().replaceAll(' ', '');
      final p = a.packageName.toLowerCase();
      var s = 0;
      for (final k in keys) {
        if (n == k) s += 100;
        if (n.startsWith(k)) s += 80;
        if (n.contains(k)) s += 60;
        if (p.contains(k)) s += 40;
      }
      if (code.length >= 2 &&
          n.isNotEmpty &&
          n[0] == code[0] &&
          n[n.length - 1] == code[code.length - 1]) {
        s += 30;
      }
      return s;
    }

    final scored = allApps
        .map((a) => [score(a), a])
        .where((e) => (e[0] as int) > 0)
        .toList()
      ..sort((a, b) => (b[0] as int).compareTo(a[0] as int));
    if (scored.isEmpty) {
      return [];
    }
    final best = scored.first[0] as int;
    return scored
        .where((e) => (e[0] as int) >= best - 10)
        .map((e) => e[1])
        .take(12)
        .toList();
  }

  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lp = [];
    try {
      lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? [];
    } catch (_) {}
    final pkgs = lp.map((e) => e.toString()).toList();
    if (pkgs.contains(app.packageName)) {
      pkgs.remove(app.packageName);
      add('🔓 UNLOCKED :: ${app.name}');
    } else {
      pkgs.add(app.packageName);
      try {
        await home.invokeMethod('openAccessibility');
      } catch (_) {}
      add('🔒 LOCKED :: ${app.name}');
    }
    try {
      await home.invokeMethod('setLocked', {'packages': pkgs});
    } catch (_) {}
  }

  void choose(List<dynamic> f, String a) {
    pending = f;
    pendingAction = a;
    add('Found ${f.length} apps, type number:');
    for (var i = 0; i < f.length; i++) {
      add('${i + 1}. ${f[i].name}');
    }
  }

  Future<bool> loadApps() async {
    try {
      allApps = await InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        withIcon: true,
      );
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
    if (text.isEmpty) {
      return;
    }
    if (lower == 'cod video' || lower == 'video' || lower == 'codvideo') {
      add('OPENING VIDEO MAKER...');
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VideoMakerPage()),
        );
      }
      return;
    }
    if (text == '&&&') {
      final docs = await getApplicationDocumentsDirectory();
      await Directory('${docs.path}/hsisa_vault/.secrets')
          .create(recursive: true);
      setState(() => openFolder = '.secrets');
      if (pcMode) {
        openPcWin('Files');
      } else {
        setState(() => filesMode = true);
      }
      await loadVault();
      keySound();
      return;
    }
    if (text == '&himm') {
      setState(() {
        codeBoxOn = true;
        codeStart = DateTime.now();
        bigCode = null;
      });
      keySound();
      return;
    }
    if (text == '&h') {
      if (codeBoxOn) {
        setState(() => codeBoxBig = !codeBoxBig);
      }
      keySound();
      return;
    }
    if (lower == 'sawt') {
      add('SAWT TEST ::');
      keySound();
      await Future.delayed(const Duration(milliseconds: 350));
      sendSound();
      await Future.delayed(const Duration(milliseconds: 450));
      hsisaSound();
      await Future.delayed(const Duration(milliseconds: 350));
      openSound();
      await Future.delayed(const Duration(milliseconds: 350));
      fileSound();
      await Future.delayed(const Duration(milliseconds: 350));
      skullSound();
      add('Ila sma3ti 6 dyal aswat ra khdam');
      return;
    }
    cmdHistory.remove('/$text');
    cmdHistory.insert(0, '/$text');
    if (cmdHistory.length > 20) {
      cmdHistory.removeLast();
    }
    if (lower == 'x') {
      setState(() => pcMode = false);
      toggleX();
      return;
    }
    if (lower == 'pc') {
      await loadApps();
      setState(() {
        pcMode = true;
        pcStage = 5;
      });
      keySound();
      return;
    }
    if (lower == 'clip') {
      final d = await Clipboard.getData('text/plain');
      add('CLIPBOARD :: ${d?.text ?? 'khawi'}');
      return;
    }
    if (lower == 'nqi') {
      codeBoxOn = false;
      codeBoxBig = false;
      setState(() {
        lines.clear();
        lines.addAll([
          'my-sWORD',
          'Access granted.',
          'System online :: secure channel',
          'Apps loaded :: ${allApps.length}',
          'Type /ch for commands',
          '',
        ]);
        pcMode = true;
        pcStage = 5;
        pcWin = '';
      });
      return;
    }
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
      'k': 'hsisa/',
      'ch': 'help',
      'ms': 'clear',
      'c': 'copy',
      'kh': 'khr',
      'd': 'flash',
      'b': 'sys',
      'kt': 'notes',
      'md': '9fal list',
      'a': 'apps',
      'h': 'hal',
      'sk': 'sakat',
    };
    if (exact.containsKey(lower)) {
      text = exact[lower]!;
      lower = text;
    }
    for (final p in [
      ['f ', 'play go '],
      ['s ', '9fal '],
      ['n ', 'note '],
      ['sw ', 'comment '],
      ['hd ', 'hder '],
      ['ln ', 'loun '],
      ['kf ', 'khat '],
    ]) {
      if (lower.startsWith(p[0])) {
        text = p[1] + text.substring(p[0].length);
        lower = text.toLowerCase();
        break;
      }
    }
    if (lower == 'hsisa/' || lower == 'hsisa') {
      setState(() {
        pcMode = false;
        filesMode = !filesMode;
        openFolder = null;
      });
      keySound();
      if (filesMode) {
        await loadVault();
      }
      return;
    }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') {
      addMany([
        '/pc PC, /k files, /f im open, /sawt test sawt',
        '/s wp lock, /x code, /x wp info, /cod video',
        '/md locked, /h unlock, /d flash, /sk silent',
        '/b battery, /a apps, /n note, /kt notes, /clip',
        '/sw code, /c copy, /hd AI, /ms clear, /kh exit',
      ]);
      return;
    }
    if (lower.startsWith('x ')) {
      final code = lower.substring(2).trim();
      if (code.length < 2 || !await loadApps()) {
        return;
      }
      final f = findApps(code);
      if (f.isEmpty) {
        add('No app for "$code"');
        return;
      }
      if (f.length > 1) {
        choose(f, 'info');
        return;
      }
      showAppInfo(f.first);
      return;
    }
    if (lower.startsWith('loun ')) {
      const th = {
        'azra9': Color(0xFF38BDF8),
        'akhdar': Color(0xFF22C55E),
        'ahmar': Color(0xFFEF4444),
        'banafsaji': Color(0xFFA855F7),
        'asfar': Color(0xFFFACC15),
      };
      final col = th[lower.substring(5).trim()];
      if (col == null) {
        add('Themes: azra9 akhdar ahmar banafsaji asfar');
      } else {
        setState(() => purple = col);
      }
      return;
    }
    if (lower.startsWith('khat ')) {
      final n = lower.substring(5).trim();
      setState(
        () => font = n == 'kbir' ? 16 : n == 'sghir' ? 10.5 : 12.5,
      );
      return;
    }
    if (lower == 'clear') {
      setState(() => lines.clear());
      live = false;
      return;
    }
    if (lower == 'copy') {
      if (lastGen.isEmpty) {
        add('Nothing to copy');
      } else {
        await Clipboard.setData(ClipboardData(text: lastGen));
        add('COPIED ✅');
      }
      return;
    }
    if (lower == 'khr') {
      sessionUnlocked = false;
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      setState(() {
        locked = true;
        exitMode = true;
        lockMsg = 'ENTER EXIT CODE';
        filesMode = false;
        xMode = false;
        pcMode = false;
      });
      xTimer?.cancel();
      return;
    }
    if (lower == 'flash') {
      var on = false;
      try {
        on = await home.invokeMethod<bool>('flash') ?? false;
      } catch (_) {}
      add(on ? 'FLASH :: ON 🔦' : 'FLASH :: OFF');
      return;
    }
    if (lower == 'sakat') {
      var s = false;
      try {
        s = await home.invokeMethod<bool>('sakat') ?? false;
      } catch (_) {}
      add(s ? 'SILENT :: ON 🔇' : 'SILENT :: OFF 🔊');
      return;
    }
    if (lower == 'sys') {
      var level = -1;
      try {
        level = await Battery().batteryLevel;
      } catch (_) {}
      addMany([
        'BATTERY :: $level%',
        'APPS :: ${allApps.length}',
      ]);
      return;
    }
    if (lower.startsWith('note ')) {
      try {
        await home.invokeMethod(
          'noteAdd',
          {'note': text.substring(5).trim()},
        );
        add('NOTE SAVED 🔒');
      } catch (e) {
        add('ERROR note: $e');
      }
      return;
    }
    if (lower == 'notes') {
      var n = '';
      try {
        n = await home.invokeMethod<String>('notesGet') ?? '';
      } catch (_) {}
      if (n.trim().isEmpty) {
        add('No notes');
      } else {
        lastGen = n;
        addMany(n.trim().split('\n'));
      }
      return;
    }
    if (lower == 'hal') {
      try {
        await home.invokeMethod('setLocked', {'packages': <String>[]});
      } catch (_) {}
      add('ALL APPS UNLOCKED 🔓');
      return;
    }
    if (lower.startsWith('hder ') || lower.startsWith('comment ')) {
      final isCode = lower.startsWith('comment ');
      setState(() => busy = true);
      add('HSISA AI :: thinking...');
      final o = await aiText(
        text.substring(text.indexOf(' ') + 1).trim(),
        system: isCode
            ? 'Reply with ONLY complete code.'
            : 'أنت Hsisa داخل terminal. جاوب بالدارجة إلا هضر معاك بالدارجة.',
        tokens: isCode ? 3000 : 500,
      );
      if (o == null) {
        add('ERROR: server busy');
      } else {
        if (isCode) {
          lastGen = o;
        }
        await typeOut(o.split('\n'));
      }
      if (mounted) {
        setState(() => busy = false);
      }
      return;
    }
    if (!await loadApps()) {
      return;
    }
    if (lower == 'apps') {
      add('APPS :: ${allApps.length}');
      await typeOut(allApps.map((a) => a.name.toString()).toList());
      return;
    }
    if (lower == '9fal list') {
      List<dynamic> lp = [];
      try {
        lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? [];
      } catch (_) {}
      if (lp.isEmpty) {
        add('No locked apps');
      }
      for (final pkg in lp) {
        final a = allApps.where((x) => x.packageName == pkg).toList();
        add('🔒 ${a.isEmpty ? pkg : a.first.name}');
      }
      return;
    }
    if (lower.startsWith('9fal')) {
      final code = lower.substring(4).trim();
      if (code.length < 2) {
        return;
      }
      final f = findApps(code);
      if (f.isEmpty) {
        add('No app');
        return;
      }
      if (f.length > 1) {
        choose(f, 'lock');
        return;
      }
      await toggleLock(f.first);
      return;
    }
    if (lower.startsWith('play go')) {
      final code = lower.substring(7).trim();
      if (code.isEmpty) {
        return;
      }
      final f = findApps(code);
      add('L9IT ${f.length} :: ${f.map((a) => a.name).join(', ')}');
      if (f.isEmpty) {
        return;
      }
      if (f.length > 1) {
        choose(f, 'open');
        return;
      }
      await launchApp(f.first);
      return;
    }
    final f = findApps(lower);
    if (f.isEmpty) {
      add('App not found: $lower');
      return;
    }
    if (f.length > 1) {
      choose(f, 'open');
      return;
    }
    await launchApp(f.first);
  }

  Widget edexText(
    String t, {
    double size = 9,
    Color color = Colors.white70,
    bool bold = false,
  }) {
    return Text(
      t,
      maxLines: 1,
      overflow: TextOverflow.clip,
      style: TextStyle(
        color: color,
        fontFamily: 'monospace',
        fontSize: size,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        height: 1.35,
      ),
    );
  }

  Widget statBar(String label, double value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          edexText('$label ${(value * 100).round()}%', size: 8),
          const SizedBox(height: 3),
          Container(
            height: 5,
            decoration: BoxDecoration(
              border: Border.all(color: purple.withOpacity(0.6)),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.05, 1.0),
              child: Container(color: purple),
            ),
          ),
        ],
      ),
    );
  }

  Widget edexBtn(String label, IconData icon, VoidCallback fn) {
    return InkWell(
      onTap: () {
        keySound();
        fn();
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          border: Border.all(color: purple.withOpacity(0.6)),
          color: purple.withOpacity(0.08),
        ),
        child: Column(
          children: [
            Icon(icon, color: purple, size: 19),
            edexText(label, size: 8, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget fileIcon(IconData icon, String label, VoidCallback fn) {
    return InkWell(
      onTap: () {
        fileSound();
        fn();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 38,
            decoration: BoxDecoration(
              border: Border.all(color: purple.withOpacity(0.6)),
              color: purple.withOpacity(0.08),
            ),
            child: Icon(icon, color: purple, size: 24),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 8,
            ),
          ),
        ],
      ),
    );
  }

  Widget chip(String l, VoidCallback fn) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: fn,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            border: Border.all(color: purple.withOpacity(0.8)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            l,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
          ),
        ),
      ),
    );
  }

  Widget systemResult() {
    final q = input.trim().toLowerCase();
    const cmds = [
      '/pc',
      '/k',
      '/f ',
      '/s ',
      '/x',
      '/md',
      '/h',
      '/d',
      '/b',
      '/a',
      '/ch',
      '/sawt',
      '/cod video',
    ];
    final cs = q.startsWith('/')
        ? cmds.where((c) => c.startsWith(q)).toList()
        : (pcMode ? cmds : <String>[]);
    final sugg = (locked || q.isEmpty || q.startsWith('/') || pcMode)
        ? <dynamic>[]
        : allApps
            .where((a) => a.name.toLowerCase().contains(q))
            .take(8)
            .toList();
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        children: [
          if (cs.isNotEmpty)
            for (final c in cs)
              chip(
                c.trim(),
                () {
                  keySound();
                  setState(() => input = c);
                  updateLive();
                },
              )
          else if (sugg.isNotEmpty)
            for (final app in sugg) chip(app.name, () => launchApp(app))
          else
            for (final h in cmdHistory.take(8))
              chip(
                h,
                () {
                  keySound();
                  setState(() => input = h);
                  updateLive();
                },
              ),
        ],
      ),
    );
  }

  Widget codeBox({bool big = false}) {
    if (!codeBoxOn || codeStart == null) {
      return const SizedBox.shrink();
    }
    bigCode ??= List.generate(120, (i) {
      const t = [
        "import 'dart:async';",
        "class HsisaApp extends StatefulWidget{",
        "void main(){runApp(const HsisaApp());}",
        "bool checkPw(String t)=>t=='himm';",
        "void keySound()=>playRate(1.35,0.9);",
        "Future<void> startReveal()async{pcMode=true;}",
        "Widget pcScreen(){return Scaffold();}",
        "ghost@hsisa:~\$ access granted",
        "system online :: secure channel",
        "welcome back, hsisa",
      ];
      return '${(i + 1).toString().padLeft(4)}  ${t[i % t.length]}';
    }).join('\n');
    return AnimatedBuilder(
      animation: globeAnim,
      builder: (c, _) {
        final code = bigCode!;
        final elapsed =
            DateTime.now().difference(codeStart!).inMilliseconds;
        final chars = ((elapsed ~/ 8)).clamp(0, code.length);
        var shown = code.substring(0, chars);
        var ls = shown.split('\n');
        final maxLines = big ? 42 : 16;
        if (ls.length > maxLines) {
          ls = ls.sublist(ls.length - maxLines);
        }
        shown = ls.join('\n');
        return Container(
          width: big ? double.infinity : 170,
          height: big ? double.infinity : 170,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.96),
            border: Border.all(color: purple),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              edexText(
                big ? 'CODE :: rja3 bach tsaghar' : 'CODE',
                size: 8,
                color: purple,
                bold: true,
              ),
              const SizedBox(height: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      '$shown▌',
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: Colors.white70,
                        fontFamily: 'monospace',
                        fontSize: big ? 11 : 6.5,
                        height: 1.3,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget pcTopBar(String hour, String min, String sec) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: purple.withOpacity(0.6)),
        ),
      ),
      child: Row(
        children: [
          edexText(
            '$hour:$min:$sec',
            size: 12,
            color: Colors.white,
            bold: true,
          ),
          const SizedBox(width: 12),
          edexText('my-sWORD', size: 11, color: purple, bold: true),
          const Spacer(),
          Icon(Icons.wifi, color: purple, size: 15),
          const SizedBox(width: 9),
          Icon(Icons.battery_full, color: purple, size: 17),
          edexText('${now.day}/${now.month}', size: 10, color: Colors.white),
        ],
      ),
    );
  }

  Widget pcMiddle(
    double cpu,
    double ram,
    double net,
    String hour,
    String min,
  ) {
    Widget systemCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        edexText('SYSTEM', size: 9, color: purple, bold: true),
        const SizedBox(height: 8),
        statBar('CPU', cpu),
        statBar('RAM', ram),
        statBar('NET', net),
        edexText('APPS ${allApps.length}', size: 8),
        edexText('USER hsisa', size: 8),
        edexText('SEC armed', size: 8),
        const SizedBox(height: 10),
        edexBtn('MATRIX', Icons.code, () {
          setState(() => pcMode = false);
          toggleX();
        }),
        edexBtn('VIDEO', Icons.play_circle, () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const VideoMakerPage()),
          );
        }),
        edexBtn('FLASH', Icons.flashlight_on, () => runCommand('d')),
        edexBtn('LOCK', Icons.lock, () => runCommand('kh')),
      ],
    );
    Widget terminalCol = Column(
      children: [
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: purple.withOpacity(0.6)),
            ),
          ),
          child: Row(
            children: [
              edexText(
                'TERMINAL',
                size: 10,
                color: Colors.white,
                bold: true,
              ),
              const Spacer(),
              edexText('ghost@hsisa', size: 8),
            ],
          ),
        ),
        Expanded(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(8),
              itemCount: lines.length,
              itemBuilder: (c, i) {
                final l = lines[i];
                return Text(
                  l.isEmpty ? ' ' : l,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    color: l.startsWith('ghost@')
                        ? purple
                        : Colors.white70,
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    height: 1.35,
                  ),
                );
              },
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: purple.withOpacity(0.6)),
            ),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'ghost@hsisa:~\$ $input▌',
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ],
    );
    Widget worldCol = Column(
      children: [
        edexText('WORLD', size: 9, color: purple, bold: true),
        movingMap(58),
        edexText('$hour:$min', size: 12, color: Colors.white, bold: true),
        const SizedBox(height: 8),
        statBar('NET', net),
        statBar('AI', 0.72),
        edexText('online', size: 8),
        const SizedBox(height: 10),
        edexBtn('GHOST', Icons.terminal, () => setState(() => pcMode = false)),
        edexBtn('SILENT', Icons.volume_off, () => runCommand('sk')),
      ],
    );
    return Expanded(
      flex: 6,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 72,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: purple.withOpacity(0.3)),
              ),
            ),
            child: SingleChildScrollView(child: systemCol),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                border: Border.all(color: purple.withOpacity(0.7)),
                color: Colors.black,
              ),
              child: terminalCol,
            ),
          ),
          Container(
            width: 72,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: purple.withOpacity(0.3)),
              ),
            ),
            child: SingleChildScrollView(child: worldCol),
          ),
        ],
      ),
    );
  }

  Widget pcBottom() {
    Widget filesList = Column(
      children: [
        fileIcon(Icons.apps, 'APPS', () => openPcWin('Apps')),
        fileIcon(Icons.folder_open, 'hsisa/', () {
          setState(() => openFolder = null);
          openPcWin('Files');
          loadVault();
        }),
        fileIcon(Icons.note, 'NOTES', () => runCommand('kt')),
        fileIcon(Icons.delete, 'TRASH', () {
          setState(() => openFolder = '.trash');
          openPcWin('Files');
          loadVault();
        }),
      ],
    );
    return Expanded(
      flex: 4,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 78,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: purple.withOpacity(0.6)),
                right: BorderSide(color: purple.withOpacity(0.3)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                edexText('FILES', size: 10, color: purple, bold: true),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(child: filesList),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: purple.withOpacity(0.6)),
                ),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                    child: Row(
                      children: [
                        edexText(
                          'KEYBOARD - HACKER',
                          size: 10,
                          color: purple,
                          bold: true,
                        ),
                        const Spacer(),
                        edexText('EN', size: 9),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: keyboard()),
                        SizedBox(
                          width: 52,
                          child: InkWell(
                            onTap: submit,
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                border: Border.all(color: purple),
                                color: purple.withOpacity(0.15),
                              ),
                              child: const Text(
                                '⏎',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget pcScreen() {
    final hour = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final sec = now.second.toString().padLeft(2, '0');
    final cpu = 0.35 + 0.3 * sin(now.second / 9).abs();
    final ram = 0.45 + 0.2 * cos(now.second / 13).abs();
    final net = 0.25 + 0.55 * sin(now.second / 5).abs();
    if (codeBoxBig) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  pcTopBar(hour, min, sec),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: codeBox(big: true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final Widget col = Column(
      children: [
        pcTopBar(hour, min, sec),
        pcMiddle(cpu, ram, net, hour, min),
        systemResult(),
        pcBottom(),
      ],
    );
    final List<Widget> stackChildren = [col];
    if (pcWin.isNotEmpty && !pcMin) {
      stackChildren.add(pcWindow());
    }
    if (codeBoxOn) {
      stackChildren.add(
        Positioned(
          right: 10,
          bottom: 10,
          child: codeBox(big: false),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Center(
          child: Transform.scale(
            scale: squareScale.clamp(0.12, 1.0),
            child: Stack(children: stackChildren),
          ),
        ),
      ),
    );
  }

  void openPcWin(String name) {
    setState(() {
      pcWin = name;
      pcMin = false;
    });
  }

  Widget pcWindowContent() {
    if (pcWin == 'Apps') {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          mainAxisSpacing: 14,
          crossAxisSpacing: 8,
        ),
        itemCount: allApps.length,
        itemBuilder: (c, i) {
          final app = allApps[i];
          return InkWell(
            onTap: () => launchApp(app),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                app.icon == null
                    ? const Icon(Icons.apps, color: Colors.white, size: 40)
                    : Image.memory(app.icon, width: 42, height: 42),
                Text(
                  app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 10),
                ),
              ],
            ),
          );
        },
      );
    }
    if (pcWin == 'Files') {
      return filesScreen();
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final l in lines)
          Text(
            l.isEmpty ? ' ' : l,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.35,
            ),
          ),
      ],
    );
  }

  Widget pcWindow() {
    final size = MediaQuery.of(context).size;
    return Positioned(
      left: pcMax ? 8 : pcOffset.dx,
      top: pcMax ? 42 : pcOffset.dy,
      width: pcMax ? size.width - 16 : size.width * 0.86,
      height: pcMax ? size.height - 120 : size.height * 0.52,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF070B16).withOpacity(0.97),
          border: Border.all(color: purple),
        ),
        child: Column(
          children: [
            GestureDetector(
              onPanUpdate: (d) {
                if (!pcMax) {
                  setState(() => pcOffset += d.delta);
                }
              },
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: purple.withOpacity(0.6)),
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      pcWin,
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => setState(() => pcMin = true),
                      icon: const Icon(
                        Icons.remove,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => pcMax = !pcMax),
                      icon: Icon(
                        pcMax ? Icons.fullscreen_exit : Icons.fullscreen,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {
                        pcWin = '';
                        if (openFolder == '.secrets') {
                          openFolder = null;
                        }
                      }),
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: pcWindowContent()),
          ],
        ),
      ),
    );
  }

  Widget vaultBtn(String l, VoidCallback fn) {
    return InkWell(
      onTap: fn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: purple.withOpacity(0.15),
          border: Border.all(color: purple),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          l,
          style: TextStyle(
            color: purple,
            fontFamily: 'monospace',
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Future<String?> askText(String title, String hint) async {
    final ctrl = TextEditingController(text: hint);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        title: Text(
          title,
          style: TextStyle(color: purple, fontFamily: 'monospace'),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> addMedia(bool video) async {
    if (openFolder == null || vault == null) {
      return;
    }
    final picker = ImagePicker();
    final f = video
        ? await picker.pickVideo(source: ImageSource.gallery)
        : await picker.pickImage(source: ImageSource.gallery);
    if (f == null) {
      return;
    }
    await File(f.path).copy(
      '${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.${f.path.split('.').last}',
    );
    await loadVault();
  }

  Future<void> renamePath(String oldPath, bool isDir) async {
    final oldName = oldPath.split('/').last;
    final name = await askText('سمية جديدة', oldName);
    if (name == null || name.isEmpty || name == oldName) {
      return;
    }
    final parent = oldPath.substring(0, oldPath.length - oldName.length);
    try {
      if (isDir) {
        await Directory(oldPath).rename('$parent$name');
      } else {
        await File(oldPath).rename('$parent$name');
      }
      if (isDir && openFolder == oldName) {
        openFolder = name;
      }
    } catch (_) {}
    await loadVault();
  }

  Future<void> deletePath(String path, bool isDir) async {
    try {
      if (openFolder == '.trash') {
        if (isDir) {
          await Directory(path).delete(recursive: true);
        } else {
          await File(path).delete();
        }
      } else {
        final dest =
            '${vault!.path}/.trash/${DateTime.now().millisecondsSinceEpoch}_${path.split('/').last}';
        if (isDir) {
          await Directory(path).rename(dest);
        } else {
          await File(path).rename(dest);
        }
      }
    } catch (_) {}
    await loadVault();
  }

  Future<void> restorePath(String path) async {
    var name = path.split('/').last;
    final i = name.indexOf('_');
    if (i > 0) {
      name = name.substring(i + 1);
    }
    try {
      await File(path).rename('${vault!.path}/$name');
    } catch (_) {
      try {
        await Directory(path).rename('${vault!.path}/$name');
      } catch (_) {}
    }
    await loadVault();
  }

  void fileMenu(String path, bool isDir) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        title: Text(
          path.split('/').last,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontSize: 14,
          ),
        ),
        actions: [
          if (openFolder == '.trash')
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                restorePath(path);
              },
              child: const Text('رجع'),
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              renamePath(path, isDir);
            },
            child: const Text('سمي'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              deletePath(path, isDir);
            },
            child: Text(
              openFolder == '.trash' ? 'مسح نهائي' : 'مسح',
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
        ],
      ),
    );
  }

  Widget filesScreen() {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(14, 40, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            openFolder == null ? 'hsisa/' : 'hsisa/$openFolder/',
            style: TextStyle(
              color: purple,
              fontFamily: 'monospace',
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              vaultBtn('+ dossier', () async {
                final n = await askText('Dossier jdid', '');
                if (n != null && n.isNotEmpty && vault != null) {
                  await Directory('${vault!.path}/$n')
                      .create(recursive: true);
                  await loadVault();
                }
              }),
              vaultBtn('بحث', () async {
                final n = await askText('بحث', '');
                setState(() => searchQuery = (n ?? '').toLowerCase());
                await loadVault();
              }),
              vaultBtn('سلة المحذوفات', () {
                setState(() => openFolder = '.trash');
                loadVault();
              }),
              if (openFolder != null && openFolder != '.trash') ...[
                vaultBtn('+ photo', () => addMedia(false)),
                vaultBtn('+ video', () => addMedia(true)),
                vaultBtn('+ note', () async {
                  final n = await askText('Note', '');
                  if (n != null && n.isNotEmpty && vault != null) {
                    await File(
                      '${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt',
                    ).writeAsString(n);
                    await loadVault();
                  }
                }),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (openFolder != null)
            InkWell(
              onTap: () {
                setState(() => openFolder = null);
                loadVault();
              },
              child: Text(
                '.. رجوع',
                style: TextStyle(
                  color: purple,
                  fontFamily: 'monospace',
                  fontSize: 16,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: openFolder == null
                ? ListView(
                    children: [
                      for (final f in folders)
                        ListTile(
                          dense: true,
                          leading: Icon(Icons.folder, color: purple),
                          title: Text(
                            f,
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'monospace',
                            ),
                          ),
                          onTap: () {
                            setState(() => openFolder = f);
                            loadVault();
                          },
                          onLongPress: () =>
                              fileMenu('${vault!.path}/$f', true),
                        ),
                    ],
                  )
                : ListView(
                    children: [
                      for (final file in vaultFiles)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            file.path.endsWith('.mp4')
                                ? Icons.movie
                                : Icons.description,
                            color: purple,
                          ),
                          title: Text(
                            file.path.split('/').last,
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                          subtitle: Text(
                            '${(file.lengthSync() / 1024).toStringAsFixed(1)} KB',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 10,
                            ),
                          ),
                          onLongPress: () => fileMenu(file.path, false),
                          onTap: () {
                            if (file.path.endsWith('.txt')) {
                              final txt = file.readAsStringSync();
                              showDialog(
                                context: context,
                                builder: (ctx) => Dialog(
                                  backgroundColor: Colors.black,
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                file.path.split('/').last,
                                                style: TextStyle(
                                                  color: purple,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx),
                                              icon: const Icon(
                                                Icons.close,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Expanded(
                                          child: SingleChildScrollView(
                                            child: SelectableText(
                                              txt,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget fullLines(List<String> src, Color color, double size) {
    return Container(
      color: Colors.black,
      alignment: Alignment.topLeft,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in src.take(40))
              Text(
                l.isEmpty ? ' ' : l,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: color,
                  fontFamily: 'monospace',
                  fontSize: size,
                  height: 1.25,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget kbKey(String k, {int flex = 1, bool accent = false}) {
    final p = pressedKey == k;
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: GestureDetector(
          onTapDown: (_) => press(k),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            height: 58,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p
                  ? purple
                  : (accent
                      ? purple.withOpacity(0.35)
                      : const Color(0xFF111111)),
              border: Border.all(
                color: p ? Colors.white : purple.withOpacity(0.6),
                width: p ? 1.6 : 1,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              k == 'SPACE'
                  ? ''
                  : (shift && kbMode == 0 && k.length == 1
                      ? k.toUpperCase()
                      : k),
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget keyboard() {
    const letters = [
      ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
      ['z', 'x', 'c', 'v', 'b', 'n', 'm'],
    ];
    const nums = [
      ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      ['@', '#', '\$', '%', '&', '-', '+', '(', ')'],
      ['*', '"', "'", ':', ';', '!', '?'],
    ];
    const syms = [
      ['~', '`', '|', '•', '√', 'π', '÷', '×', '§', '∆'],
      ['€', '£', '¥', '¢', '^', '°', '=', '{', '}'],
      ['\\', '<', '>', '_', '[', ']'],
    ];
    final rows = kbMode == 0 ? letters : kbMode == 1 ? nums : syms;
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [for (final k in rows[0]) kbKey(k)]),
          Row(
            children: [
              const SizedBox(width: 12),
              for (final k in rows[1]) kbKey(k),
              const SizedBox(width: 12),
            ],
          ),
          Row(
            children: [
              kbKey(
                kbMode == 0 ? '⇧' : kbMode == 1 ? '#+=' : '123',
                flex: 15,
                accent: true,
              ),
              for (final k in rows[2]) kbKey(k, flex: 10),
              kbKey('⌫', flex: 15, accent: true),
            ],
          ),
          Row(
            children: [
              kbKey(kbMode == 0 ? '123' : 'ABC', flex: 2, accent: true),
              kbKey(','),
              kbKey('SPACE', flex: 5),
              kbKey('.'),
              kbKey('/'),
              kbKey('_'),
            ],
          ),
        ],
      ),
    );
  }

  Widget lockScreen() {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.35),
          radius: 1.2,
          colors: [
            Color(0xFF1B0B3D),
            Color(0xFF04122B),
            Colors.black,
          ],
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Opacity(opacity: 0.42, child: movingMap(330)),
          ),
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 28),
              padding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 26,
              ),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.38),
                border: Border.all(color: purple.withOpacity(0.45)),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 58,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'welcome back, hsisa',
                    style: TextStyle(
                      color: purple,
                      fontFamily: 'monospace',
                      fontSize: 14,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 30),
                  Text(
                    lockMsg,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: lockMsg.startsWith('ACCESS DENIED')
                          ? Colors.redAccent
                          : purple,
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    input.isEmpty ? '· · · · · · ·' : '•' * input.length,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      letterSpacing: 6,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget welcome() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: purple.withOpacity(0.10),
        border: Border.all(color: purple.withOpacity(0.35)),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'welcome back, hsisa',
            style: TextStyle(
              color: purple,
              fontFamily: 'monospace',
              fontSize: 22,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
          Text(
            'my-sWORD',
            style: TextStyle(
              color: purple,
              fontFamily: 'monospace',
              fontSize: 26,
              fontWeight: FontWeight.bold,
              letterSpacing: 6,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> showAppInfo(dynamic app) async {
    List<dynamic> lp = [];
    try {
      lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? [];
    } catch (_) {}
    final isL = lp.contains(app.packageName);
    if (!mounted) {
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        child: Container(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                app.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                app.packageName,
                style: TextStyle(color: purple, fontSize: 12),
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
                    child: const Text('فتح'),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await toggleLock(app);
                    },
                    child: Text(isL ? 'حل' : 'سد'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('رجوع'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget introScreen() {
    if (introStep == 0) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: purple, width: 1.5),
          ),
          child: const Text(
            'my-sWORD',
            style: TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 28,
              fontWeight: FontWeight.bold,
              letterSpacing: 4,
            ),
          ),
        ),
      );
    }
    if (introStep == 1) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: const Text(
          'welcome back, hsisa',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }
    return Container(color: Colors.black);
  }

  void onBack() {
    if (codeBoxOn && codeBoxBig) {
      setState(() => codeBoxBig = false);
      keySound();
      return;
    }
    if (pcMode) {
      if (pcWin.isNotEmpty && !pcMin) {
        setState(() => pcMin = true);
        return;
      }
      setState(() => pcMode = false);
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      return;
    }
    if (xMode) {
      toggleX();
      return;
    }
    if (filesMode) {
      if (openFolder != null) {
        setState(() => openFolder = null);
        loadVault();
      } else {
        setState(() => filesMode = false);
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    Widget page;
    if (pcMode && !locked && !showIntro) {
      page = pcScreen();
    } else if (xMode) {
      page = Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => xKeyboard = !xKeyboard),
                child: fullLines(xLines, green, 9),
              ),
            ),
            if (xKeyboard)
              Row(
                children: [
                  Expanded(child: keyboard()),
                  SizedBox(
                    width: 64,
                    height: 214,
                    child: InkWell(
                      onTap: submit,
                      child: Container(
                        alignment: Alignment.center,
                        color: purple.withOpacity(0.25),
                        child: Text(
                          '⏎',
                          style: TextStyle(color: purple, fontSize: 26),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      );
    } else {
      page = Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            Expanded(
              child: showIntro
                  ? introScreen()
                  : locked
                      ? lockScreen()
                      : filesMode
                          ? filesScreen()
                          : Column(
                              children: [
                                if (!launchMode) welcome(),
                                Expanded(
                                  child: Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: ListView.builder(
                                      controller: scroll,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      itemCount: lines.length,
                                      itemBuilder: (c, i) {
                                        final l = lines[i];
                                        return Text(
                                          l.isEmpty ? ' ' : l,
                                          textDirection: TextDirection.ltr,
                                          style: TextStyle(
                                            color: l.contains('ERROR')
                                                ? Colors.redAccent
                                                : l.startsWith('ghost@')
                                                    ? purple
                                                    : Colors.white,
                                            fontFamily: 'monospace',
                                            fontSize: font,
                                            height: 1.35,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
            ),
            if (!showIntro && !locked && !filesMode) systemResult(),
            if (!showIntro)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.all(10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: Colors.black,
                  border: Border.all(color: purple.withOpacity(0.45)),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  locked ? '' : 'ghost@hsisa:~\$ $input▌',
                  style: TextStyle(
                    color: purple,
                    fontFamily: 'monospace',
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            if (!showIntro)
              Row(
                children: [
                  Expanded(child: keyboard()),
                  SizedBox(
                    width: 64,
                    height: 214,
                    child: InkWell(
                      onTap: submit,
                      child: Container(
                        alignment: Alignment.center,
                        color: purple.withOpacity(0.35),
                        child: Text(
                          '⏎',
                          style: TextStyle(color: purple, fontSize: 28),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (locked) const SizedBox(height: 38),
          ],
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (d, r) {
        if (!d) {
          onBack();
        }
      },
      child: page,
    );
  }
}

// ===== ملف 3 - Video Maker - في نفس الملف =====
class VideoMakerPage extends StatefulWidget {
  const VideoMakerPage({super.key});
  @override
  State<VideoMakerPage> createState() => _VideoState();
}

class _VideoState extends State<VideoMakerPage> {
  late WebViewController web;
  int tab = 3;
  bool loadingAI = false;
  TextEditingController descCtrl = TextEditingController();
  TextEditingController htmlCtrl = TextEditingController(
    text: '<div id="top"><canvas id="cv"></canvas></div>',
  );
  TextEditingController cssCtrl = TextEditingController(
    text: 'body{background:#000;margin:0}\ncanvas{width:100%;height:100%}',
  );
  TextEditingController jsCtrl = TextEditingController(
    text:
        'const cv=document.getElementById("cv");\nconst ctx=cv.getContext("2d");\n// كتب الكود هنا',
  );
  String typedCode = '';

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    runCode();
  }

  void runCode() {
    final full =
        '<html><head><style>${cssCtrl.text}</style></head><body>${htmlCtrl.text}<script>${jsCtrl.text}<\/script></body></html>';
    web.loadHtmlString(full);
    setState(() {
      typedCode = '';
    });
    final all =
        'HTML:\n${htmlCtrl.text}\n\nCSS:\n${cssCtrl.text}\n\nJS:\n${jsCtrl.text}';
    int i = 0;
    Future.doWhile(() async {
      await Future.delayed(const Duration(milliseconds: 8));
      if (!mounted) {
        return false;
      }
      if (i >= all.length) {
        return false;
      }
      i += 5;
      if (mounted) {
        setState(
          () => typedCode = all.substring(0, i.clamp(0, all.length)),
        );
      }
      return i < all.length;
    });
  }

  Future<void> genFromDesc() async {
    final desc = descCtrl.text.trim();
    if (desc.isEmpty) {
      return;
    }
    setState(() => loadingAI = true);
    final code = await aiText(
      'صايب كود HTML/CSS/JS كامل لفيديو: $desc. رجع غير الكود، بلا شرح. الفيديو يكون بأعلى جودة، بحال Instagram، Top quality. قسم الكود بـ //HTML //CSS //JS',
      system:
          'You are Hsisa video maker. Return ONLY code with //HTML //CSS //JS sections.',
      tokens: 3000,
    );
    setState(() => loadingAI = false);
    if (code == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('السيرفر عامر، عاود من بعد')),
        );
      }
      return;
    }
    final parts = code.split('//CSS');
    if (parts.isNotEmpty) {
      htmlCtrl.text = parts[0]
          .replaceAll('//HTML', '')
          .replaceAll('```html', '')
          .replaceAll('```', '')
          .trim();
    }
    if (parts.length > 1) {
      final p2 = parts[1].split('//JS');
      cssCtrl.text = p2[0]
          .replaceAll('```css', '')
          .replaceAll('```', '')
          .trim();
      if (p2.length > 1) {
        jsCtrl.text = p2[1]
            .replaceAll('```js', '')
            .replaceAll('```javascript', '')
            .replaceAll('```', '')
            .trim();
      }
    }
    runCode();
    setState(() => tab = 3);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'my-sWORD - Video Maker',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.download, color: Colors.white),
            onPressed: () async {
              try {
                final shot = await web.runJavaScriptReturningResult(
                  'document.documentElement.outerHTML',
                );
                final docs = await getApplicationDocumentsDirectory();
                final f = File(
                  '${docs.path}/hsisa_video_${DateTime.now().millisecondsSinceEpoch}.html',
                );
                await f.writeAsString(shot.toString());
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تحفظ في التليفون ✅')),
                  );
                }
              } catch (_) {}
            },
            tooltip: 'نزل الفيديو',
          ),
          IconButton(
            icon: const Icon(Icons.video_library, color: Colors.white),
            onPressed: () async {
              final v = await ImagePicker().pickVideo(
                source: ImageSource.gallery,
              );
              if (v != null) {
                final docs = await getApplicationDocumentsDirectory();
                await File(v.path).copy(
                  '${docs.path}/hsisa_video_import_${DateTime.now().millisecondsSinceEpoch}.mp4',
                );
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('دخل الفيديو ✅')),
                  );
                }
              }
            },
            tooltip: 'دخل فيديو عندك',
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'وصف بالدارجة... مثلا: بغيت قلب كينبض',
                      hintStyle: TextStyle(color: Colors.white38),
                      border: OutlineInputBorder(),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFA855F7)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFA855F7),
                  ),
                  onPressed: loadingAI ? null : genFromDesc,
                  child: Text(loadingAI ? '...' : 'صايب'),
                ),
              ],
            ),
          ),
          Row(
            children: ['HTML', 'CSS', 'JS', 'Result']
                .asMap()
                .entries
                .map(
                  (e) => Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => tab = e.key),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        color:
                            tab == e.key ? Colors.white : Colors.grey[800],
                        child: Center(
                          child: Text(
                            e.value,
                            style: TextStyle(
                              color:
                                  tab == e.key ? Colors.black : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          Expanded(
            flex: 55,
            child: tab == 3
                ? WebViewWidget(controller: web)
                : TextField(
                    controller: tab == 0
                        ? htmlCtrl
                        : tab == 1
                            ? cssCtrl
                            : jsCtrl,
                    maxLines: null,
                    expands: true,
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: const InputDecoration(
                      filled: true,
                      fillColor: Color(0xFF1E1E1E),
                      border: InputBorder.none,
                    ),
                  ),
          ),
          Container(
            height: 110,
            width: double.infinity,
            color: const Color(0xFF080208),
            padding: const EdgeInsets.all(10),
            child: SingleChildScrollView(
              child: Text(
                typedCode.isEmpty
                    ? 'الكود غادي يتكتب هنا قدامك...'
                    : typedCode,
                style: const TextStyle(
                  color: Color(0xFFFF9EC6),
                  fontFamily: 'monospace',
                  fontSize: 10,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                minimumSize: const Size(double.infinity, 48),
              ),
              onPressed: () {
                runCode();
                setState(() => tab = 3);
              },
              child: const Text(
                'RUN ▶ - صايب فيديو',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ===== Painters =====
const continents = <List<List<double>>>[
  [
    [-168, 66],
    [-140, 70],
    [-125, 71],
    [-110, 68],
    [-95, 69],
    [-85, 66],
    [-80, 62],
    [-78, 58],
    [-65, 50],
    [-60, 46],
    [-70, 42],
    [-74, 39],
    [-76, 35],
    [-80, 32],
    [-81, 26],
    [-84, 30],
    [-89, 29],
    [-94, 29],
    [-97, 26],
    [-97, 22],
    [-94, 18],
    [-90, 21],
    [-87, 21],
    [-83, 9],
    [-79, 9],
    [-83, 15],
    [-90, 14],
    [-97, 16],
    [-102, 20],
    [-105, 23],
    [-110, 24],
    [-114, 30],
    [-117, 33],
    [-122, 37],
    [-124, 46],
    [-130, 54],
    [-145, 60],
    [-158, 58],
    [-165, 60],
  ],
  [
    [-79, 9],
    [-72, 12],
    [-64, 10],
    [-52, 5],
    [-44, -3],
    [-35, -8],
    [-39, -15],
    [-40, -22],
    [-48, -26],
    [-52, -33],
    [-58, -39],
    [-65, -41],
    [-65, -45],
    [-68, -50],
    [-68, -54],
    [-71, -54],
    [-74, -50],
    [-73, -44],
    [-73, -37],
    [-71, -30],
    [-70, -20],
    [-70, -18],
    [-75, -15],
    [-77, -12],
    [-80, -5],
    [-80, 1],
    [-77, 4],
  ],
  [
    [-17, 15],
    [-16, 21],
    [-13, 28],
    [-9, 31],
    [-6, 35],
    [3, 37],
    [10, 37],
    [11, 34],
    [20, 32],
    [25, 32],
    [30, 31],
    [32, 31],
    [34, 28],
    [35, 24],
    [37, 22],
    [39, 20],
    [41, 16],
    [43, 12],
    [48, 11],
    [51, 12],
    [48, 5],
    [42, -2],
    [40, -8],
    [40, -15],
    [36, -20],
    [33, -26],
    [28, -33],
    [20, -35],
    [17, -32],
    [15, -27],
    [12, -18],
    [13, -12],
    [9, -1],
    [9, 4],
    [4, 6],
    [-2, 5],
    [-8, 4],
    [-13, 8],
  ],
  [
    [-9, 43],
    [-9, 37],
    [-2, 37],
    [0, 39],
    [3, 42],
    [7, 44],
    [10, 44],
    [12, 42],
    [15, 40],
    [16, 38],
    [18, 40],
    [19, 42],
    [23, 36],
    [24, 38],
    [23, 40],
    [26, 41],
    [28, 41],
    [30, 46],
    [28, 45],
    [32, 46],
    [38, 47],
    [40, 50],
    [48, 52],
    [55, 51],
    [60, 55],
    [68, 55],
    [75, 50],
    [85, 50],
    [95, 50],
    [105, 52],
    [115, 53],
    [122, 53],
    [130, 48],
    [135, 45],
    [140, 40],
    [142, 35],
    [129, 33],
    [122, 31],
    [120, 25],
    [108, 15],
    [105, 8],
    [103, 2],
    [100, 7],
    [98, 16],
    [92, 21],
    [89, 22],
    [80, 13],
    [77, 8],
    [72, 20],
    [66, 25],
    [57, 27],
    [52, 29],
    [50, 24],
    [55, 24],
    [59, 22],
    [55, 17],
    [45, 12],
    [43, 12],
    [39, 20],
    [35, 28],
    [36, 36],
    [30, 36],
    [27, 37],
    [22, 37],
    [19, 42],
    [12, 44],
    [3, 43],
    [-2, 44],
    [-2, 48],
    [-5, 48],
    [-2, 50],
    [0, 51],
    [5, 53],
    [8, 54],
    [8, 57],
    [5, 58],
    [5, 60],
    [10, 65],
    [18, 69],
    [25, 71],
    [35, 68],
    [45, 68],
    [60, 69],
    [75, 72],
    [90, 75],
    [105, 77],
    [120, 73],
    [135, 72],
    [150, 70],
    [165, 69],
    [178, 66],
    [170, 60],
    [160, 55],
    [150, 50],
    [142, 45],
  ],
  [
    [113, -22],
    [114, -28],
    [115, -34],
    [118, -35],
    [124, -33],
    [130, -32],
    [134, -33],
    [136, -35],
    [138, -35],
    [140, -38],
    [145, -38],
    [150, -37],
    [153, -32],
    [153, -27],
    [151, -24],
    [149, -20],
    [146, -19],
    [143, -15],
    [142, -11],
    [142, -14],
    [141, -17],
    [136, -15],
    [136, -12],
    [132, -11],
    [130, -12],
    [126, -14],
    [122, -17],
    [118, -20],
  ],
];

class MatrixPainter extends CustomPainter {
  final double t;
  MatrixPainter(this.t);
  static final cache = <String, TextPainter>{};
  static TextPainter painterFor(String ch, int level, double size) {
    return cache.putIfAbsent(
      '$ch|$level|${size.round()}',
      () => TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
            color: level == 3
                ? Colors.white
                : level == 2
                    ? const Color(0xFF9DFFB0)
                    : level == 1
                        ? const Color(0xFF00CC33)
                        : const Color(0xFF005C17),
            fontFamily: 'monospace',
            fontSize: size,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }

  static String bitAt(int x, int y, int frame) {
    var h = (x * 73856093) ^ (y * 19349663) ^ (frame * 83492791);
    h = h ^ (h >> 13);
    h = h * 1274126177;
    h = h ^ (h >> 16);
    return h.isEven ? '0' : '1';
  }

  static bool insideSkull(double x, double y) {
    final cranium =
        (x * x) / (0.80 * 0.80) +
            ((y + 0.20) * (y + 0.20)) / (0.74 * 0.74) <=
        1;
    final jaw =
        (x * x) / (0.50 * 0.50) +
            ((y - 0.48) * (y - 0.48)) / (0.44 * 0.44) <=
        1;
    if (!cranium && !jaw) {
      return false;
    }
    if (((x + 0.35) * (x + 0.35) + (y - 0.08) * (y - 0.08)) <
        0.21 * 0.21) {
      return false;
    }
    if (((x - 0.35) * (x - 0.35) + (y - 0.08) * (y - 0.08)) <
        0.21 * 0.21) {
      return false;
    }
    final noseY = (y - 0.30) / 0.24;
    if (y > 0.30 && y < 0.54 && x.abs() < 0.035 + 0.075 * noseY) {
      return false;
    }
    if (((x + 0.78) * (x + 0.78) + (y - 0.46) * (y - 0.46)) <
        0.30 * 0.30) {
      return false;
    }
    if (((x - 0.78) * (x - 0.78) + (y - 0.46) * (y - 0.46)) <
        0.30 * 0.30) {
      return false;
    }
    return true;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: Alignment.center,
          radius: 1.1,
          colors: [
            const Color(0xFF063B1C),
            const Color(0xFF021A0C),
            Colors.black,
          ],
        ).createShader(Offset.zero & size),
    );
    const cell = 11.0;
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    final frame = (t * 180).floor();
    for (var col = 0; col < cols; col++) {
      for (var stream = 0; stream < 2; stream++) {
        if (stream == 1 && col % 2 == 1) {
          continue;
        }
        final speed = 2 + ((col + stream * 3) * 7) % 4;
        final head =
            ((frame * speed ~/ 3) + (col * 37) + (stream * rows ~/ 2)) %
                (rows + 24) -
            12;
        for (var trail = 0; trail < 20; trail++) {
          final row = head - trail;
          if (row < 0 || row >= rows) {
            continue;
          }
          painterFor(
            bitAt(col + stream * 100, row, frame ~/ 2),
            trail == 0 ? 3 : trail < 4 ? 1 : 0,
            10,
          ).paint(canvas, Offset(col * cell, row * cell));
        }
      }
    }
    final skullW = min(size.width * 0.80, size.height * 0.52);
    final skullH = skullW * 1.12;
    final startX = (size.width - skullW) / 2;
    final startY = (size.height - skullH) / 2;
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      skullW * 0.58,
      Paint()
        ..color = const Color(0xFF00FF41).withOpacity(0.10)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 42),
    );
    const step = 7.5;
    final nx = (skullW / step).ceil();
    final ny = (skullH / step).ceil();
    for (var gy = 0; gy < ny; gy++) {
      for (var gx = 0; gx < nx; gx++) {
        final x = (gx / nx) * 2 - 1;
        final y = (gy / ny) * 2 - 1;
        if (!insideSkull(x, y)) {
          continue;
        }
        painterFor(
          bitAt(gx, gy, frame ~/ 5),
          ((gx * 3 + gy + frame ~/ 6) % 17 == 0) ? 3 : 2,
          7,
        ).paint(canvas, Offset(startX + gx * step, startY + gy * step));
      }
    }
  }

  @override
  bool shouldRepaint(MatrixPainter o) => o.t != t;
}

class ClockPainter extends CustomPainter {
  final DateTime now;
  final Color color;
  ClockPainter(this.now, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    for (var i = 0; i < 60; i++) {
      final a = i * pi / 30;
      final big = i % 5 == 0;
      canvas.drawLine(
        c +
            Offset(
              cos(a) * r * (big ? 0.84 : 0.9),
              sin(a) * r * (big ? 0.84 : 0.9),
            ),
        c + Offset(cos(a) * r * 0.97, sin(a) * r * 0.97),
        Paint()
          ..color = big ? Colors.white : color
          ..strokeWidth = big ? 2 : 1,
      );
    }
    final sec = now.second / 60 * 2 * pi - pi / 2;
    canvas.drawLine(
      c,
      c + Offset(cos(sec) * r * 0.72, sin(sec) * r * 0.72),
      Paint()
        ..color = color
        ..strokeWidth = 2,
    );
    canvas.drawCircle(c, 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(ClockPainter o) => o.now != now;
}

class RadarPainter extends CustomPainter {
  final double t;
  final Color main;
  RadarPainter(this.t, [this.main = const Color(0xFFA855F7)]);
  static const cities = [
    [-7.6, 33.6],
    [2.3, 48.8],
    [0.0, 51.5],
    [-74.0, 40.7],
    [-118.2, 34.0],
    [-87.6, 41.8],
    [-46.6, -23.5],
    [-58.4, -34.6],
    [3.4, 6.5],
    [31.2, 30.0],
    [28.0, -26.2],
    [55.3, 25.2],
    [72.8, 19.0],
    [77.2, 28.6],
    [103.8, 1.3],
    [116.4, 39.9],
    [139.7, 35.7],
    [151.2, -33.8],
    [37.6, 55.7],
    [-99.1, 19.4],
    [18.4, -33.9],
    [67.0, 24.8],
  ];
  static const links = [
    [0, 1],
    [0, 9],
    [1, 2],
    [1, 18],
    [2, 3],
    [3, 4],
    [3, 5],
    [3, 19],
    [4, 16],
    [5, 6],
    [6, 7],
    [0, 8],
    [8, 20],
    [9, 11],
    [11, 12],
    [12, 13],
    [13, 14],
    [14, 15],
    [15, 16],
    [14, 17],
    [1, 9],
    [9, 10],
    [10, 20],
    [11, 21],
    [21, 12],
    [0, 3],
    [1, 11],
    [16, 17],
  ];
  static bool inside(double lon, double lat, List<List<double>> poly) {
    var result = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i][0];
      final yi = poly[i][1];
      final xj = poly[j][0];
      final yj = poly[j][1];
      if (((yi > lat) != (yj > lat)) &&
          (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi)) {
        result = !result;
      }
    }
    return result;
  }

  static final lights = _makeLights();
  static List<List<double>> _makeLights() {
    final rnd = Random(7);
    final out = <List<double>>[];
    while (out.length < 500) {
      final lon = -180 + rnd.nextDouble() * 360;
      final lat = -55 + rnd.nextDouble() * 130;
      for (final poly in continents) {
        if (inside(lon, lat, poly)) {
          out.add([lon, lat, rnd.nextDouble()]);
          break;
        }
      }
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final blue = main;
    const gold = Color(0xFFFFC46B);
    canvas.drawCircle(
      c,
      r * 1.05,
      Paint()
        ..color = blue.withOpacity(0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.45, -0.55),
          radius: 1.2,
          colors: [
            const Color(0xFF2A0A4A),
            const Color(0xFF1B0B3D),
            const Color(0xFF020B1F),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    final lon0 = t * 360;
    double diff(double lon) {
      var d = (lon - lon0) % 360;
      if (d > 180) d -= 360;
      if (d < -180) d += 360;
      return d;
    }

    Offset proj(double lon, double lat) {
      final d = diff(lon);
      return Offset(
        c.dx + sin(d * pi / 180) * cos(lat * pi / 180) * r,
        c.dy - sin(lat * pi / 180) * r,
      );
    }

    bool vis(double lon) => diff(lon).abs() < 88;
    for (final poly in continents) {
      final path = Path();
      var started = false;
      for (final pt in poly) {
        if (diff(pt[0]).abs() >= 90) {
          started = false;
          continue;
        }
        final o = proj(pt[0], pt[1]);
        if (!started) {
          path.moveTo(o.dx, o.dy);
          started = true;
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF0A1E3A).withOpacity(0.85)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = gold.withOpacity(0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }
    for (final p in lights) {
      if (!vis(p[0])) {
        continue;
      }
      canvas.drawCircle(
        proj(p[0], p[1]),
        0.7 + p[2] * 1.3,
        Paint()..color = gold.withOpacity(0.9),
      );
    }
    for (final link in links) {
      final a = cities[link[0]];
      final b = cities[link[1]];
      if (!vis(a[0]) || !vis(b[0])) {
        continue;
      }
      final pa = proj(a[0], a[1]);
      final pb = proj(b[0], b[1]);
      final mid = Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2);
      final ctrl = c + (mid - c) * 1.22;
      canvas.drawPath(
        Path()
          ..moveTo(pa.dx, pa.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, pb.dx, pb.dy),
        Paint()
          ..color = blue.withOpacity(0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
    }
    for (final city in cities) {
      if (!vis(city[0])) {
        continue;
      }
      canvas.drawCircle(
        proj(city[0], city[1]),
        1.8,
        Paint()..color = Colors.white,
      );
    }
    canvas.restore();
    canvas.drawCircle(
      c,
      r,
      Paintكمل من هنا، هادي هي التكملة ديال الكود اللي تقطع، لصقها في الآخر ديال `main.dart`، منين حبس:

```dart
        ..color = blue.withOpacity(0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(RadarPainter o) => o.t != t;
}

class ArcPainter extends CustomPainter {
  final double part;
  ArcPainter(this.part);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8);
    canvas.drawArc(
      rect,
      0,
      2 * pi,
      false,
      Paint()
        ..color = const Color(0xFF29B6F6).withOpacity(0.2)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    canvas.drawArc(
      rect,
      -pi / 2,
      2 * pi * part,
      false,
      Paint()
        ..color = const Color(0xFF29B6F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(ArcPainter o) => o.part != part;
}

class ShatterPainter extends CustomPainter {
  final double t;
  ShatterPainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.black,
    );
  }

  @override
  bool shouldRepaint(ShatterPainter o) => o.t != t;
}
