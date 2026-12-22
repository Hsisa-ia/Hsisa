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
  const HsisaApp({super.key});
  @override State<HsisaApp> createState() => _AppState();
}
class _AppState extends State<HsisaApp> with WidgetsBindingObserver {
  @override void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }
  @override void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s != AppLifecycleState.resumed) return;
    var p = false;
    try { p = await home.invokeMethod<bool>('consumeLock') ?? false; } catch (_) {}
    if (p) {
      sessionUnlocked = false;
      navKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const GhostPage()), (r) => false);
    }
  }
  @override Widget build(BuildContext c) => MaterialApp(navigatorKey: navKey, debugShowCheckedModeBanner: false, theme: ThemeData.dark(), home: const ChatPage());
}
Future<String?> aiText(String prompt, {String? system, int tokens = 500}) async {
  if ((aiProvider == 'auto' || aiProvider == 'gemini') && geminiKey.isNotEmpty) {
    for (final m in ['gemini-3-flash', 'gemini-2.5-flash']) {
      final cl = HttpClient();
      try {
        final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
        q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        q.headers.set('x-goog-api-key', geminiKey);
        q.add(utf8.encode(jsonEncode({
          if (system != null) 'systemInstruction': {'parts': [{'text': system}]},
          'contents': [{'role': 'user', 'parts': [{'text': prompt}]}],
          'generationConfig': {'maxOutputTokens': tokens}
        })));
        final r = await q.close().timeout(const Duration(seconds: 20));
        final t = await r.transform(utf8.decoder).join();
        if (r.statusCode == 200) {
          final d = jsonDecode(t) as Map<String, dynamic>;
          final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
          final o = parts?.map((e) => e['text'] ?? '').join().trim() ?? '';
          if (o.isNotEmpty) return o;
        }
      } catch (_) {} finally { cl.close(); }
    }
  }
  final cfgs = <List<String>>[];
  if (aiProvider == 'auto' || aiProvider == 'groq') cfgs.add(['https://api.groq.com/openai/v1/chat/completions', groqKey]);
  if (aiProvider == 'auto' || aiProvider == 'router') cfgs.add(['https://openrouter.ai/api/v1/chat/completions', routerKey]);
  for (final cfg in cfgs) {
    if (cfg[1].isEmpty) continue;
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse(cfg[0]));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      q.add(utf8.encode(jsonEncode({'model': 'openai/gpt-oss-120b', 'max_tokens': tokens, 'messages': [if (system != null) {'role': 'system', 'content': system}, {'role': 'user', 'content': prompt}]})));
      final r = await q.close().timeout(const Duration(seconds: 20));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final o = (d['choices'] as List?)?.first['message']?['content'] ?? '';
        if (o.toString().trim().isNotEmpty) return o.toString().trim();
      }
    } catch (_) {} finally { cl.close(); }
  }
  return null;
}
Future<Uint8List?> aiImage(String prompt, Uint8List? input) async {
  if (geminiKey.isEmpty) return null;
  for (final m in ['gemini-3-pro-image', 'gemini-2.5-flash-image']) {
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      q.headers.set('x-goog-api-key', geminiKey);
      q.add(utf8.encode(jsonEncode({'contents': [{'role': 'user', 'parts': [{'text': prompt}, if (input != null) {'inlineData': {'mimeType': 'image/jpeg', 'data': base64Encode(input)}}]}], 'generationConfig': {'responseModalities': ['TEXT', 'IMAGE']}})));
      final r = await q.close().timeout(const Duration(seconds: 60));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) {
        final d = jsonDecode(t) as Map<String, dynamic>;
        final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
        for (final e in parts ?? []) {
          final b = e['inlineData']?['data'];
          if (b != null) return base64Decode(b);
        }
      }
    } catch (_) {} finally { cl.close(); }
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
  @override State<ChatPage> createState() => _ChatState();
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
  @override void initState() { super.initState(); loadChat(); }
  Future<File> chatFile() async {
    final d = await getApplicationDocumentsDirectory();
    return File('${d.path}/hsisa_chat.json');
  }
  Future<void> loadChat() async {
    try {
      final f = await chatFile();
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List;
      if (list.isEmpty) return;
      setState(() {
        messages.clear();
        for (final e in list) messages.add(Msg(e['t'] ?? '', e['u'] == true));
      });
      bottom();
    } catch (_) {}
  }
  Future<void> saveChat() async {
    try {
      await (await chatFile()).writeAsString(jsonEncode(messages.where((m) => m.image == null).map((m) => {'t': m.text, 'u': m.user}).toList()));
    } catch (_) {}
  }
  void bottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
  });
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
    setState(() { messages.add(Msg(text, true, image)); selected = null; loading = true; });
    bottom();
    saveChat();
    try {
      if (mode == 0) {
        final h = messages.length > 11 ? messages.sublist(messages.length - 11, messages.length - 1) : messages.sublist(0, messages.length - 1);
        final ctx = h.map((m) => '${m.user ? 'User' : 'Hsisa'}: ${m.text}').join('\n');
        final o = await aiText(ctx.isEmpty ? text : '$ctx\nUser: $text', system: 'أنت Hsisa، جاوب بالدارجة إلا هضر معاك بالدارجة. كن مختصراً وتذكر المحادثة.');
        if (mounted) setState(() => messages.add(Msg(o ?? 'السيرفر عامر، عاود من بعد.', false)));
      } else {
        final b = await aiImage(text, image);
        if (b != null) {
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/hsisa_vault/tsawer');
          await dir.create(recursive: true);
          await File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg').writeAsBytes(b);
        }
        if (mounted) setState(() => messages.add(Msg(b == null ? 'السيرفر عامر، عاود من بعد.' : 'ها هي التصويرة، في /k في tsawer.', false, b)));
      }
    } catch (_) {
      if (mounted) setState(() => messages.add(const Msg('وقع خطأ، عاود جرب.', false)));
    } finally {
      if (mounted) setState(() => loading = false);
      bottom();
      saveChat();
    }
  }
  Widget modeBtn(String l, int v) => Expanded(child: InkWell(onTap: () => setState(() => mode = v), child: Container(padding: const EdgeInsets.symmetric(vertical: 11), alignment: Alignment.center, decoration: BoxDecoration(color: mode == v ? const Color(0xFF7C3AED) : Colors.white.withOpacity(0.05), border: Border.all(color: Colors.white12), borderRadius: BorderRadius.circular(18)), child: Text(l, style: const TextStyle(fontWeight: FontWeight.bold)))));
  Widget provBtn(String l, String v) => Padding(padding: const EdgeInsets.only(right: 8), child: InkWell(onTap: () => setState(() => aiProvider = v), child: Container(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8), decoration: BoxDecoration(color: aiProvider == v ? const Color(0xFFA855F7) : Colors.white.withOpacity(0.06), borderRadius: BorderRadius.circular(20)), child: Text(l, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)))));
  @override Widget build(BuildContext c) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text('Hsisa'), actions: [IconButton(onPressed: () async { setState(() { messages.clear(); messages.add(const Msg('سلام! أنا Hsisa.', false)); }); await saveChat(); }, icon: const Icon(Icons.delete_outline))]),
    body: Container(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF160A33), Color(0xFF07162E), Colors.black])),
      child: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Row(children: [modeBtn('هضرة', 0), const SizedBox(width: 8), modeBtn('صاوب تصويرة', 1), const SizedBox(width: 8), modeBtn('بدل تصويرة', 2)])),
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [provBtn('Auto', 'auto'), provBtn('Gemini', 'gemini'), provBtn('Groq', 'groq'), provBtn('OpenRouter', 'router')])),
        Expanded(child: ListView.builder(controller: scroll, padding: const EdgeInsets.all(16), itemCount: messages.length + (loading ? 1 : 0), itemBuilder: (c, i) {
          if (i == messages.length) return const Text('Hsisa كيفكر...', style: TextStyle(color: Colors.white70));
          final m = messages[i];
          return Align(alignment: m.user ? Alignment.centerRight : Alignment.centerLeft, child: Container(margin: const EdgeInsets.symmetric(vertical: 6), padding: const EdgeInsets.all(13), constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * 0.85), decoration: BoxDecoration(color: m.user ? const Color(0xFF2563EB) : const Color(0xFF1E293B), borderRadius: BorderRadius.circular(22)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m.image != null) ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.memory(m.image!)),
            if (m.image != null) const SizedBox(height: 8),
            SelectableText(m.text, style: const TextStyle(fontSize: 16, height: 1.5)),
            if (!m.user) Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: m.text)), child: const Text('Copy')),
              if (m.image != null) TextButton(onPressed: () async { try { await Gal.putImageBytes(m.image!, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}'); } catch (_) {} }, child: const Text('Save'))
            ])
          ])));
        })),
        if (selected != null) Row(children: [Image.file(File(selected!.path), width: 55, height: 55, fit: BoxFit.cover), const Expanded(child: Text('التصويرة واجدة')), IconButton(onPressed: () => setState(() => selected = null), icon: const Icon(Icons.close))]),
        SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          IconButton.filled(onPressed: () async { final img = await ImagePicker().pickImage(source: ImageSource.gallery); if (img != null) setState(() { selected = img; mode = 2; }); }, icon: const Icon(Icons.add_photo_alternate)),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: controller, onSubmitted: (_) => send(), decoration: const InputDecoration(hintText: 'كتب هنا...', border: InputBorder.none))),
          IconButton.filled(onPressed: loading ? null : send, icon: const Icon(Icons.send))
        ])))
      ])
    )
  );
}
class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override State<GhostPage> createState() => _GhostState();
}
class _GhostState extends State<GhostPage> with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7);
  static const green = Color(0xFF22C55E), infoBlue = Color(0xFF29B6F6);
  bool locked = !sessionUnlocked, exitMode = false, busy = false, showIntro = false, live = false, filesMode = false, shift = false, xMode = false, xKeyboard = false, launchMode = false, pcMode = sessionUnlocked, pcMax = false, pcMin = false;
  int introPhase = 0, pcStage = 5, reveal = sessionUnlocked ? 5 : 0, playerIndex = 0, kbMode = 0, xCounter = 0, sortMode = 0;
  double font = 12.5;
  String input = '', lockMsg = 'ENTER PASSWORD', lastGen = '', pendingAction = '', wGrey = '', wGreen = '', searchQuery = '', pcWin = '', pressedKey = '';
  Offset pcOffset = const Offset(18, 90);
  bool codeBoxOn = false, codeBoxBig = false;
  DateTime? codeStart;
  String? bigCode;
  List<dynamic> pending = [], allApps = [];
  final cmdHistory = <String>[];
  DateTime now = DateTime.now();
  Timer? clockTimer, xTimer;
  late final AnimationController globeAnim;
  final scroll = ScrollController(), xLines = <String>[];
  final players = List.generate(12, (_) => AudioPlayer()), glass = AudioPlayer(), tts = FlutterTts();
  Directory? vault;
  List<String> folders = [];
  String? openFolder;
  List<File> vaultFiles = [];
  final lines = sessionUnlocked ? <String>['Ghost Console version 2.0-h', '', 'Type /ch for commands', ''] : <String>[];
  bool checkPw(String t) => sha256.convert(utf8.encode(t)).toString() == sha256.convert(utf8.encode('himm')).toString();
  void playRate(double rate, double volume) { SystemSound.play(rate < 1 ? SystemSoundType.alert : SystemSoundType.click); }
  void keySound() => playRate(1.35, 0.9);
  void keySoundFor(String k) { HapticFeedback.lightImpact(); playRate(1.15 + ((k.isEmpty ? 0 : k.codeUnitAt(0)) % 8) * 0.07, 0.9); }
  void hsisaSound() => playRate(1.8, 0.6);
  void sendSound() => playRate(0.75, 1.0);
  Future<void> shatter() async {
    glass.stop().then((_) => glass.play(AssetSource('glass.mp3'))).catchError((_) {});
    for (var i = 0; i < 8; i++) { HapticFeedback.heavyImpact(); await Future.delayed(const Duration(milliseconds: 110)); }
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
      if (sortMode == 0) vaultFiles.sort((a, b) => a.path.compareTo(b.path));
      else if (sortMode == 1) vaultFiles.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      else vaultFiles.sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
    }
    if (mounted) setState(() {});
  }
  @override void initState() {
    super.initState();
    globeAnim = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
    loadVault();
    if (sessionUnlocked) InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true).then((a) { if (mounted) setState(() => allApps = a); }).catchError((_) {});
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted && !showIntro) setState(() => now = DateTime.now()); });
  }
  @override void dispose() {
    clockTimer?.cancel(); xTimer?.cancel(); globeAnim.dispose(); scroll.dispose(); tts.stop();
    for (final p in players) p.dispose();
    glass.dispose();
    super.dispose();
  }
  Widget movingMap(double s) => RepaintBoundary(child: AnimatedBuilder(animation: globeAnim, builder: (c, _) => CustomPaint(size: Size(s, s), painter: RadarPainter(globeAnim.value))));
  Widget greyMap(double s) => ColorFiltered(colorFilter: const ColorFilter.matrix([0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]), child: movingMap(s));
  void toggleX() {
    if (xMode) { xTimer?.cancel(); setState(() { xMode = false; xKeyboard = false; }); add('X MODE :: OFF'); return; }
    setState(() { xMode = true; xKeyboard = false; xLines.clear(); });
    final rnd = Random();
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || !xMode) return;
      setState(() {
        for (var i = 0; i < 16; i++) { xCounter++; xLines.add('${xCounter.toRadixString(16).padLeft(6, '0')} ${List.generate(92, (_) => chars[rnd.nextInt(chars.length)]).join()}'); }
        if (xLines.length > 220) xLines.removeRange(0, xLines.length - 220);
      });
    });
  }
  void add(String t) => addMany([t]);
  void addMany(List<String> ls) {
    setState(() { lines.addAll(ls); if (lines.length > 900) lines.removeRange(0, lines.length - 900); });
    WidgetsBinding.instance.addPostFrameCallback((_) { if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); });
  }
  void updateLive() {
    if (locked || filesMode) return;
    final l = 'ghost@hsisa:~\$ $input▌';
    setState(() { if (live && lines.isNotEmpty) lines[lines.length - 1] = l; else { lines.add(l); live = true; } });
  }
  void removeLive() { if (live && lines.isNotEmpty) setState(() => lines.removeLast()); live = false; }
  Future<void> typeOut(List<String> ls) async {
    for (final line in ls) {
      if (!mounted) return;
      if (line.isEmpty || line.length > 70) { add(line); continue; }
      add('');
      for (var i = 1; i <= line.length; i++) { if (!mounted) return; setState(() => lines[lines.length - 1] = line.substring(0, i)); await Future.delayed(const Duration(milliseconds: 14)); }
      await Future.delayed(const Duration(milliseconds: 90));
    }
  }
  void press(String k) {
    if (busy || showIntro) return;
    keySoundFor(k);
    setState(() => pressedKey = k);
    Future.delayed(const Duration(milliseconds: 130), () { if (mounted && pressedKey == k) setState(() => pressedKey = ''); });
    if (k == '⌫') { if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1)); }
    else if (k == 'SPACE') setState(() => input += ' ');
    else if (k == '⇧') { setState(() => shift = !shift); return; }
    else if (k == '123') { setState(() => kbMode = 1); return; }
    else if (k == '#+=') { setState(() => kbMode = 2); return; }
    else if (k == 'ABC') { setState(() => kbMode = 0); return; }
    else setState(() => input += shift && kbMode == 0 ? k.toUpperCase() : k);
    updateLive();
  }
  Future<void> speak() async {
    final h = DateTime.now().hour;
    try { await tts.setLanguage('en-US'); await tts.setPitch(0.7); await tts.setSpeechRate(0.45); await tts.speak('Access granted. Welcome back, Hsisa. ${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}.'); } catch (_) {}
  }
  Future<void> startReveal() async {
    speak();
    if (mounted) setState(() { reveal = 5; pcMode = true; pcStage = 0; });
    keySound(); await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted) return; setState(() => pcStage = 1); keySound(); await Future.delayed(const Duration(milliseconds: 750));
    if (!mounted) return; setState(() => pcStage = 2); sendSound(); await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted) return; setState(() => pcStage = 3); keySound(); await Future.delayed(const Duration(milliseconds: 450));
    if (!mounted) return; setState(() => pcStage = 4); keySound(); await Future.delayed(const Duration(milliseconds: 450));
    if (!mounted) return; setState(() => pcStage = 5); sendSound();
    final h = now.hour;
    await typeOut(['HSISA-UI', 'Access granted.', '${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}, hsisa', 'System online :: secure channel', 'Apps loaded :: ${allApps.length}', 'Type /ch for commands', '']);
  }
  Future<void> playIntro() async {
    setState(() { showIntro = true; introPhase = 0; reveal = 0; wGrey = ''; wGreen = ''; });
    for (var i = 0; i < 14; i++) { if (!mounted) return; playRate(0.65, 0.5); await Future.delayed(const Duration(milliseconds: 140)); }
    if (!mounted) return; setState(() => introPhase = 2);
    const grey = 'HSISA-UI online hsisa';
    for (var i = 1; i <= grey.length; i++) { if (!mounted) return; setState(() => wGrey = grey.substring(0, i)); await Future.delayed(const Duration(milliseconds: 30)); }
    await Future.delayed(const Duration(milliseconds: 120));
    const gr = 'system online';
    for (var i = 1; i <= gr.length; i++) { if (!mounted) return; setState(() => wGreen = gr.substring(0, i)); await Future.delayed(const Duration(milliseconds: 30)); }
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return; setState(() => introPhase = 3); shatter(); await Future.delayed(const Duration(milliseconds: 1100));
    if (mounted) setState(() => showIntro = false);
    await startReveal();
  }
  Future<void> submit() async {
    sendSound();
    final text = input.trim();
    setState(() => input = '');
    if (!locked) { removeLive(); await runCommand(text); return; }
    if (!checkPw(text)) { HapticFeedback.heavyImpact(); setState(() => lockMsg = 'ACCESS DENIED // TRY AGAIN'); return; }
    if (exitMode) { ghostArmed = false; sessionUnlocked = false; try { await home.invokeMethod('openHomeSettings'); } catch (_) {} if (mounted) Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const ChatPage()), (r) => false); return; }
    var isHome = false;
    try { isHome = await home.invokeMethod<bool>('requestHome') ?? false; } catch (_) {}
    if (!isHome) { setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME'); return; }
    ghostArmed = true; sessionUnlocked = true;
    setState(() { locked = false; showIntro = true; introPhase = 0; reveal = 0; });
    try { allApps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true); } catch (_) {}
    await playIntro();
  }
  Future<void> launchApp(dynamic app) async {
    if (busy) { add('BUSY :: tsanna chwiya'); return; }
    keySound(); removeLive();
    setState(() { busy = true; filesMode = false; xMode = false; xKeyboard = false; launchMode = true; pcMode = false; });
    xTimer?.cancel();
    final rnd = Random();
    String hex(int n) => List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    add('----- LAUNCH SEQUENCE :: ${app.name} ----- ${hex(16)}');
    for (var i = 0; i < 28; i++) { if (!mounted) return; addMany(List.generate(7, (_) => 'handshake 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} token ${hex(18)} :: OK')); await Future.delayed(const Duration(milliseconds: 45)); }
    try { await home.invokeMethod('allowOnce', {'package': app.packageName}); } catch (_) {}
    var opened = false;
    try { opened = await home.invokeMethod<bool>('launch', {'package': app.packageName}) ?? false; } catch (e) { add('LAUNCH ERROR :: $e'); }
    if (!opened) { try { await InstalledApps.startApp(app.packageName); opened = true; add('OPENED :: ${app.name}'); } catch (e) { add('MA T7ALCH :: ${app.name} $e'); } } else add('OPENED :: ${app.name}');
    if (mounted) setState(() { busy = false; launchMode = false; pcMode = true; pcStage = 5; });
  }
  List<dynamic> findApps(String code) {
    code = code.toLowerCase().replaceAll(' ', '');
    const alias = {'tk': ['tiktok', 'musically'], 'wp': ['whatsapp'], 'im': ['instagram'], 'yt': ['youtube'], 'fb': ['facebook'], 'tg': ['telegram'], 'sc': ['snapchat'], 'gm': ['gmail'], 'gc': ['chrome'], 'tm': ['termux'], 'nf': ['netflix'], 'sp': ['spotify'], 'dc': ['discord'], 'cm': ['camera'], 'gl': ['gallery', 'photos'], 'cl': ['calculator'], 'ck': ['clock'], 'st': ['settings'], 'ph': ['phone'], 'ms': ['messages'], 'mp': ['maps'], 'dr': ['drive'], 'ps': ['playstore', 'googleplay']};
    final keys = alias[code] ?? [code];
    int score(dynamic a) {
      final n = a.name.toLowerCase().replaceAll(' ', ''), p = a.packageName.toLowerCase();
      var s = 0;
      for (final k in keys) { if (n == k) s += 100; if (n.startsWith(k)) s += 80; if (n.contains(k)) s += 60; if (p.contains(k)) s += 40; }
      if (code.length >= 2 && n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[code.length - 1]) s += 30;
      return s;
    }
    final scored = allApps.map((a) => [score(a), a]).where((e) => (e[0] as int) > 0).toList()..sort((a, b) => (b[0] as int).compareTo(a[0] as int));
    if (scored.isEmpty) return [];
    final best = scored.first[0] as int;
    return scored.where((e) => (e[0] as int) >= best - 10).map((e) => e[1]).take(12).toList();
  }
  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lp = [];
    try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
    final pkgs = lp.map((e) => e.toString()).toList();
    if (pkgs.contains(app.packageName)) { pkgs.remove(app.packageName); add('UNLOCKED :: ${app.name}'); }
    else { pkgs.add(app.packageName); add('LOCKED :: ${app.name}'); try { await home.invokeMethod('openAccessibility'); } catch (_) {} }
    try { await home.invokeMethod('setLocked', {'packages': pkgs}); } catch (_) {}
  }
  void choose(List<dynamic> f, String a) {
    pending = f; pendingAction = a;
    add('Found ${f.length} apps, type number:');
    for (var i = 0; i < f.length; i++) add('${i + 1}. ${f[i].name}');
  }
  Widget infoCircle(String l,String v,double part)=>SizedBox(width:104,height:104,child:Stack(alignment:Alignment.center,children:[CustomPaint(size:const Size(104,104),painter:ArcPainter(part)),Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text(l,style:const TextStyle(color:infoBlue,fontFamily:'monospace',fontSize:11)),Text(v,style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:24,fontWeight:FontWeight.bold))])]));
Future<void> showAppInfo(dynamic app)async{List<dynamic> lp=[];try{lp=await home.invokeMethod<List<dynamic>>('getLocked')??[];}catch(_){}final isL=lp.contains(app.packageName),ts=app.installedTimestamp,inst=ts==null||ts==0?DateTime.now():DateTime.fromMillisecondsSinceEpoch(ts);if(!mounted)return;showDialog(context:context,builder:(ctx)=>Dialog(backgroundColor:Colors.black,insetPadding:EdgeInsets.zero,child:Container(color:Colors.black,padding:const EdgeInsets.fromLTRB(22,42,22,24),child:Column(children:[const Text('INFORMATION',style:TextStyle(color:infoBlue,fontFamily:'monospace',fontSize:22,letterSpacing:5)),const SizedBox(height:30),Container(width:190,height:190,decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:infoBlue,width:2)),child:app.icon==null?const Icon(Icons.apps,color:infoBlue,size:80):ClipOval(child:Padding(padding:const EdgeInsets.all(28),child:Image.memory(app.icon,fit:BoxFit.contain)))),const SizedBox(height:22),Text(app.name,style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:24,fontWeight:FontWeight.bold)),Text(app.packageName,style:const TextStyle(color:infoBlue,fontFamily:'monospace',fontSize:12)),const Spacer(),Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[infoCircle('VERSION','${app.versionCode}',0.72),infoCircle('YEAR','${inst.year}',0.55),infoCircle(isL?'LOCKED':'OPEN',app.isSystemApp==true?'SYS':'USR',isL?0.9:0.35)]),const SizedBox(height:18),Text('version: ${app.versionName}\ninstalled: ${inst.toString().substring(0,16)}',textAlign:TextAlign.center,style:const TextStyle(color:infoBlue,fontFamily:'monospace',height:1.6)),Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[TextButton(onPressed:(){Navigator.pop(ctx);launchApp(app);},child:const Text('فتح')),TextButton(onPressed:()async{Navigator.pop(ctx);await toggleLock(app);},child:Text(isL?'حل':'سد')),TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع'))])]))));}
Future<bool> loadApps()async{try{allApps=await InstalledApps.getInstalledApps(excludeSystemApps:false,withIcon:true);}catch(e){add('ERROR apps: $e');return false;}return allApps.isNotEmpty;}
Future<void> runCommand(String raw)async{var text=raw.trim(),lower=text.toLowerCase();if(lower.startsWith('/')){text=text.substring(1);lower=lower.substring(1);}if(text.isEmpty)return;if(text=='&&&'){final docs=await getApplicationDocumentsDirectory();await Directory('${docs.path}/hsisa_vault/.secrets').create(recursive:true);setState(()=>openFolder='.secrets');if(pcMode)openPcWin('Files');else setState(()=>filesMode=true);await loadVault();keySound();return;}if(text=='&himm'){setState((){codeBoxOn=true;codeStart=DateTime.now();});keySound();return;}if(text=='&h'){if(codeBoxOn)setState(()=>codeBoxBig=!codeBoxBig);keySound();return;}if(lower=='sawt'){add('SAWT TEST ::');keySound();await Future.delayed(const Duration(milliseconds:350));sendSound();await Future.delayed(const Duration(milliseconds:450));hsisaSound();await Future.delayed(const Duration(milliseconds:350));keySound();add('Ila sma3ti 4 dyal aswat ra khdam');return;}if(lower=='video cod'){Navigator.push(context,MaterialPageRoute(builder:(_)=>MagicBuilderPage(prompt:'')));return;}cmdHistory.remove('/$text');cmdHistory.insert(0,'/$text');if(cmdHistory.length>20)cmdHistory.removeLast();if(lower=='x'){setState(()=>pcMode=false);toggleX();return;}if(lower=='pc'){await loadApps();setState((){pcMode=true;pcStage=5;});keySound();return;}if(lower=='clip'){final d=await Clipboard.getData('text/plain');add('CLIPBOARD :: ${d?.text??'khawi'}');return;}if(pending.isNotEmpty){final n=int.tryParse(text);if(n!=null&&n>=1&&n<=pending.length){final app=pending[n-1],act=pendingAction;pending=[];pendingAction='';if(act=='lock')await toggleLock(app);else if(act=='info')showAppInfo(app);else await launchApp(app);return;}pending=[];pendingAction='';}const exact={'k':'hsisa/','ch':'help','ms':'clear','c':'copy','kh':'khr','d':'flash','b':'sys','kt':'notes','md':'9fal list','a':'apps','h':'hal','sk':'sakat'};if(exact.containsKey(lower)){text=exact[lower]!;lower=text;}for(final p in[['f ','play go '],['s ','9fal '],['n ','note '],['sw ','comment '],['hd ','hder '],['ln ','loun '],['kf ','khat ']])if(lower.startsWith(p[0])){text=p[1]+text.substring(p[0].length);lower=text.toLowerCase();break;}if(lower=='hsisa/'||lower=='hsisa'){setState((){pcMode=false;filesMode=!filesMode;openFolder=null;});keySound();if(filesMode)await loadVault();return;}add('ghost@hsisa:~\$ /$text');if(lower=='help'){addMany(['/pc PC, /k files, /f im open, /sawt test sawt','/s wp lock, /x code, /x wp info','/md locked, /h unlock, /d flash, /sk silent','/b battery, /a apps, /n note, /kt notes, /clip','/sw code, /c copy, /hd AI, /ms clear, /kh exit']);return;}if(lower.startsWith('x ')){final code=lower.substring(2).trim();if(code.length<2||!await loadApps())return;final f=findApps(code);if(f.isEmpty){add('No app for "$code"');return;}if(f.length>1){choose(f,'info');return;}showAppInfo(f.first);return;}if(lower.startsWith('loun ')){const th={'azra9':Color(0xFF38BDF8),'akhdar':Color(0xFF22C55E),'ahmar':Color(0xFFEF4444),'banafsaji':Color(0xFFA855F7),'asfar':Color(0xFFFACC15)};final col=th[lower.substring(5).trim()];if(col==null)add('Themes: azra9 akhdar ahmar banafsaji asfar');else setState(()=>purple=col);return;}if(lower.startsWith('khat ')){final n=lower.substring(5).trim();setState(()=>font=n=='kbir'?16:n=='sghir'?10.5:12.5);return;}if(lower=='clear'){setState(()=>lines.clear());live=false;return;}if(lower=='copy'){if(lastGen.isEmpty)add('Nothing to copy');else{await Clipboard.setData(ClipboardData(text:lastGen));add('COPIED');}return;}if(lower=='khr'){sessionUnlocked=false;setState((){locked=true;exitMode=true;lockMsg='ENTER EXIT CODE';filesMode=false;xMode=false;pcMode=false;});xTimer?.cancel();return;}if(lower=='flash'){var on=false;try{on=await home.invokeMethod<bool>('flash')??false;}catch(_){}add(on?'FLASH :: ON':'FLASH :: OFF');return;}if(lower=='sakat'){var s=false;try{s=await home.invokeMethod<bool>('sakat')??false;}catch(_){}add(s?'SILENT :: ON':'SILENT :: OFF');return;}if(lower=='sys'){var level=-1;try{level=await Battery().batteryLevel;}catch(_){}addMany(['BATTERY :: $level%','APPS :: ${allApps.length}']);return;}if(lower.startsWith('note ')){try{await home.invokeMethod('noteAdd',{'note':text.substring(5).trim()});add('NOTE SAVED');}catch(e){add('ERROR note: $e');}return;}if(lower=='notes'){var n='';try{n=await home.invokeMethod<String>('notesGet')??'';}catch(_){}if(n.trim().isEmpty)add('No notes');else{lastGen=n;addMany(n.trim().split('\n'));}return;}if(lower=='hal'){try{await home.invokeMethod('setLocked',{'packages':<String>[]});}catch(_){}add('ALL APPS UNLOCKED');return;}if(lower.startsWith('hder ')||lower.startsWith('comment ')){final isCode=lower.startsWith('comment ');setState(()=>busy=true);add('HSISA AI :: thinking...');final o=await aiText(text.substring(text.indexOf(' ')+1).trim(),system:isCode?'Reply with ONLY complete code.':'أنت Hsisa داخل terminal. جاوب بالدارجة إلا هضر معاك بالدارجة.',tokens:isCode?3000:500);if(o==null)add('ERROR: server busy');else{if(isCode)lastGen=o;await typeOut(o.split('\n'));}if(mounted)setState(()=>busy=false);return;}if(!await loadApps())return;if(lower=='apps'){add('APPS :: ${allApps.length}');await typeOut(allApps.map((a)=>a.name.toString()).toList());return;}if(lower=='9fal list'){List<dynamic> lp=[];try{lp=await home.invokeMethod<List<dynamic>>('getLocked')??[];}catch(_){}if(lp.isEmpty)add('No locked apps');for(final pkg in lp){final a=allApps.where((x)=>x.packageName==pkg).toList();add('${a.isEmpty?pkg:a.first.name}');}return;}if(lower.startsWith('9fal')){final code=lower.substring(4).trim();if(code.length<2)return;final f=findApps(code);if(f.isEmpty){add('No app');return;}if(f.length>1){choose(f,'lock');return;}await toggleLock(f.first);return;}if(lower.startsWith('play go')){final code=lower.substring(7).trim();if(code.isEmpty)return;final f=findApps(code);add('L9IT ${f.length} :: ${f.map((a)=>a.name).join(', ')}');if(f.isEmpty)return;if(f.length>1){choose(f,'open');return;}await launchApp(f.first);return;}final f=findApps(lower);if(f.isEmpty){add('App not found: $lower');return;}if(f.length>1){choose(f,'open');return;}await launchApp(f.first);}
Widget chip(String l,VoidCallback fn)=>Padding(padding:const EdgeInsets.only(right:8),child:InkWell(onTap:fn,child:Container(padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),decoration:BoxDecoration(color:Colors.white.withOpacity(0.06),border:Border.all(color:(pcMode?Colors.white:purple).withOpacity(0.8)),borderRadius:BorderRadius.circular(20)),child:Text(l,style:const TextStyle(color:Colors.white,fontFamily:'monospace')))));
Widget systemResult(){final q=input.trim().toLowerCase();const cmds=['/pc','/k','/f ','/s ','/x','/md','/h','/d','/b','/a','/ch','/sawt'];final cs=q.startsWith('/')?cmds.where((c)=>c.startsWith(q)).toList():(pcMode?cmds:<String>[]);final sugg=(locked||q.isEmpty||q.startsWith('/')||pcMode)?<dynamic>[]:allApps.where((a)=>a.name.toLowerCase().contains(q)).take(8).toList();return SizedBox(height:40,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:10,vertical:3),children:[if(cs.isNotEmpty)for(final c in cs)chip(c.trim(),(){keySound();setState(()=>input=c);updateLive();})else if(sugg.isNotEmpty)for(final app in sugg)chip(app.name,()=>launchApp(app))else for(final h in cmdHistory.take(8))chip(h,(){keySound();setState(()=>input=h);updateLive();})]));}
Widget vaultBtn(String l,VoidCallback fn)=>InkWell(onTap:fn,child:Container(padding:const EdgeInsets.symmetric(horizontal:11,vertical:8),decoration:BoxDecoration(color:purple.withOpacity(0.15),border:Border.all(color:purple),borderRadius:BorderRadius.circular(20)),child:Text(l,style:TextStyle(color:purple,fontFamily:'monospace',fontSize:12))));
Future<String?> askText(String title,String hint)async{final ctrl=TextEditingController(text:hint);return showDialog<String>(context:context,builder:(ctx)=>AlertDialog(backgroundColor:const Color(0xFF111827),title:Text(title,style:TextStyle(color:purple,fontFamily:'monospace')),content:TextField(controller:ctrl,autofocus:true,style:const TextStyle(color:Colors.white,fontFamily:'monospace')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),TextButton(onPressed:()=>Navigator.pop(ctx,ctrl.text.trim()),child:const Text('OK'))]));}
Future<void> addMedia(bool video)async{if(openFolder==null||vault==null)return;final picker=ImagePicker();final f=video?await picker.pickVideo(source:ImageSource.gallery):await picker.pickImage(source:ImageSource.gallery);if(f==null)return;await File(f.path).copy('${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.${f.path.split('.').last}');await loadVault();}
Future<void> renamePath(String oldPath,bool isDir)async{final oldName=oldPath.split('/').last;final name=await askText('سمية جديدة',oldName);if(name==null||name.isEmpty||name==oldName)return;final parent=oldPath.substring(0,oldPath.length-oldName.length);try{if(isDir)await Directory(oldPath).rename('$parent$name');else await File(oldPath).rename('$parent$name');if(isDir&&openFolder==oldName)openFolder=name;}catch(_){}await loadVault();}
Future<void> deletePath(String path,bool isDir)async{try{if(openFolder=='.trash'){if(isDir)await Directory(path).delete(recursive:true);else await File(path).delete();}else{final dest='${vault!.path}/.trash/${DateTime.now().millisecondsSinceEpoch}_${path.split('/').last}';if(isDir)await Directory(path).rename(dest);else await File(path).rename(dest);}}catch(_){}await loadVault();}
Future<void> restorePath(String path)async{var name=path.split('/').last;final i=name.indexOf('_');if(i>0)name=name.substring(i+1);try{await File(path).rename('${vault!.path}/$name');}catch(_){try{await Directory(path).rename('${vault!.path}/$name');}catch(_){}}await loadVault();}
void fileMenu(String path,bool isDir){showDialog(context:context,builder:(ctx)=>AlertDialog(backgroundColor:const Color(0xFF111827),title:Text(path.split('/').last,style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:14)),actions:[if(openFolder=='.trash')TextButton(onPressed:(){Navigator.pop(ctx);restorePath(path);},child:const Text('رجع')),TextButton(onPressed:(){Navigator.pop(ctx);renamePath(path,isDir);},child:const Text('سمي')),TextButton(onPressed:(){Navigator.pop(ctx);deletePath(path,isDir);},child:Text(openFolder=='.trash'?'مسح نهائي':'مسح',style:const TextStyle(color:Colors.redAccent))),TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع'))]));}
Widget filesScreen()=>Container(color:Colors.black,padding:const EdgeInsets.fromLTRB(14,40,14,10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(openFolder==null||openFolder=='.secrets'?'hsisa/':openFolder=='.trash'?'hsisa/trash/':'hsisa/$openFolder/',style:TextStyle(color:purple,fontFamily:'monospace',fontSize:17,fontWeight:FontWeight.bold)),const SizedBox(height:10),Wrap(spacing:8,runSpacing:8,children:[vaultBtn('+ dossier',()async{final n=await askText('Dossier jdid','');if(n!=null&&n.isNotEmpty&&vault!=null){await Directory('${openFolder=='.secrets'?'${vault!.path}/.secrets':vault!.path}/$n').create(recursive:true);await loadVault();}}),vaultBtn('بحث',()async{final n=await askText('بحث','');setState(()=>searchQuery=(n??'').toLowerCase());await loadVault();}),vaultBtn(sortMode==0?'ترتيب: سمية':sortMode==1?'ترتيب: تاريخ':'ترتيب: حجم',(){setState(()=>sortMode=(sortMode+1)%3);loadVault();}),vaultBtn('سلة المحذوفات',(){setState(()=>openFolder='.trash');loadVault();}),if(openFolder!=null&&openFolder!='.trash')...[vaultBtn('+ photo',()=>addMedia(false)),vaultBtn('+ video',()=>addMedia(true)),vaultBtn('+ note',()async{final n=await askText('Note','');if(n!=null&&n.isNotEmpty&&vault!=null){await File('${vault!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt').writeAsString(n);await loadVault();}})]]),const SizedBox(height:12),if(openFolder!=null)InkWell(onTap:(){setState(()=>openFolder=null);loadVault();},child:Text('.. رجوع',style:TextStyle(color:purple,fontFamily:'monospace',fontSize:16))),const SizedBox(height:10),Expanded(child:openFolder==null?ListView(children:[for(final f in folders)ListTile(dense:true,leading:Icon(Icons.folder,color:purple),title:Text(f,style:const TextStyle(color:Colors.white,fontFamily:'monospace')),onTap:(){setState(()=>openFolder=f);loadVault();},onLongPress:()=>fileMenu('${vault!.path}/$f',true))]):ListView(children:[for(final file in vaultFiles)ListTile(dense:true,leading:Icon(file.path.endsWith('.jpg')||file.path.endsWith('.png')?Icons.image:file.path.endsWith('.mp4')?Icons.movie:Icons.description,color:purple),title:Text(file.path.split('/').last,style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:12)),subtitle:Text('${(file.lengthSync()/1024).toStringAsFixed(1)} KB',style:const TextStyle(color:Colors.white38,fontSize:10)),onLongPress:()=>fileMenu(file.path,false),onTap:(){if(file.path.endsWith('.jpg')||file.path.endsWith('.png'))showDialog(context:context,builder:(ctx)=>Dialog(backgroundColor:Colors.black,insetPadding:EdgeInsets.zero,child:Stack(children:[Center(child:Image.file(file)),Positioned(top:30,right:12,child:Row(children:[IconButton(onPressed:()async{try{await Gal.putImage(file.path);}catch(_){}},icon:const Icon(Icons.download,color:Colors.white)),IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,color:Colors.white))]))])));else if(file.path.endsWith('.txt')){final txt=file.readAsStringSync();showDialog(context:context,builder:(ctx)=>Dialog(backgroundColor:Colors.black,insetPadding:const EdgeInsets.all(12),child:Container(color:Colors.black,padding:const EdgeInsets.all(14),child:Column(children:[Row(children:[Expanded(child:Text(file.path.split('/').last,style:TextStyle(color:purple,fontFamily:'monospace',fontSize:12))),IconButton(onPressed:()async{await Clipboard.setData(ClipboardData(text:txt));keySound();},icon:const Icon(Icons.copy,color:Colors.white)),IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,color:Colors.white))]),Expanded(child:SingleChildScrollView(child:SelectableText(txt,style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:12,height:1.4))))]))));}})]))]));}
Widget fullLines(List<String> src,Color color,double size)=>LayoutBuilder(builder:(c,box){final count=max(10,(box.maxHeight/(size*1.25)).ceil()+2);final shown=src.length>count?src.sublist(src.length-count):src;return Container(color:Colors.black,alignment:Alignment.topLeft,child:Directionality(textDirection:TextDirection.ltr,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[for(final l in shown)Text(l.isEmpty?' ':l,maxLines:1,softWrap:false,overflow:TextOverflow.clip,textDirection:TextDirection.ltr,style:TextStyle(color:color,fontFamily:'monospace',fontSize:size,height:1.25))])));});
Widget kbKey(String k,{int flex=1,bool accent=false}){final p=pressedKey==k;return Expanded(flex:flex,child:Padding(padding:const EdgeInsets.all(2),child:GestureDetector(onTapDown:(_)=>press(k),child:AnimatedContainer(duration:const Duration(milliseconds:90),height:pcMode?52:50,alignment:Alignment.center,decoration:BoxDecoration(color:p?Colors.white:(pcMode?(accent?Colors.white.withOpacity(0.18):const Color(0xFF111111)):(accent?purple.withOpacity(0.35):const Color(0xFF141B2D))),border:Border.all(color:p?Colors.white:(pcMode?Colors.white38:purple.withOpacity(0.55)),width:p?1.6:1),borderRadius:BorderRadius.circular(pcMode?2:10),boxShadow:p?[BoxShadow(color:Colors.white.withOpacity(0.55),blurRadius:14)]:null),child:Text(k=='SPACE'?'':(shift&&kbMode==0&&k.length==1?k.toUpperCase():k),style:TextStyle(color:p?Colors.black:Colors.white,fontFamily:'monospace',fontSize:pcMode?14:16,fontWeight:FontWeight.bold))))));}
Widget keyboard(){const letters=[['q','w','e','r','t','y','u','i','o','p'],['a','s','d','f','g','h','j','k','l'],['z','x','c','v','b','n','m']],nums=[['1','2','3','4','5','6','7','8','9','0'],['@','#','\$','%','&','-','+','(',')'],['*','"',"'",':',';','!','?']],syms=[['~','`','|','•','√','π','÷','×','§','∆'],['€','£','¥','¢','^','°','=','{','}'],['\\','<','>','_','[',']']];final rows=kbMode==0?letters:kbMode==1?nums:syms;return Container(color:Colors.black,padding:const EdgeInsets.fromLTRB(4,6,4,8),child:Column(mainAxisSize:MainAxisSize.min,children:[Row(children:[for(final k in rows[0])kbKey(k)]),Row(children:[const SizedBox(width:10),for(final k in rows[1])kbKey(k),const SizedBox(width:10)]),Row(children:[kbKey(kbMode==0?'⇧':kbMode==1?'#+=':'123',flex:15,accent:true),for(final k in rows[2])kbKey(k,flex:10),kbKey('⌫',flex:15,accent:true)]),Row(children:[kbKey(kbMode==0?'123':'ABC',flex:2,accent:true),kbKey(','),kbKey('SPACE',flex:5),kbKey('.'),kbKey('/'),kbKey('_')])]));}
Widget lockScreen(){const months=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'],days=['MONDAY','TUESDAY','WEDNESDAY','THURSDAY','FRIDAY','SATURDAY','SUNDAY'];return Container(decoration:const BoxDecoration(gradient:RadialGradient(center:Alignment(0,-0.35),radius:1.2,colors:[Color(0xFF1B0B3D),Color(0xFF04122B),Colors.black])),child:Stack(children:[Center(child:Opacity(opacity:0.42,child:movingMap(330))),Center(child:Container(margin:const EdgeInsets.symmetric(horizontal:28),padding:const EdgeInsets.symmetric(horizontal:22,vertical:26),decoration:BoxDecoration(color:Colors.black.withOpacity(0.38),border:Border.all(color:purple.withOpacity(0.45)),borderRadius:BorderRadius.circular(28)),child:Column(mainAxisSize:MainAxisSize.min,children:[Text('${now.hour.toString().padLeft(2,'0')}:${now.minute.toString().padLeft(2,'0')}',style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:58,fontWeight:FontWeight.bold,letterSpacing:3)),Text('${days[now.weekday-1]} ${now.day} ${months[now.month-1]}',style:TextStyle(color:purple,fontFamily:'monospace',fontSize:14,letterSpacing:3)),const SizedBox(height:30),Text(lockMsg,textAlign:TextAlign.center,style:TextStyle(color:lockMsg.startsWith('ACCESS DENIED')?Colors.redAccent:purple,fontFamily:'monospace',fontSize:13,letterSpacing:2)),const SizedBox(height:14),Text(input.isEmpty?'· · · · · · ·':'•'*input.length,style:const TextStyle(color:Colors
