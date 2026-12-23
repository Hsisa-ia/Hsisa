import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:camera/camera.dart';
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
String aiProvider = 'auto';
const home = MethodChannel('hsisa/home');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const HsisaApp());
}

class HsisaApp extends StatefulWidget {
  const HsisaApp({ super.key });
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
    } catch (e) {
    }
    if (p) {
      sessionUnlocked = false;
      navKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const GhostPage()),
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

Future<String?> aiText(String prompt, { String? system, int tokens = 500 }) async {
  if ((aiProvider == 'auto' || aiProvider == 'gemini') && geminiKey.isNotEmpty) {
    for (final m in ['gemini-3-flash', 'gemini-2.5-flash']) {
      final cl = HttpClient();
      try {
        final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
        q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        q.headers.set('x-goog-api-key', geminiKey);
        q.add(utf8.encode(jsonEncode({
          if (system != null) 'systemInstruction': { 'parts': [ { 'text': system } ] },
          'contents': [ { 'role': 'user', 'parts': [ { 'text': prompt } ] } ],
          'generationConfig': { 'maxOutputTokens': tokens }
        })));
        final r = await q.close().timeout(const Duration(seconds: 20));
        final t = await r.transform(utf8.decoder).join();
        if (r.statusCode == 200) {
          final d = jsonDecode(t) as Map<String, dynamic>;
          final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
          final o = parts?.map((e) => e['text'] ?? '').join().trim() ?? '';
          if (o.isNotEmpty) {
            return o;
          }
        }
      } catch (e) {
      } finally {
        cl.close();
      }
    }
  }
  final cfgs = <List<String>>[];
  if (aiProvider == 'auto' || aiProvider == 'groq') {
    cfgs.add(['https://api.groq.com/openai/v1/chat/completions', groqKey]);
  }
  if (aiProvider == 'auto' || aiProvider == 'router') {
    cfgs.add(['https://openrouter.ai/api/v1/chat/completions', routerKey]);
  }
  for (final cfg in cfgs) {
    if (cfg[1].isEmpty) {
      continue;
    }
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse(cfg[0]));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      q.add(utf8.encode(jsonEncode({
        'model': 'openai/gpt-oss-120b',
        'max_tokens': tokens,
        'messages': [
          if (system != null) { 'role': 'system', 'content': system },
          { 'role': 'user', 'content': prompt }
        ]
      })));
      final r = await q.close().timeout(const Duration(seconds: 20));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final o = (d['choices'] as List?)?.first['message']?['content'] ?? '';
        if (o.toString().trim().isNotEmpty) {
          return o.toString().trim();
        }
      }
    } catch (e) {
    } finally {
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
      final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set('x-goog-api-key', geminiKey);
      q.add(utf8.encode(jsonEncode({
        'contents': [
          {
            'role': 'user',
            'parts': [
              { 'text': prompt },
              if (input != null) { 'inlineData': { 'mimeType': 'image/jpeg', 'data': base64Encode(input) } }
            ]
          }
        ],
        'generationConfig': { 'responseModalities': ['TEXT', 'IMAGE'] }
      })));
      final r = await q.close().timeout(const Duration(seconds: 60));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
        for (final e in parts ?? []) {
          final b = e['inlineData']?['data'];
          if (b != null) {
            return base64Decode(b);
          }
        }
      }
    } catch (e) {
    } finally {
      cl.close();
    }
  }
  return null;
}

Future<String?> aiVisionSign(Uint8List img) async {
  if (geminiKey.isEmpty) {
    return null;
  }
  final cl = HttpClient();
  try {
    final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$geminiKey'));
    q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    q.add(utf8.encode(jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            { 'text': 'شوف اليد فهاد التصويرة. هادي لغة الإشارة المغربية. رجع ليا غير كلمة وحدة قصيرة بالدارجة: سلام، أنا، سميتي، بغيت، نمشي، ناكل، نشرب، شكرا، عافاك، سمح ليا، لا، آه، ماما، بابا، باي. إلا ما بانش يد واضحة رجع: والو. بلا شرح.' },
            { 'inlineData': { 'mimeType': 'image/jpeg', 'data': base64Encode(img) } }
          ]
        }
      ],
      'generationConfig': { 'maxOutputTokens': 30 }
    })));
    final r = await q.close().timeout(const Duration(seconds: 15));
    final t = await r.transform(utf8.decoder).join();
    if (r.statusCode == 200) {
      final d = jsonDecode(t) as Map<String, dynamic>;
      final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
      final o = parts?.map((e) => e['text'] ?? '').join().trim() ?? '';
      if (o.isEmpty || o.contains('والو')) {
        return null;
      }
      return o;
    }
  } catch (e) {
  } finally {
    cl.close();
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
  const ChatPage({ super.key });
  @override
  State<ChatPage> createState() => _ChatState();
}

class _ChatState extends State<ChatPage> {
  final controller = TextEditingController();
  final scroll = ScrollController();
  int mode = 0;
  XFile? selected;
  bool loading = false;
  final messages = <Msg>[const Msg('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور، ونبدلو تصاورك.', false)];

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
    } catch (e) {
    }
  }

  Future<void> saveChat() async {
    try {
      await (await chatFile()).writeAsString(jsonEncode(messages.where((m) => m.image == null).map((m) => { 't': m.text, 'u': m.user }).toList()));
    } catch (e) {
    }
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
    saveChat();
    try {
      if (mode == 0) {
        final h = messages.length > 11 ? messages.sublist(messages.length - 11, messages.length - 1) : messages.sublist(0, messages.length - 1);
        final ctx = h.map((m) => '${m.user ? 'User' : 'Hsisa'}: ${m.text}').join('\n');
        final o = await aiText(ctx.isEmpty ? text : '$ctx\nUser: $text', system: 'أنت Hsisa، جاوب بالدارجة إلا هضر معاك بالدارجة. كن مختصراً وتذكر المحادثة.');
        if (mounted) {
          setState(() => messages.add(Msg(o ?? 'السيرفر عامر، عاود من بعد.', false)));
        }
      } else {
        final b = await aiImage(text, image);
        if (b != null) {
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/hsisa_vault/tsawer');
          await dir.create(recursive: true);
          await File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg').writeAsBytes(b);
        }
        if (mounted) {
          setState(() => messages.add(Msg(b == null ? 'السيرفر عامر، عاود من بعد.' : 'ها هي التصويرة، في /k في tsawer.', false, b)));
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => messages.add(const Msg('وقع خطأ، عاود جرب.', false)));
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
          padding: const EdgeInsets.symmetric(vertical: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: mode == v ? const Color(0xFF7C3AED) : Colors.white.withOpacity(0.05),
            border: Border.all(color: Colors.white12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(l, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  Widget provBtn(String l, String v) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: InkWell(
        onTap: () => setState(() => aiProvider = v),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: aiProvider == v ? const Color(0xFFA855F7) : Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(l, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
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
          )
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF160A33), Color(0xFF07162E), Colors.black],
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  modeBtn('هضرة', 0),
                  const SizedBox(width: 10),
                  modeBtn('صاوب تصويرة', 1),
                  const SizedBox(width: 10),
                  modeBtn('بدل تصويرة', 2),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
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
                padding: const EdgeInsets.all(20),
                itemCount: messages.length + (loading ? 1 : 0),
                itemBuilder: (c, i) {
                  if (i == messages.length) {
                    return const Text('Hsisa كيفكر...', style: TextStyle(color: Colors.white70));
                  }
                  final m = messages[i];
                  return Align(
                    alignment: m.user ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 10),
                      padding: const EdgeInsets.all(16),
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * 0.85),
                      decoration: BoxDecoration(
                        color: m.user ? const Color(0xFF2563EB) : const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m.image != null) ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Image.memory(m.image!),
                          ),
                          if (m.image != null) const SizedBox(height: 10),
                          SelectableText(m.text, style: const TextStyle(fontSize: 16, height: 1.6)),
                          if (!m.user) Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () => Clipboard.setData(ClipboardData(text: m.text)),
                                child: const Text('Copy'),
                              ),
                              if (m.image != null) TextButton(
                                onPressed: () async {
                                  try {
                                    await Gal.putImageBytes(m.image!, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}');
                                  } catch (e) {
                                  }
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
            if (selected != null) Row(
              children: [
                Image.file(File(selected!.path), width: 60, height: 60, fit: BoxFit.cover),
                const Expanded(child: Text('التصويرة واجدة')),
                IconButton(onPressed: () => setState(() => selected = null), icon: const Icon(Icons.close)),
              ],
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    IconButton.filled(
                      onPressed: () async {
                        final img = await ImagePicker().pickImage(source: ImageSource.gallery);
                        if (img != null) {
                          setState(() {
                            selected = img;
                            mode = 2;
                          });
                        }
                      },
                      icon: const Icon(Icons.add_photo_alternate),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        onSubmitted: (_) => send(),
                        decoration: const InputDecoration(hintText: 'كتب هنا...', border: InputBorder.none),
                      ),
                    ),
                    IconButton.filled(onPressed: loading ? null : send, icon: const Icon(Icons.send)),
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

// ================= GHOST PAGE - الكود القديم ديالك =================

class GhostPage extends StatefulWidget {
  const GhostPage({ super.key });
  @override
  State<GhostPage> createState() => _GhostState();
}

class _GhostState extends State<GhostPage> with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7);
  static const green = Color(0xFF22C55E);
  static const infoBlue = Color(0xFF29B6F6);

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
  int playerIndex = 0;
  int kbMode = 0;
  int xCounter = 0;
  int sortMode = 0;
  double font = 12.5;

  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  String lastGen = '';
  String pendingAction = '';
  String wGrey = '';
  String wGreen = '';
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

  final lines = sessionUnlocked ? <String>['Ghost Console version 2.0-h', '', 'Type /ch for commands', ''] : <String>[];

  bool checkPw(String t) {
    return sha256.convert(utf8.encode(t)).toString() == sha256.convert(utf8.encode('himm')).toString();
  }

  void playRate(double rate, double volume) {
    SystemSound.play(rate < 1 ? SystemSoundType.alert : SystemSoundType.click);
  }

  void keySound() {
    playRate(1.35, 0.9);
  }

  void keySoundFor(String k) {
    HapticFeedback.lightImpact();
    playRate(1.15 + ((k.isEmpty ? 0 : k.codeUnitAt(0)) % 8) * 0.07, 0.9);
  }

  void hsisaSound() {
    playRate(1.8, 0.6);
  }

  void sendSound() {
    playRate(0.75, 1.0);
  }

  Future<void> shatter() async {
    glass.stop().then((_) => glass.play(AssetSource('glass.mp3'))).catchError((_) {
    });
    for (var i = 0; i < 8; i++) {
      HapticFeedback.heavyImpact();
      await Future.delayed(const Duration(milliseconds: 110));
    }
  }

  Future<void> loadVault() async {
    final docs = await getApplicationDocumentsDirectory();
    vault = Directory('${docs.path}/hsisa_vault');
    await vault!.create(recursive: true);
    await Directory('${vault!.path}/.trash').create(recursive: true);
    await Directory('${vault!.path}/.secrets').create(recursive: true);
    folders = vault!.listSync().whereType<Directory>().map((d) => d.path.split('/').last).where((f) => !f.startsWith('.') && (searchQuery.isEmpty || f.toLowerCase().contains(searchQuery))).toList()..sort();
    if (openFolder != null) {
      final dir = Directory('${vault!.path}/$openFolder');
      vaultFiles = dir.existsSync() ? dir.listSync().whereType<File>().where((f) => searchQuery.isEmpty || f.path.split('/').last.toLowerCase().contains(searchQuery)).toList() : [];
      if (sortMode == 0) {
        vaultFiles.sort((a, b) => a.path.compareTo(b.path));
      } else if (sortMode == 1) {
        vaultFiles.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      } else {
        vaultFiles.sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
      }
    }
    if (mounted) {
      setState(() {
      });
    }
  }

  @override
  void initState() {
    super.initState();
    globeAnim = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
    loadVault();
    if (sessionUnlocked) {
      InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true).then((a) {
        if (mounted) {
          setState(() => allApps = a);
        }
      }).catchError((_) {
      });
    }
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !showIntro) {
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
    for (final p in players) {
      p.dispose();
    }
    glass.dispose();
    super.dispose();
  }

  Widget movingMap(double s) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: globeAnim,
        builder: (c, _) => CustomPaint(size: Size(s, s), painter: RadarPainter(globeAnim.value)),
      ),
    );
  }

  Widget greyMap(double s) {
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix([0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]),
      child: movingMap(s),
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
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || !xMode) {
        return;
      }
      setState(() {
        for (var i = 0; i < 16; i++) {
          xCounter++;
          xLines.add('${xCounter.toRadixString(16).padLeft(6, '0')} ${List.generate(92, (_) => chars[rnd.nextInt(chars.length)]).join()}');
        }
        if (xLines.length > 220) {
          xLines.removeRange(0, xLines.length - 220);
        }
      });
    });
  }

  void add(String t) {
    addMany([t]);
  }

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
      setState(() => input += shift && kbMode == 0 ? k.toUpperCase() : k);
    }
    updateLive();
  }

  Future<void> speak() async {
    final h = DateTime.now().hour;
    try {
      await tts.setLanguage('en-US');
      await tts.setPitch(0.7);
      await tts.setSpeechRate(0.45);
      await tts.speak('Access granted. Welcome back, Hsisa. ${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}.');
    } catch (e) {
    }
  }

  Future<void> startReveal() async {
    speak();
    if (mounted) {
      setState(() {
        reveal = 5;
        pcMode = true;
        pcStage = 0;
      });
    }
    keySound();
    await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted) {
      return;
    }
    setState(() => pcStage = 1);
    keySound();
    await Future.delayed(const Duration(milliseconds: 750));
    if (!mounted) {
      return;
    }
    setState(() => pcStage = 2);
    sendSound();
    await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted) {
      return;
    }
    setState(() => pcStage = 3);
    keySound();
    await Future.delayed(const Duration(milliseconds: 450));
    if (!mounted) {
      return;
    }
    setState(() => pcStage = 4);
    keySound();
    await Future.delayed(const Duration(milliseconds: 450));
    if (!mounted) {
      return;
    }
    setState(() => pcStage = 5);
    sendSound();
    final h = now.hour;
    await typeOut(['HSISA-UI', 'Access granted.', '${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}, hsisa', 'System online :: secure channel', 'Apps loaded :: ${allApps.length}', 'Type /ch for commands', '']);
  }

  Future<void> playIntro() async {
    setState(() {
      showIntro = true;
      introPhase = 0;
      reveal = 0;
      wGrey = '';
      wGreen = '';
    });
    for (var i = 0; i < 14; i++) {
      if (!mounted) {
        return;
      }
      playRate(0.65, 0.5);
      await Future.delayed(const Duration(milliseconds: 140));
    }
    if (!mounted) {
      return;
    }
    setState(() => introPhase = 2);
    const grey = 'HSISA-UI online hsisa';
    for (var i = 1; i <= grey.length; i++) {
      if (!mounted) {
        return;
      }
      setState(() => wGrey = grey.substring(0, i));
      await Future.delayed(const Duration(milliseconds: 30));
    }
    await Future.delayed(const Duration(milliseconds: 120));
    const gr = 'system online';
    for (var i = 1; i <= gr.length; i++) {
      if (!mounted) {
        return;
      }
      setState(() => wGreen = gr.substring(0, i));
      await Future.delayed(const Duration(milliseconds: 30));
    }
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) {
      return;
    }
    setState(() => introPhase = 3);
    shatter();
    await Future.delayed(const Duration(milliseconds: 1100));
    if (mounted) {
      setState(() => showIntro = false);
    }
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
      } catch (e) {
      }
      if (mounted) {
        Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const ChatPage()), (r) => false);
      }
      return;
    }
    var isHome = false;
    try {
      isHome = await home.invokeMethod<bool>('requestHome') ?? false;
    } catch (e) {
    }
    if (!isHome) {
      setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME');
      return;
    }
    ghostArmed = true;
    sessionUnlocked = true;
    setState(() {
      locked = false;
      showIntro = true;
      introPhase = 0;
      reveal = 0;
    });
    try {
      allApps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true);
    } catch (e) {
    }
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
      pcMode = false;
    });
    xTimer?.cancel();
    final rnd = Random();
    String hex(int n) {
      return List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    }
    add('----- LAUNCH SEQUENCE :: ${app.name} ----- ${hex(16)}');
    for (var i = 0; i < 28; i++) {
      if (!mounted) {
        return;
      }
      addMany(List.generate(7, (_) => 'handshake 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} token ${hex(18)} :: OK'));
      await Future.delayed(const Duration(milliseconds: 45));
    }
    try {
      await home.invokeMethod('allowOnce', { 'package': app.packageName });
    } catch (e) {
    }
    var opened = false;
    try {
      opened = await home.invokeMethod<bool>('launch', { 'package': app.packageName }) ?? false;
    } catch (e) {
      add('LAUNCH ERROR :: $e');
    }
    if (!opened) {
      try {
        await InstalledApps.startApp(app.packageName);
        opened = true;
        add('OPENED :: ${app.name}');
      } catch (e) {
        add('MA T7ALCH :: ${app.name} $e');
      }
    } else {
      add('OPENED :: ${app.name}');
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
        if (n == k) {
          s += 100;
        }
        if (n.startsWith(k)) {
          s += 80;
        }
        if (n.contains(k)) {
          s += 60;
        }
        if (p.contains(k)) {
          s += 40;
        }
      }
      if (code.length >= 2 && n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[code.length - 1]) {
        s += 30;
      }
      return s;
    }
    final scored = allApps.map((a) => [score(a), a]).where((e) => (e[0] as int) > 0).toList()..sort((a, b) => (b[0] as int).compareTo(a[0] as int));
    if (scored.isEmpty) {
      return [];
    }
    final best = scored.first[0] as int;
    return scored.where((e) => (e[0] as int) >= best - 10).map((e) => e[1]).take(12).toList();
  }

  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lp = [];
    try {
      lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? [];
    } catch (e) {
    }
    final pkgs = lp.map((e) => e.toString()).toList();
    if (pkgs.contains(app.packageName)) {
      pkgs.remove(app.packageName);
      add('🔓 UNLOCKED :: ${app.name}');
    } else {
      pkgs.add(app.packageName);
      add('🔒 LOCKED :: ${app.name}');
      try {
        await home.invokeMethod('openAccessibility');
      } catch (e) {
      }
    }
    try {
      await home.invokeMethod('setLocked', { 'packages': pkgs });
    } catch (e) {
    }
  }

  void choose(List<dynamic> f, String a) {
    pending = f;
    pendingAction = a;
    add('Found ${f.length} apps, type number:');
    for (var i = 0; i < f.length; i++) {
      add('${i + 1}. ${f[i].name}');
    }
  }

  Widget infoCircle(String l, String v, double part) {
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
              Text(l, style: const TextStyle(color: infoBlue, fontFamily: 'monospace', fontSize: 11)),
              Text(v, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> showAppInfo(dynamic app) async {
    List<dynamic> lp = [];
    try {
      lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? [];
    } catch (e) {
    }
    final isL = lp.contains(app.packageName);
    final ts = app.installedTimestamp;
    final inst = ts == null || ts == 0 ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(ts);
    if (!mounted) {
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: Container(
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(22, 42, 22, 24),
          child: Column(
            children: [
              const Text('INFORMATION', style: TextStyle(color: infoBlue, fontFamily: 'monospace', fontSize: 22, letterSpacing: 5)),
              const SizedBox(height: 30),
              Container(
                width: 190,
                height: 190,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: infoBlue, width: 2)),
                child: app.icon == null ? const Icon(Icons.apps, color: infoBlue, size: 80) : ClipOval(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Image.memory(app.icon, fit: BoxFit.contain),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(app.name, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, fontWeight: FontWeight.bold)),
              Text(app.packageName, style: const TextStyle(color: infoBlue, fontFamily: 'monospace', fontSize: 12)),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  infoCircle('VERSION', '${app.versionCode}', 0.72),
                  infoCircle('YEAR', '${inst.year}', 0.55),
                  infoCircle(isL ? 'LOCKED' : 'OPEN', app.isSystemApp == true ? 'SYS' : 'USR', isL ? 0.9 : 0.35),
                ],
              ),
              const SizedBox(height: 18),
              Text('version: ${app.versionName}\ninstalled: ${inst.toString().substring(0, 16)}', textAlign: TextAlign.center, style: const TextStyle(color: infoBlue, fontFamily: 'monospace', height: 1.6)),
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
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> loadApps() async {
    try {
      allApps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true);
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
    if (lower == 'video cod' || lower == 'video' || lower == 'vc') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const VideoCodPage()));
      return;
    }
    if (lower == 'sign' || lower == 'ichara' || lower == 'loughat ichara') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const SignPage()));
      return;
    }
    if (text == '&&&') {
      final docs = await getApplicationDocumentsDirectory();
      await Directory('${docs.path}/hsisa_vault/.secrets').create(recursive: true);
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
      keySound();
      add('Ila sma3ti 4 dyal aswat ra khdam');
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
    for (final p in [['f ', 'play go '], ['s ', '9fal '], ['n ', 'note '], ['sw ', 'comment '], ['hd ', 'hder '], ['ln ', 'loun '], ['kf ', 'khat ']]) {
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
      addMany(['/pc PC, /k files, /f im open, /sawt test sawt', '/video cod VIDEO COD, /sign loughat ichara', '/s wp lock, /x code, /x wp info', '/md locked, /h unlock, /d flash, /sk silent', '/b battery, /a apps, /n note, /kt notes, /clip', '/sw code, /c copy, /hd AI, /ms clear, /kh exit']);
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
      setState(() => font = n == 'kbir' ? 16 : n == 'sghir' ? 10.5 : 12.5);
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
      } catch (e) {
      }
      add(on ? 'FLASH :: ON 🔦' : 'FLASH :: OFF');
      return;
    }
    if (lower == 'sakat') {
      var s = false;
      try {
        s = await home.invokeMethod<bool>('sakat') ?? false;
      } catch (e) {
      }
      add(s ? 'SILENT :: ON 🔇' : 'SILENT :: OFF 🔊');
      return;
    }
    if (lower == 'sys') {
      var level = -1;
      try {
        level = await Battery().batteryLevel;
      } catch (e) {
      }
      addMany(['BATTERY :: $level%', 'APPS :: ${allApps.length}']);
      return;
    }
    if (lower.startsWith('note ')) {
      try {
        await home.invokeMethod('noteAdd', { 'note': text.substring(5).trim() });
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
      } catch (e) {
      }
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
        await home.invokeMethod('setLocked', { 'packages': <String>[] });
      } catch (e) {
      }
      add('ALL APPS UNLOCKED 🔓');
      return;
    }
    if (lower.startsWith('hder ') || lower.startsWith('comment ')) {
      final isCode = lower.startsWith('comment ');
      setState(() => busy = true);
      add('HSISA AI :: thinking...');
      final o = await aiText(text.substring(text.indexOf(' ') + 1).trim(), system: isCode ? 'Reply with ONLY complete code.' : 'أنت Hsisa داخل terminal. جاوب بالدارجة إلا هضر معاك بالدارجة.', tokens: isCode ? 3000 : 500);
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
      } catch (e) {
      }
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

  Widget chip(String l, VoidCallback fn) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: InkWell(
        onTap: fn,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            border: Border.all(color: (pcMode ? Colors.white : purple).withOpacity(0.8)),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Text(l, style: const TextStyle(color: Colors.white, fontFamily: 'monospace')),
        ),
      ),
    );
  }

  Widget systemResult() {
    final q = input.trim().toLowerCase();
    const cmds = ['/pc', '/k', '/f ', '/s ', '/x', '/md', '/h', '/d', '/b', '/a', '/ch', '/sawt', '/video cod', '/sign'];
    final cs = q.startsWith('/') ? cmds.where((c) => c.startsWith(q)).toList() : (pcMode ? cmds : <String>[]);
    final sugg = (locked || q.isEmpty || q.startsWith('/') || pcMode) ? <dynamic>[] : allApps.where((a) => a.name.toLowerCase().contains(q)).take(8).toList();
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        children: [
          if (cs.isNotEmpty) for (final c in cs) chip(c.trim(), () {
            keySound();
            setState(() => input = c);
            updateLive();
          }) else if (sugg.isNotEmpty) for (final app in sugg) chip(app.name, () => launchApp(app)) else for (final h in cmdHistory.take(8)) chip(h, () {
            keySound();
            setState(() => input = h);
            updateLive();
          }),
        ],
      ),
    );
  }

  Widget vaultBtn(String l, VoidCallback fn) {
    return InkWell(
      onTap: fn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: purple.withOpacity(0.15),
          border: Border.all(color: purple),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Text(l, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12)),
      ),
    );
  }

  Future<String?> askText(String title, String hint) async {
    final ctrl = TextEditingController(text: hint);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        title: Text(title, style: TextStyle(color: purple, fontFamily: 'monospace')),
        content: TextField(controller: ctrl, autofocus: true, style: const TextStyle(color: Colors.white, fontFamily: 'monospace')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> addMedia(bool video) async {
    if (openFolder == null || vault == null) {
      return;
    }
    final picker = ImagePicker();
    final f = video ? await picker.pickVideo(source: ImageSource.gallery) : await picker.pickImage(source: ImageSource.gallery);
    if (f == null) {
      return;
    }
    await File(f.path).copy('${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.${f.path.split('.').last}');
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
    } catch (e) {
    }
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
        final dest = '${vault!.path}/.trash/${DateTime.now().millisecondsSinceEpoch}_${path.split('/').last}';
        if (isDir) {
          await Directory(path).rename(dest);
        } else {
          await File(path).rename(dest);
        }
      }
    } catch (e) {
    }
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
    } catch (e) {
      try {
        await Directory(path).rename('${vault!.path}/$name');
      } catch (e) {
      }
    }
    await loadVault();
  }

  void fileMenu(String path, bool isDir) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        title: Text(path.split('/').last, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 14)),
        actions: [
          if (openFolder == '.trash') TextButton(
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
            child: Text(openFolder == '.trash' ? 'مسح نهائي' : 'مسح', style: const TextStyle(color: Colors.redAccent)),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
        ],
      ),
    );
  }

  Widget filesScreen() {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(18, 48, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(openFolder == null || openFolder == '.secrets' ? 'hsisa/' : openFolder == '.trash' ? 'hsisa/trash/' : 'hsisa/$openFolder/', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              vaultBtn('+ dossier', () async {
                final n = await askText('Dossier jdid', '');
                if (n != null && n.isNotEmpty && vault != null) {
                  await Directory('${openFolder == '.secrets' ? '${vault!.path}/.secrets' : vault!.path}/$n').create(recursive: true);
                  await loadVault();
                }
              }),
              vaultBtn('بحث', () async {
                final n = await askText('بحث', '');
                setState(() => searchQuery = (n ?? '').toLowerCase());
                await loadVault();
              }),
              vaultBtn(sortMode == 0 ? 'ترتيب: سمية' : sortMode == 1 ? 'ترتيب: تاريخ' : 'ترتيب: حجم', () {
                setState(() => sortMode = (sortMode + 1) % 3);
                loadVault();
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
                    await File('${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt').writeAsString(n);
                    await loadVault();
                  }
                }),
              ],
            ],
          ),
          const SizedBox(height: 16),
          if (openFolder != null) InkWell(
            onTap: () {
              setState(() => openFolder = null);
              loadVault();
            },
            child: Text('.. رجوع', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 16)),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: openFolder == null ? ListView(
              children: [
                for (final f in folders) ListTile(
                  dense: true,
                  leading: Icon(Icons.folder, color: purple),
                  title: Text(f, style: const TextStyle(color: Colors.white, fontFamily: 'monospace')),
                  onTap: () {
                    setState(() => openFolder = f);
                    loadVault();
                  },
                  onLongPress: () => fileMenu('${vault!.path}/$f', true),
                ),
              ],
            ) : ListView(
              children: [
                for (final file in vaultFiles) ListTile(
                  dense: true,
                  leading: Icon(file.path.endsWith('.jpg') || file.path.endsWith('.png') ? Icons.image : file.path.endsWith('.mp4') ? Icons.movie : Icons.description, color: purple),
                  title: Text(file.path.split('/').last, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12)),
                  subtitle: Text('${(file.lengthSync() / 1024).toStringAsFixed(1)} KB', style: const TextStyle(color: Colors.white38, fontSize: 10)),
                  onLongPress: () => fileMenu(file.path, false),
                  onTap: () {
                    if (file.path.endsWith('.jpg') || file.path.endsWith('.png')) {
                      showDialog(
                        context: context,
                        builder: (ctx) => Dialog(
                          backgroundColor: Colors.black,
                          insetPadding: EdgeInsets.zero,
                          child: Stack(
                            children: [
                              Center(child: Image.file(file)),
                              Positioned(
                                top: 30,
                                right: 12,
                                child: Row(
                                  children: [
                                    IconButton(
                                      onPressed: () async {
                                        try {
                                          await Gal.putImage(file.path);
                                        } catch (e) {
                                        }
                                      },
                                      icon: const Icon(Icons.download, color: Colors.white),
                                    ),
                                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close, color: Colors.white)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    } else if (file.path.endsWith('.txt')) {
                      final txt = file.readAsStringSync();
                      showDialog(
                        context: context,
                        builder: (ctx) => Dialog(
                          backgroundColor: Colors.black,
                          insetPadding: const EdgeInsets.all(16),
                          child: Container(
                            color: Colors.black,
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: Text(file.path.split('/').last, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12))),
                                    IconButton(
                                      onPressed: () async {
                                        await Clipboard.setData(ClipboardData(text: txt));
                                        keySound();
                                      },
                                      icon: const Icon(Icons.copy, color: Colors.white),
                                    ),
                                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close, color: Colors.white)),
                                  ],
                                ),
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: SelectableText(txt, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12, height: 1.6)),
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
    return LayoutBuilder(
      builder: (c, box) {
        final count = max(10, (box.maxHeight / (size * 1.25)).ceil() + 2);
        final shown = src.length > count ? src.sublist(src.length - count) : src;
        return Container(
          color: Colors.black,
          alignment: Alignment.topLeft,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final l in shown) Text(
                  l.isEmpty ? ' ' : l,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: color, fontFamily: 'monospace', fontSize: size, height: 1.35),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget kbKey(String k, { int flex = 1, bool accent = false }) {
    final p = pressedKey == k;
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: GestureDetector(
          onTapDown: (_) => press(k),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            height: pcMode ? 56 : 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p ? Colors.white : (pcMode ? (accent ? Colors.white.withOpacity(0.18) : const Color(0xFF111111)) : (accent ? purple.withOpacity(0.35) : const Color(0xFF141B2D))),
              border: Border.all(color: p ? Colors.white : (pcMode ? Colors.white38 : purple.withOpacity(0.55)), width: p ? 1.6 : 1),
              borderRadius: BorderRadius.circular(pcMode ? 4 : 12),
              boxShadow: p ? [BoxShadow(color: Colors.white.withOpacity(0.55), blurRadius: 14)] : null,
            ),
            child: Text(k == 'SPACE' ? '' : (shift && kbMode == 0 && k.length == 1 ? k.toUpperCase() : k), style: TextStyle(color: p ? Colors.black : Colors.white, fontFamily: 'monospace', fontSize: pcMode ? 14 : 16, fontWeight: FontWeight.bold)),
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
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [for (final k in rows[0]) kbKey(k)]),
          Row(
            children: [
              const SizedBox(width: 14),
              for (final k in rows[1]) kbKey(k),
              const SizedBox(width: 14),
            ],
          ),
          Row(
            children: [
              kbKey(kbMode == 0 ? '⇧' : kbMode == 1 ? '#+=' : '123', flex: 15, accent: true),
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
    const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
    const days = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(center: Alignment(0, -0.35), radius: 1.2, colors: [Color(0xFF1B0B3D), Color(0xFF04122B), Colors.black]),
      ),
      child: Stack(
        children: [
          Center(child: Opacity(opacity: 0.42, child: movingMap(330))),
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 28),
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 32),
              decoration: BoxDecoration(color: Colors.black.withOpacity(0.38), border: Border.all(color: purple.withOpacity(0.45)), borderRadius: BorderRadius.circular(32)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 58, fontWeight: FontWeight.bold, letterSpacing: 3)),
                  Text('${days[now.weekday - 1]} ${now.day} ${months[now.month - 1]}', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14, letterSpacing: 3)),
                  const SizedBox(height: 34),
                  Text(lockMsg, textAlign: TextAlign.center, style: TextStyle(color: lockMsg.startsWith('ACCESS DENIED') ? Colors.redAccent : purple, fontFamily: 'monospace', fontSize: 13, letterSpacing: 2)),
                  const SizedBox(height: 18),
                  Text(input.isEmpty ? '· · · · · · ·' : '•' * input.length, style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 6)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget clockCircle(double s) {
    const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(size: Size(s, s), painter: ClockPainter(now, purple)),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(days[now.weekday - 1], style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 11, letterSpacing: 2)),
              Text('${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 26, fontWeight: FontWeight.bold)),
              Text('${now.second.toString().padLeft(2, '0')}  ${now.day}', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }

  Widget welcome() {
    final h = now.hour;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 14, 14, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: purple.withOpacity(0.10), border: Border.all(color: purple.withOpacity(0.35)), borderRadius: BorderRadius.circular(28)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [clockCircle(158), movingMap(158)]),
          const SizedBox(height: 12),
          Text(h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 18)),
          Text('HSISA', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: 6)),
        ],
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
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 18, crossAxisSpacing: 12),
        itemCount: allApps.length,
        itemBuilder: (c, i) {
          final app = allApps[i];
          return InkWell(
            onTap: () => launchApp(app),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                app.icon == null ? const Icon(Icons.apps, color: Colors.white, size: 40) : Image.memory(app.icon, width: 42, height: 42),
                Text(app.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10)),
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
      padding: const EdgeInsets.all(16),
      children: [
        for (final l in lines) Text(l.isEmpty ? ' ' : l, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12, height: 1.5)),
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
        decoration: BoxDecoration(color: const Color(0xFF070B16).withOpacity(0.97), border: Border.all(color: Colors.white54)),
        child: Column(
          children: [
            GestureDetector(
              onPanUpdate: (d) {
                if (!pcMax) {
                  setState(() => pcOffset += d.delta);
                }
              },
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white38))),
                child: Row(
                  children: [
                    Text(pcWin, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                    const Spacer(),
                    IconButton(onPressed: () => setState(() => pcMin = true), icon: const Icon(Icons.remove, color: Colors.white, size: 19)),
                    IconButton(onPressed: () => setState(() => pcMax = !pcMax), icon: Icon(pcMax ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white, size: 19)),
                    IconButton(
                      onPressed: () => setState(() {
                        pcWin = '';
                        if (openFolder == '.secrets') {
                          openFolder = null;
                        }
                      }),
                      icon: const Icon(Icons.close, color: Colors.white, size: 19),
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

  Widget edexText(String t, { double size = 9, Color color = Colors.white70, bool bold = false }) {
    return Text(t, maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(color: color, fontFamily: 'monospace', fontSize: size, fontWeight: bold ? FontWeight.bold : FontWeight.normal, height: 1.5));
  }

  Widget statBar(String label, double value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          edexText('$label ${(value * 100).round()}%', size: 8),
          const SizedBox(height: 4),
          Container(
            height: 5,
            decoration: BoxDecoration(border: Border.all(color: Colors.white38)),
            child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: value.clamp(0.05, 1.0), child: Container(color: Colors.white)),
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
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border.all(color: Colors.white38), color: Colors.white.withOpacity(0.04)),
        child: Column(
          children: [
            Icon(icon, color: Colors.white, size: 19),
            edexText(label, size: 8, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget fileIcon(IconData icon, String label, VoidCallback fn) {
    return InkWell(
      onTap: () {
        keySound();
        fn();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 42,
            decoration: BoxDecoration(border: Border.all(color: Colors.white54), color: Colors.white.withOpacity(0.07)),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 8)),
        ],
      ),
    );
  }

  Widget codeBox({ bool big = false }) {
    if (!codeBoxOn || codeStart == null) {
      return const SizedBox.shrink();
    }
    bigCode ??= List.generate(3000, (i) {
      final sp = ' ' * (i % 24);
      const t = ["import 'dart:async';", "class HsisaApp extends StatefulWidget{", "void main(){runApp(const HsisaApp());}", "bool checkPw(String t)=>t=='himm';", "void keySound()=>playRate(1.35,0.9);", "Future<void> startReveal()async{pcMode=true;}", "Widget pcScreen(){return Scaffold();}", "if(pcStage>=2)keyboard();", "ghost@hsisa:~\$ access granted", "system online :: secure channel"];
      return '${(i + 1).toString().padLeft(4)}  $sp${t[i % t.length]}';
    }).join('\n');
    return AnimatedBuilder(
      animation: globeAnim,
      builder: (c, _) {
        final code = bigCode!;
        final elapsed = DateTime.now().difference(codeStart!).inMilliseconds;
        final chars = ((elapsed ~/ 28) % (code.length + 300)).clamp(0, code.length);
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
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withOpacity(0.96), border: Border.all(color: Colors.white54)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              edexText(big ? 'CODE :: rja3 bach tsaghar' : 'CODE', size: 8, color: Colors.white, bold: true),
              const SizedBox(height: 6),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text('$shown▌', softWrap: false, overflow: TextOverflow.clip, textDirection: TextDirection.ltr, style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: big ? 11 : 6.5, height: 1.4)),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget pcScreen() {
    final hour = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final sec = now.second.toString().padLeft(2, '0');
    final cpu = 0.35 + 0.3 * sin(now.second / 9).abs();
    final ram = 0.45 + 0.2 * cos(now.second / 13).abs();
    final net = 0.25 + 0.55 * sin(now.second / 5).abs();
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                AnimatedOpacity(
                  opacity: pcStage >= 3 ? 1 : 0,
                  duration: const Duration(milliseconds: 450),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white38))),
                    child: Row(
                      children: [
                        edexText('$hour:$min:$sec', size: 12, color: Colors.white, bold: true),
                        const SizedBox(width: 16),
                        edexText('HSISA-UI', size: 11, color: Colors.white, bold: true),
                        const Spacer(),
                        const Icon(Icons.wifi, color: Colors.white, size: 15),
                        const SizedBox(width: 12),
                        const Icon(Icons.battery_full, color: Colors.white, size: 17),
                        edexText('${now.day}/${now.month}', size: 10, color: Colors.white),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  flex: 6,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedOpacity(
                        opacity: pcStage >= 4 ? 1 : 0,
                        duration: const Duration(milliseconds: 500),
                        child: Container(
                          width: 76,
                          padding: const EdgeInsets.all(10),
                          decoration: const BoxDecoration(border: Border(right: BorderSide(color: Colors.white24))),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                edexText('SYSTEM', size: 9, color: Colors.white, bold: true),
                                const SizedBox(height: 12),
                                statBar('CPU', cpu),
                                statBar('RAM', ram),
                                statBar('NET', net),
                                edexText('APPS ${allApps.length}', size: 8),
                                edexText('USER hsisa', size: 8),
                                edexText('SEC armed', size: 8),
                                const SizedBox(height: 14),
                                edexBtn('MATRIX', Icons.code, () {
                                  setState(() => pcMode = false);
                                  toggleX();
                                }),
                                edexBtn('FLASH', Icons.flashlight_on, () => runCommand('d')),
                                edexBtn('LOCK', Icons.lock, () => runCommand('kh')),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.all(10),
                          decoration: BoxDecoration(border: Border.all(color: Colors.white54), color: Colors.black),
                          child: Stack(
                            children: [
                              Column(
                                children: [
                                  Container(
                                    height: 30,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white38))),
                                    child: Row(
                                      children: [
                                        edexText('TERMINAL', size: 10, color: Colors.white, bold: true),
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
                                        padding: const EdgeInsets.all(12),
                                        itemCount: lines.length,
                                        itemBuilder: (c, i) {
                                          final l = lines[i];
                                          return Text(l.isEmpty ? ' ' : l, textDirection: TextDirection.ltr, style: TextStyle(color: l.startsWith('ghost@') ? Colors.white : Colors.white70, fontFamily: 'monospace', fontSize: 10.5, height: 1.5));
                                        },
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: Colors.white38))),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text('ghost@hsisa:~\$ $input▌', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                                ],
                              ),
                              Positioned(top: 38, right: 12, child: codeBox()),
                            ],
                          ),
                        ),
                      ),
                      AnimatedOpacity(
                        opacity: pcStage >= 4 ? 1 : 0,
                        duration: const Duration(milliseconds: 500),
                        child: Container(
                          width: 76,
                          padding: const EdgeInsets.all(10),
                          decoration: const BoxDecoration(border: Border(left: BorderSide(color: Colors.white24))),
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                edexText('WORLD', size: 9, color: Colors.white, bold: true),
                                greyMap(56),
                                edexText('$hour:$min', size: 12, color: Colors.white, bold: true),
                                const SizedBox(height: 12),
                                statBar('NET', net),
                                statBar('AI', 0.72),
                                edexText('online', size: 8),
                                const SizedBox(height: 14),
                                edexBtn('GHOST', Icons.terminal, () => setState(() => pcMode = false)),
                                edexBtn('SILENT', Icons.volume_off, () => runCommand('sk')),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                systemResult(),
                Expanded(
                  flex: 4,
                  child: AnimatedSlide(
                    offset: pcStage >= 2 ? Offset.zero : const Offset(0, 0.65),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: pcStage >= 2 ? 1 : 0,
                      duration: const Duration(milliseconds: 450),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            width: 140,
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Colors.white38), right: BorderSide(color: Colors.white24))),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                edexText('FILES', size: 10, color: Colors.white, bold: true),
                                const SizedBox(height: 12),
                                Expanded(
                                  child: GridView.count(
                                    crossAxisCount: 2,
                                    mainAxisSpacing: 14,
                                    crossAxisSpacing: 10,
                                    children: [
                                      fileIcon(Icons.apps, 'APPS', () => openPcWin('Apps')),
                                      fileIcon(Icons.folder_open, 'hsisa/', () {
                                        setState(() => openFolder = null);
                                        openPcWin('Files');
                                        loadVault();
                                      }),
                                      for (final f in folders.take(8)) fileIcon(Icons.folder, f, () {
                                        setState(() => openFolder = f);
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
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Container(
                              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Colors.white38))),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                                    child: Row(
                                      children: [
                                        edexText('KEYBOARD', size: 10, color: Colors.white, bold: true),
                                        const Spacer(),
                                        edexText('EN', size: 9),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: SingleChildScrollView(
                                      child: Row(
                                        children: [
                                          Expanded(child: keyboard()),
                                          SizedBox(
                                            width: 50,
                                            height: 230,
                                            child: InkWell(
                                              onTap: submit,
                                              child: Container(
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(border: Border.all(color: Colors.white54), color: Colors.white.withOpacity(0.10)),
                                                child: const Text('⏎', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (pcWin.isNotEmpty && pcMin) Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => setState(() => pcMin = false), child: Text(pcWin, style: const TextStyle(color: Colors.white, fontFamily: 'monospace'))),
                ),
              ],
            ),
            if (pcStage < 2) Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),
                decoration: BoxDecoration(color: Colors.black, border: Border.all(color: Colors.white, width: 1.5)),
                child: Text(pcStage == 0 ? 'HSISA-UI' : 'Welcome back, hsisa', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: 2)),
              ),
            ),
            if (codeBoxOn && codeBoxBig) Positioned.fill(
              child: Padding(padding: const EdgeInsets.all(12), child: codeBox(big: true)),
            ),
            if (pcWin.isNotEmpty && !pcMin) pcWindow(),
          ],
        ),
      ),
    );
  }

  Widget introScreen() {
    if (introPhase == 3) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1100),
        builder: (c, t, _) => Container(color: Colors.black, child: CustomPaint(size: Size.infinite, painter: ShatterPainter(t))),
      );
    }
    if (introPhase == 2) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                decoration: BoxDecoration(border: Border.all(color: Colors.white)),
                child: Text(wGrey, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 22, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 16),
              Text(wGreen, style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 17)),
            ],
          ),
        ),
      );
    }
    return AnimatedBuilder(
      animation: globeAnim,
      builder: (c, _) => RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: MatrixPainter(globeAnim.value))),
    );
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
            if (xKeyboard) ...[
              Container(
                width: double.infinity,
                color: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('ghost@hsisa:~\$ $input▌', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15)),
              ),
              Row(
                children: [
                  Expanded(child: keyboard()),
                  SizedBox(
                    width: 68,
                    height: 222,
                    child: InkWell(
                      onTap: submit,
                      child: Container(alignment: Alignment.center, color: purple.withOpacity(0.25), child: Text('⏎', style: TextStyle(color: purple, fontSize: 26))),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    } else {
      page = Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            Expanded(
              child: showIntro ? introScreen() : locked ? lockScreen() : filesMode ? filesScreen() : Column(
                children: [
                  if (!launchMode) welcome(),
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: ListView.builder(
                        controller: scroll,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: lines.length,
                        itemBuilder: (c, i) {
                          final l = lines[i];
                          return Text(l.isEmpty ? ' ' : l, textDirection: TextDirection.ltr, style: TextStyle(color: l.contains('ERROR') || l.contains('not found') ? Colors.redAccent : l.startsWith('ghost@') ? purple : Colors.white, fontFamily: 'monospace', fontSize: font, height: 1.5));
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!showIntro && !locked && !filesMode) systemResult(),
            if (!showIntro) Container(
              width: double.infinity,
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(color: Colors.black, border: Border.all(color: purple.withOpacity(0.45)), borderRadius: BorderRadius.circular(18)),
              child: Text(locked ? '' : 'ghost@hsisa:~\$ $input▌', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15, fontWeight: FontWeight.bold)),
            ),
            if (!showIntro) Row(
              children: [
                Expanded(child: keyboard()),
                SizedBox(
                  width: 68,
                  height: 222,
                  child: InkWell(
                    onTap: submit,
                    child: Container(alignment: Alignment.center, color: purple.withOpacity(0.35), child: Text('⏎', style: TextStyle(color: purple, fontSize: 28, fontWeight: FontWeight.bold))),
                  ),
                ),
              ],
            ),
            if (locked) const SizedBox(height: 42),
          ],
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          onBack();
        }
      },
      child: page,
    );
  }
}

// ================= PAINTERS =================

const continents = <List<List<double>>>[
  [[-168, 66], [-140, 70], [-125, 71], [-110, 68], [-95, 69], [-85, 66], [-80, 62], [-78, 58], [-65, 50], [-60, 46], [-70, 42], [-74, 39], [-76, 35], [-80, 32], [-81, 26], [-84, 30], [-89, 29], [-94, 29], [-97, 26], [-97, 22], [-94, 18], [-90, 21], [-87, 21], [-83, 9], [-79, 9], [-83, 15], [-90, 14], [-97, 16], [-102, 20], [-105, 23], [-110, 24], [-114, 30], [-117, 33], [-122, 37], [-124, 46], [-130, 54], [-145, 60], [-158, 58], [-165, 60]],
  [[-79, 9], [-72, 12], [-64, 10], [-52, 5], [-44, -3], [-35, -8], [-39, -15], [-40, -22], [-48, -26], [-52, -33], [-58, -39], [-65, -41], [-65, -45], [-68, -50], [-68, -54], [-71, -54], [-74, -50], [-73, -44], [-73, -37], [-71, -30], [-70, -20], [-70, -18], [-75, -15], [-77, -12], [-80, -5], [-80, 1], [-77, 4]],
  [[-17, 15], [-16, 21], [-13, 28], [-9, 31], [-6, 35], [3, 37], [10, 37], [11, 34], [20, 32], [25, 32], [30, 31], [32, 31], [34, 28], [35, 24], [37, 22], [39, 20], [41, 16], [43, 12], [48, 11], [51, 12], [48, 5], [42, -2], [40, -8], [40, -15], [36, -20], [33, -26], [28, -33], [20, -35], [17, -32], [15, -27], [12, -18], [13, -12], [9, -1], [9, 4], [4, 6], [-2, 5], [-8, 4], [-13, 8]],
  [[-9, 43], [-9, 37], [-2, 37], [0, 39], [3, 42], [7, 44], [10, 44], [12, 42], [15, 40], [16, 38], [18, 40], [19, 42], [23, 36], [24, 38], [23, 40], [26, 41], [28, 41], [30, 46], [28, 45], [32, 46], [38, 47], [40, 50], [48, 52], [55, 51], [60, 55], [68, 55], [75, 50], [85, 50], [95, 50], [105, 52], [115, 53], [122, 53], [130, 48], [135, 45], [140, 40], [142, 35], [129, 33], [122, 31], [120, 25], [108, 15], [105, 8], [103, 2], [100, 7], [98, 16], [92, 21], [89, 22], [80, 13], [77, 8], [72, 20], [66, 25], [57, 27], [52, 29], [50, 24], [55, 24], [59, 22], [55, 17], [45, 12], [43, 12], [39, 20], [35, 28], [36, 36], [30, 36], [27, 37], [22, 37], [19, 42], [12, 44], [3, 43], [-2, 44], [-2, 48], [-5, 48], [-2, 50], [0, 51], [5, 53], [8, 54], [8, 57], [5, 58], [5, 60], [10, 65], [18, 69], [25, 71], [35, 68], [45, 68], [60, 69], [75, 72], [90, 75], [105, 77], [120, 73], [135, 72], [150, 70], [165, 69], [178, 66], [170, 60], [160, 55], [150, 50], [142, 45]],
  [[113, -22], [114, -28], [115, -34], [118, -35], [124, -33], [130, -32], [134, -33], [136, -35], [138, -35], [140, -38], [145, -38], [150, -37], [153, -32], [153, -27], [151, -24], [149, -20], [146, -19], [143, -15], [142, -11], [142, -14], [141, -17], [136, -15], [136, -12], [132, -11], [130, -12], [126, -14], [122, -17], [118, -20]],
];

class MatrixPainter extends CustomPainter {
  final double t;
  MatrixPainter(this.t);
  static final cache = <String, TextPainter>{};

  static TextPainter painterFor(String ch, int level, double size) {
    if (cache.length > 400) {
      cache.clear();
    }
    return cache.putIfAbsent('$ch|$level|${size.round()}', () => TextPainter(
      text: TextSpan(text: ch, style: TextStyle(color: level == 3 ? Colors.white : level == 2 ? const Color(0xFF9DFFB0) : level == 1 ? const Color(0xFF00CC33) : const Color(0xFF005C17), fontFamily: 'monospace', fontSize: size, fontWeight: FontWeight.bold)),
      textDirection: TextDirection.ltr,
    )..layout());
  }

  static String bitAt(int x, int y, int frame) {
    var h = (x * 73856093) ^ (y * 19349663) ^ (frame * 83492791);
    h = h ^ (h >> 13);
    h = h * 1274126177;
    h = h ^ (h >> 16);
    return h.isEven ? '0' : '1';
  }

  static bool insideSkull(double x, double y) {
    final cranium = (x * x) / (0.80 * 0.80) + ((y + 0.20) * (y + 0.20)) / (0.74 * 0.74) <= 1;
    final jaw = (x * x) / (0.50 * 0.50) + ((y - 0.48) * (y - 0.48)) / (0.44 * 0.44) <= 1;
    if (!cranium && !jaw) {
      return false;
    }
    if (((x + 0.35) * (x + 0.35) + (y - 0.08) * (y - 0.08)) < 0.21 * 0.21) {
      return false;
    }
    if (((x - 0.35) * (x - 0.35) + (y - 0.08) * (y - 0.08)) < 0.21 * 0.21) {
      return false;
    }
    final noseY = (y - 0.30) / 0.24;
    if (y > 0.30 && y < 0.54 && x.abs() < 0.035 + 0.075 * noseY) {
      return false;
    }
    if (((x + 0.78) * (x + 0.78) + (y - 0.46) * (y - 0.46)) < 0.30 * 0.30) {
      return false;
    }
    if (((x - 0.78) * (x - 0.78) + (y - 0.46) * (y - 0.46)) < 0.30 * 0.30) {
      return false;
    }
    return true;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..shader = RadialGradient(center: Alignment.center, radius: 1.1, colors: [const Color(0xFF063B1C), const Color(0xFF021A0C), Colors.black]).createShader(Offset.zero & size));
    const cell = 14.0;
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    final frame = (t * 180).floor();
    for (var col = 0; col < cols; col++) {
      for (var stream = 0; stream < 2; stream++) {
        if (stream == 1 && col % 2 == 1) {
          continue;
        }
        final speed = 2 + ((col + stream * 3) * 7) % 4;
        final head = ((frame * speed ~/ 3) + (col * 37) + (stream * rows ~/ 2)) % (rows + 24) - 12;
        for (var trail = 0; trail < 20; trail++) {
          final row = head - trail;
          if (row < 0 || row >= rows) {
            continue;
          }
          painterFor(bitAt(col + stream * 100, row, frame ~/ 2), trail == 0 ? 3 : trail < 4 ? 1 : 0, 10).paint(canvas, Offset(col * cell, row * cell));
        }
      }
    }
    final skullW = min(size.width * 0.80, size.height * 0.52);
    final skullH = skullW * 1.12;
    final startX = (size.width - skullW) / 2;
    final startY = (size.height - skullH) / 2;
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), skullW * 0.58, Paint()..color = const Color(0xFF00FF41).withOpacity(0.10)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 42));
    const step = 9.0;
    final nx = (skullW / step).ceil();
    final ny = (skullH / step).ceil();
    for (var gy = 0; gy < ny; gy++) {
      for (var gx = 0; gx < nx; gx++) {
        final x = (gx / nx) * 2 - 1;
        final y = (gy / ny) * 2 - 1;
        if (!insideSkull(x, y)) {
          continue;
        }
        painterFor(bitAt(gx, gy, frame ~/ 5), ((gx * 3 + gy + frame ~/ 6) % 17 == 0) ? 3 : 2, 7).paint(canvas, Offset(startX + gx * step, startY + gy * step));
      }
    }
  }

  @override
  bool shouldRepaint(MatrixPainter o) {
    return o.t != t;
  }
}

class ClockPainter extends CustomPainter {
  final DateTime now;
  final Color color;
  ClockPainter(this.now, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.5);
    for (var i = 0; i < 60; i++) {
      final a = i * pi / 30;
      final big = i % 5 == 0;
      canvas.drawLine(c + Offset(cos(a) * r * (big ? 0.84 : 0.9), sin(a) * r * (big ? 0.84 : 0.9)), c + Offset(cos(a) * r * 0.97, sin(a) * r * 0.97), Paint()..color = big ? Colors.white : color..strokeWidth = big ? 2 : 1);
    }
    final sec = now.second / 60 * 2 * pi - pi / 2;
    canvas.drawLine(c, c + Offset(cos(sec) * r * 0.72, sin(sec) * r * 0.72), Paint()..color = color..strokeWidth = 2);
    canvas.drawCircle(c, 3, Paint()..color = color);
  }
  @override
  bool shouldRepaint(ClockPainter o) {
    return o.now != now;
  }
}

class RadarPainter extends CustomPainter {
  final double t;
  RadarPainter(this.t);
  static const cities = [[-7.6, 33.6], [2.3, 48.8], [0.0, 51.5], [-74.0, 40.7], [-118.2, 34.0], [-87.6, 41.8], [-46.6, -23.5], [-58.4, -34.6], [3.4, 6.5], [31.2, 30.0], [28.0, -26.2], [55.3, 25.2], [72.8, 19.0], [77.2, 28.6], [103.8, 1.3], [116.4, 39.9], [139.7, 35.7], [151.2, -33.8], [37.6, 55.7], [-99.1, 19.4], [18.4, -33.9], [67.0, 24.8]];
  static const links = [[0, 1], [0, 9], [1, 2], [1, 18], [2, 3], [3, 4], [3, 5], [3, 19], [4, 16], [5, 6], [6, 7], [0, 8], [8, 20], [9, 11], [11, 12], [12, 13], [13, 14], [14, 15], [15, 16], [14, 17], [1, 9], [9, 10], [10, 20], [11, 21], [21, 12], [0, 3], [1, 11], [16, 17]];
  static bool inside(double lon, double lat, List<List<double>> poly) {
    var result = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i][0];
      final yi = poly[i][1];
      final xj = poly[j][0];
      final yj = poly[j][1];
      if (((yi > lat) != (yj > lat)) && (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi)) {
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
    const blue = Color(0xFF38BDF8);
    const gold = Color(0xFFFFC46B);
    canvas.drawCircle(c, r * 1.05, Paint()..color = blue.withOpacity(0.28)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16));
    canvas.drawCircle(c, r, Paint()..shader = RadialGradient(center: const Alignment(-0.45, -0.55), radius: 1.2, colors: [const Color(0xFF0B3D91), const Color(0xFF062A5E), const Color(0xFF020B1F)]).createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    final lon0 = t * 360;
    double diff(double lon) {
      var d = (lon - lon0) % 360;
      if (d > 180) {
        d -= 360;
      }
      if (d < -180) {
        d += 360;
      }
      return d;
    }
    Offset proj(double lon, double lat) {
      final d = diff(lon);
      return Offset(c.dx + sin(d * pi / 180) * cos(lat * pi / 180) * r, c.dy - sin(lat * pi / 180) * r);
    }
    bool vis(double lon) {
      return diff(lon).abs() < 88;
    }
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
      canvas.drawPath(path, Paint()..color = const Color(0xFF0A1E3A).withOpacity(0.85)..style = PaintingStyle.fill);
      canvas.drawPath(path, Paint()..color = gold.withOpacity(0.8)..style = PaintingStyle.stroke..strokeWidth = 1.1);
    }
    for (final p in lights) {
      if (!vis(p[0])) {
        continue;
      }
      canvas.drawCircle(proj(p[0], p[1]), 0.7 + p[2] * 1.3, Paint()..color = gold.withOpacity(0.9));
    }
    for (final link in links) {
      final a = cities[link[0]];
      final b = cities[link[1]];
      if (!vis(a[0]) || !vis(b[0])) {
        continue;
      }
      if ((a[0] - b[0]).abs() > 170) {
        continue;
      }
      final pa = proj(a[0], a[1]);
      final pb = proj(b[0], b[1]);
      final mid = Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2);
      final ctrl = c + (mid - c) * 1.22;
      canvas.drawPath(Path()..moveTo(pa.dx, pa.dy)..quadraticBezierTo(ctrl.dx, ctrl.dy, pb.dx, pb.dy), Paint()..color = blue.withOpacity(0.55)..style = PaintingStyle.stroke..strokeWidth = 0.9);
    }
    for (final city in cities) {
      if (!vis(city[0])) {
        continue;
      }
      canvas.drawCircle(proj(city[0], city[1]), 1.8, Paint()..color = Colors.white);
    }
    canvas.restore();
    canvas.drawCircle(c, r, Paint()..color = blue.withOpacity(0.9)..style = PaintingStyle.stroke..strokeWidth = 1.6);
  }
  @override
  bool shouldRepaint(RadarPainter o) {
    return o.t != t;
  }
}

class ArcPainter extends CustomPainter {
  final double part;
  ArcPainter(this.part);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8);
    canvas.drawArc(rect, 0, 2 * pi, false, Paint()..color = const Color(0xFF29B6F6).withOpacity(0.2)..style = PaintingStyle.stroke..strokeWidth = 5);
    canvas.drawArc(rect, -pi / 2, 2 * pi * part, false, Paint()..color = const Color(0xFF29B6F6)..style = PaintingStyle.stroke..strokeWidth = 5..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(ArcPainter o) {
    return o.part != part;
  }
}

class ShatterPainter extends CustomPainter {
  final double t;
  ShatterPainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    final c = Offset(size.width / 2, size.height / 2);
    final maxR = sqrt(size.width * size.width + size.height * size.height) / 2;
    final crack = min(1.0, t * 2.6);
    final fall = max(0.0, (t - 0.32) / 0.68);
    if (t < 0.12) {
      canvas.drawCircle(c, maxR * t * 2.2, Paint()..color = Colors.white.withOpacity((0.12 - t) * 4)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
    }
    final rnd = Random(42);
    final angles = <double>[];
    var a = 0.0;
    while (a < 2 * pi) {
      angles.add(a);
      a += 0.14 + rnd.nextDouble() * 0.24;
    }
    final rings = [0.10, 0.20, 0.34, 0.52, 0.74, 1.0];
    Offset pt(double ang, double r, double j) {
      return c + Offset(cos(ang) * r * maxR * (1 + j), sin(ang) * r * maxR * (1 + j));
    }
    for (var ri = 0; ri < rings.length - 1; ri++) {
      for (var i = 0; i < angles.length; i++) {
        final a1 = angles[i];
        final a2 = angles[(i + 1) % angles.length] + (i == angles.length - 1 ? 2 * pi : 0);
        final mid = (a1 + a2) / 2;
        final jitter = (rnd.nextDouble() - 0.5) * 0.10;
        final delay = ri * 0.10 + rnd.nextDouble() * 0.12;
        final local = ((fall - delay) / (1 - delay)).clamp(0.0, 1.0);
        final drop = local * local * (180 + rnd.nextDouble() * 420);
        final out = local * (14 + rnd.nextDouble() * 70);
        final center = pt(mid, (rings[ri] + rings[ri + 1]) / 2, jitter) + Offset(cos(mid) * out, sin(mid) * out + drop);
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(local * (rnd.nextDouble() - 0.5) * 1.7);
        final p1 = pt(a1, rings[ri], jitter) - pt(mid, (rings[ri] + rings[ri + 1]) / 2, jitter);
        final p2 = pt(a2, rings[ri], jitter) - pt(mid, (rings[ri] + rings[ri + 1]) / 2, jitter);
        final p3 = pt(a2, rings[ri + 1], jitter) - pt(mid, (rings[ri] + rings[ri + 1]) / 2, jitter);
        final p4 = pt(a1, rings[ri + 1], jitter) - pt(mid, (rings[ri] + rings[ri + 1]) / 2, jitter);
        final path = Path()..moveTo(p1.dx, p1.dy)..lineTo(p2.dx, p2.dy)..lineTo(p3.dx, p3.dy)..lineTo(p4.dx, p4.dy)..close();
        final shade = 0.05 + rnd.nextDouble() * 0.16;
        canvas.drawPath(path, Paint()..color = const Color(0xFFBFE9FF).withOpacity(shade * (1 - local * 0.55)));
        canvas.drawPath(path, Paint()..color = Colors.white.withOpacity(0.75 * (1 - local * 0.6))..style = PaintingStyle.stroke..strokeWidth = 1.0);
        canvas.restore();
      }
    }
    for (var i = 0; i < angles.length; i++) {
      var ang = angles[i];
      var p = c;
      final path = Path()..moveTo(p.dx, p.dy);
      for (var s = 1; s <= 9; s++) {
        ang += (rnd.nextDouble() - 0.5) * 0.10;
        final r = maxR * s / 9 * crack;
        p = c + Offset(cos(ang) * r, sin(ang) * r);
        path.lineTo(p.dx, p.dy);
        if (s % 3 == 0) {
          final ba = ang + (rnd.nextBool() ? 0.45 : -0.45);
          final bp = p + Offset(cos(ba) * maxR * 0.10 * crack, sin(ba) * maxR * 0.10 * crack);
          canvas.drawLine(p, bp, Paint()..color = Colors.white.withOpacity(0.45 * (1 - fall))..strokeWidth = 0.7);
        }
      }
      canvas.drawPath(path, Paint()..color = Colors.white.withOpacity(0.85 * (1 - fall * 0.7))..style = PaintingStyle.stroke..strokeWidth = 1.1);
    }
    for (final ring in rings.skip(1)) {
      final path = Path();
      for (var i = 0; i <= angles.length; i++) {
        final ang = angles[i % angles.length] + (i == angles.length ? 2 * pi : 0);
        final p = pt(ang, ring * crack, (rnd.nextDouble() - 0.5) * 0.08);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, Paint()..color = Colors.white.withOpacity(0.55 * (1 - fall * 0.7))..style = PaintingStyle.stroke..strokeWidth = 0.9);
    }
    for (var i = 0; i < 46; i++) {
      final ang = rnd.nextDouble() * 2 * pi;
      final r0 = rnd.nextDouble() * maxR * 0.55;
      final p = c + Offset(cos(ang) * (r0 + fall * 90), sin(ang) * (r0 + fall * 90) + fall * fall * (220 + rnd.nextDouble() * 380));
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(fall * 6 * rnd.nextDouble());
      final s = 2 + rnd.nextDouble() * 7;
      canvas.drawPath(Path()..moveTo(0, -s)..lineTo(s, s)..lineTo(-s, s * 0.6)..close(), Paint()..color = Colors.white.withOpacity(0.65 * (1 - fall * 0.5)));
      canvas.restore();
    }
```dart
    canvas.drawCircle(c, 7 * (1 - t) + 1, Paint()..color = Colors.white.withOpacity(1 - t)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
  }

  @override
  bool shouldRepaint(ShatterPainter o) {
    return o.t != t;
  }
}

// ================= VIDEO COD WASE3 =================

class VideoCodPage extends StatefulWidget {
  const VideoCodPage({ super.key });
  @override
  State<VideoCodPage> createState() => _VideoCodState();
}

class _VideoCodState extends State<VideoCodPage> with SingleTickerProviderStateMixin {
  int tab = 0;
  String shape = 'heart';
  Color myColor = const Color(0xFFF472B6);
  double speed = 1.0;
  double fontSize = 12;
  bool playing = true;
  String desc = 'قلب وردي كيضوي، مكتوب بـ I love you بزاف ديال اللغات';
  String codeText = 'I love you\nJe t\'aime\nTe amo\nIch liebe dich\nTi amo\nTe quiero\nEu te amo\nSeni seviyorum\nAishiteru\nWo ai ni\nHsisa';
  late AnimationController anim;
  final GlobalKey previewKey = GlobalKey();

  final List<Map<String, dynamic>> shapes = [
    { 'n': 'heart', 'l': '❤️ قلب' },
    { 'n': 'star', 'l': '⭐ نجمة' },
    { 'n': 'circle', 'l': '⭕ دائرة' },
    { 'n': 'hsisa', 'l': 'HSISA' },
  ];

  final List<Color> colors = [
    const Color(0xFFF472B6),
    const Color(0xFF38BDF8),
    const Color(0xFF22C55E),
    const Color(0xFFFACC15),
    const Color(0xFFA855F7),
    Colors.white,
  ];

  @override
  void initState() {
    super.initState();
    anim = AnimationController(vsync: this, duration: const Duration(seconds: 8))..repeat();
  }

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  Future<void> askAi() async {
    setState(() {
      codeText = 'Hsisa كيفكر...';
    });
    final o = await aiText('بغيت فيديو على شكل $shape: $desc. رجع ليا غير 10 سطور قصار، كل سطر كلمة ولا جملتين قصار بزاف، بلا شرح.', system: 'Reply with ONLY short lines.', tokens: 600);
    if (mounted) {
      setState(() {
        codeText = (o == null || o.isEmpty) ? 'I love you\nHsisa' : o;
      });
    }
  }

  Future<void> saveShot() async {
    try {
      final ro = previewKey.currentContext?.findRenderObject();
      final b = await (ro as dynamic)?.toImage(pixelRatio: 2);
      if (b == null) {
        return;
      }
      final d = await b.toByteData(format: ui.ImageByteFormat.png);
      if (d == null) {
        return;
      }
      await Gal.putImageBytes(d.buffer.asUint8List(), name: 'videocod_${DateTime.now().millisecondsSinceEpoch}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تسجلات ف Gallery ✅')));
      }
    } catch (e) {
    }
  }

  @override
  Widget build(BuildContext c) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('VIDEO COD', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            onPressed: () => setState(() => playing = !playing),
            icon: Icon(playing ? Icons.pause : Icons.play_arrow),
          ),
        ],
      ),
      body: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => tab = 0),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    color: tab == 0 ? Colors.pink : Colors.white10,
                    alignment: Alignment.center,
                    child: const Text('1. وصف لـ Hsisa', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => tab = 1),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    color: tab == 1 ? Colors.pink : Colors.white10,
                    alignment: Alignment.center,
                    child: const Text('2. لصق كود واجد', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ),
            ],
          ),
          if (tab == 0) Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) => desc = v,
                    decoration: InputDecoration(hintText: desc, border: const OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(onPressed: askAi, child: const Text('صايب')),
              ],
            ),
          ),
          if (tab == 1) Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              maxLines: 3,
              onChanged: (v) => codeText = v,
              decoration: const InputDecoration(hintText: 'لصق الكود هنا... خلي الجمل قصار', border: OutlineInputBorder()),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                for (final s in shapes) Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: ChoiceChip(
                    label: Text(s['l']),
                    selected: shape == s['n'],
                    onSelected: (_) => setState(() => shape = s['n']),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                for (final col in colors) GestureDetector(
                  onTap: () => setState(() => myColor = col),
                  child: Container(
                    margin: const EdgeInsets.only(right: 12),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: col,
                      shape: BoxShape.circle,
                      border: Border.all(color: myColor == col ? Colors.white : Colors.transparent, width: 2),
                    ),
                  ),
                ),
                const Spacer(),
                Text('سرعة ${speed.toStringAsFixed(1)}', style: const TextStyle(fontFamily: 'monospace')),
              ],
            ),
          ),
          Slider(
            value: speed,
            min: 0.2,
            max: 3,
            onChanged: (v) {
              setState(() {
                speed = v;
              });
              anim.duration = Duration(milliseconds: (8000 / v).round());
            },
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(border: Border.all(color: Colors.white24)),
              child: RepaintBoundary(
                key: previewKey,
                child: AnimatedBuilder(
                  animation: anim,
                  builder: (c, _) {
                    return CustomPaint(
                      size: Size.infinite,
                      painter: VideoCodPainter(anim.value, codeText, shape, myColor, fontSize),
                    );
                  },
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(onPressed: saveShot, icon: const Icon(Icons.save), label: const Text('Save صورة')),
                ElevatedButton.icon(
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('دير Screen Record من التيليفون دابا 🎥')));
                  },
                  icon: const Icon(Icons.videocam),
                  label: const Text('سجل فيديو'),
                ),
                ElevatedButton(
                  onPressed: () => setState(() => fontSize = fontSize == 12 ? 15 : 12),
                  child: Text(fontSize == 12 ? 'كبر الخط' : 'صغر الخط'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
      ),
    );
  }
}

class VideoCodPainter extends CustomPainter {
  final double t;
  final String code;
  final String shape;
  final Color color;
  final double fs;
  VideoCodPainter(this.t, this.code, this.shape, this.color, this.fs);
  static final Map<String, TextPainter> _cache = {};

  bool inside(double x, double y) {
    if (shape == 'heart') {
      final h = (x * x + y * y - 0.38) * (x * x + y * y - 0.38) * (x * x + y * y - 0.38) - x * x * y * y * y;
      return h < 0.005;
    }
    if (shape == 'star') {
      final r = sqrt(x * x + y * y);
      final a = atan2(y, x);
      final star = 0.75 + 0.25 * cos(a * 5);
      return r < star * 0.8;
    }
    if (shape == 'hsisa') {
      return (y > -0.1 && y < 0.1 && x.abs() < 0.8) || (x > -0.7 && x < -0.5 && y.abs() < 0.6) || (x > 0.5 && x < 0.7 && y.abs() < 0.6);
    }
    return x * x + y * y < 0.62;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    final words = code.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).map((e) => e.length > 12 ? e.substring(0, 12) : e).toList();
    if (words.isEmpty) {
      return;
    }
    if (_cache.length > 200) {
      _cache.clear();
    }
    const cols = 14;
    const rows = 24;
    final cellW = size.width / cols;
    final cellH = size.height / rows;
    for (var gy = 0; gy < rows; gy++) {
      for (var gx = 0; gx < cols; gx++) {
        if ((gx + gy) % 2 == 0) {
          continue;
        }
        final x = (gx / cols) * 2 - 1;
        final y = (gy / rows) * 2 - 1;
        if (!inside(x, y)) {
          continue;
        }
        final idx = (gx + gy * 2 + (t * 10).toInt()) % words.length;
        final w = words[idx];
        final glow = 0.55 + 0.45 * sin(t * 6 + gx * 0.7 + gy * 0.5);
        final useFs = w.length > 10 ? fs * 0.75 : w.length > 7 ? fs * 0.9 : fs;
        final key = '$w|$useFs|${(glow * 10).round()}';
        final tp = _cache.putIfAbsent(key, () => TextPainter(
          text: TextSpan(text: w, style: TextStyle(color: color.withOpacity(glow), fontSize: useFs, fontFamily: 'monospace', fontWeight: FontWeight.bold, letterSpacing: 1.2)),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: cellW * 1.6));
        tp.paint(canvas, Offset(gx / cols * size.width + 6, gy / rows * size.height + 8));
      }
    }
  }

  @override
  bool shouldRepaint(VideoCodPainter o) {
    return o.t != t || o.code != code || o.shape != shape || o.color != color;
  }
}

// ===== SIGN CAMERA - كيبني الجمل بالعربية بحال الفيديو =====

class SignPage extends StatefulWidget {
  const SignPage({ super.key });
  @override
  State<SignPage> createState() => _SignCamState();
}

class _SignCamState extends State<SignPage> {
  CameraController? cam;
  bool camReady = false;
  bool busy = false;
  String current = 'ورّي يدك...';
  String sentence = '';
  String lastWord = '';
  int sameCount = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    startCam();
  }

  Future<void> startCam() async {
    try {
      final cams = await availableCameras();
      cam = CameraController(
        cams.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cams.first),
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await cam!.initialize();
      if (!mounted) {
        return;
      }
      setState(() {
        camReady = true;
      });
      timer = Timer.periodic(const Duration(seconds: 2), (_) => captureAndTranslate());
    } catch (e) {
      setState(() {
        current = 'ما تحلاتش الكاميرا';
      });
    }
  }

  Future<void> captureAndTranslate() async {
    if (cam == null || !cam!.value.isInitialized || busy) {
      return;
    }
    setState(() {
      busy = true;
    });
    try {
      final pic = await cam!.takePicture();
      final bytes = await File(pic.path).readAsBytes();
      final word = await aiVisionSign(bytes);
      if (word != null && word.isNotEmpty) {
        setState(() {
          current = word;
        });
        if (word == lastWord) {
          sameCount++;
        } else {
          lastWord = word;
          sameCount = 1;
        }
        if (sameCount == 2) {
          setState(() {
            sentence = (sentence + ' ' + word).trim();
            sameCount = 0;
          });
          try {
            final t = FlutterTts();
            await t.setLanguage('ar-SA');
            await t.speak(word);
          } catch (e) {
          }
        }
      }
    } catch (e) {
    }
    if (mounted) {
      setState(() {
        busy = false;
      });
    }
  }

  Future<void> speakSentence() async {
    if (sentence.isEmpty) {
      return;
    }
    try {
      final t = FlutterTts();
      await t.setLanguage('ar-SA');
      await t.speak(sentence);
    } catch (e) {
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    cam?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('SIGN - كيبني الجمل', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(onPressed: speakSentence, icon: const Icon(Icons.volume_up)),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: Colors.green.withOpacity(0.15),
            child: Column(
              children: [
                const Text('الجملة ديالك:', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 6),
                Text(
                  sentence.isEmpty ? '... باقي ما كاين والو، بدا بالإشارة' : sentence,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold, height: 1.4),
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                if (camReady && cam != null) Positioned.fill(child: CameraPreview(cam!)) else const Center(child: CircularProgressIndicator(color: Colors.green)),
                Center(
                  child: Container(
                    width: 280,
                    height: 340,
                    decoration: BoxDecoration(border: Border.all(color: Colors.greenAccent, width: 3), borderRadius: BorderRadius.circular(20)),
                  ),
                ),
                Center(
                  child: Text(
                    current.length > 6 ? '' : current,
                    style: TextStyle(color: Colors.white.withOpacity(0.25), fontSize: 140, fontWeight: FontWeight.bold),
                  ),
                ),
                Positioned(
                  bottom: 16,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(25)),
                      child: Text(
                        busy ? 'Hsisa كيشوف...' : 'الكلمة دابا: $current',
                        style: const TextStyle(color: Colors.greenAccent, fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      setState(() {
                        sentence = (sentence + ' ').trimRight() + ' ';
                      });
                    },
                    child: const Text('مسافة'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      if (sentence.isEmpty) {
                        return;
                      }
                      final parts = sentence.trim().split(' ');
                      parts.removeLast();
                      setState(() {
                        sentence = parts.join(' ');
                      });
                    },
                    child: const Text('مسح آخر'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      setState(() {
                        sentence = '';
                        lastWord = '';
                      });
                    },
                    child: const Text('مسح الكل'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                    onPressed: speakSentence,
                    child: const Text('نطق 🔊'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
