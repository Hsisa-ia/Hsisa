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
void main() { WidgetsFlutterBinding.ensureInitialized(); SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]); runApp(const HsisaApp()); }
class HsisaApp extends StatefulWidget { const HsisaApp({ super.key }); @override State<HsisaApp> createState() => _AppState(); }
class _AppState extends State<HsisaApp> with WidgetsBindingObserver {
  @override void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); }
  @override void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override void didChangeAppLifecycleState(AppLifecycleState s) async { if (s != AppLifecycleState.resumed) { return; } var p = false; try { p = await home.invokeMethod<bool>('consumeLock') ?? false; } catch (e) { } if (p) { sessionUnlocked = false; navKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => GhostPage()), (r) => false); } }
  @override Widget build(BuildContext c) { return MaterialApp(navigatorKey: navKey, debugShowCheckedModeBanner: false, theme: ThemeData.dark(), home: const ChatPage()); }
}
Future<String?> aiText(String prompt, { String? system, int tokens = 500 }) async {
  if ((aiProvider == 'auto' || aiProvider == 'gemini') && geminiKey.isNotEmpty) {
    for (final m in ['gemini-3-flash', 'gemini-2.5-flash']) {
      final cl = HttpClient();
      try {
        final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
        q.headers.set(HttpHeaders.contentTypeHeader, 'application/json'); q.headers.set('x-goog-api-key', geminiKey);
        q.add(utf8.encode(jsonEncode({ if (system != null) 'systemInstruction': { 'parts': [ { 'text': system } ] }, 'contents': [ { 'role': 'user', 'parts': [ { 'text': prompt } ] } ], 'generationConfig': { 'maxOutputTokens': tokens } })));
        final r = await q.close().timeout(const Duration(seconds: 20)); final t = await r.transform(utf8.decoder).join();
        if (r.statusCode == 200) { final d = jsonDecode(t) as Map<String, dynamic>; final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?; final o = parts?.map((e) => e['text'] ?? '').join().trim() ?? ''; if (o.isNotEmpty) { return o; } }
      } catch (e) { } finally { cl.close(); }
    }
  }
  final cfgs = <List<String>>[];
  if (aiProvider == 'auto' || aiProvider == 'groq') { cfgs.add(['https://api.groq.com/openai/v1/chat/completions', groqKey]); }
  if (aiProvider == 'auto' || aiProvider == 'router') { cfgs.add(['https://openrouter.ai/api/v1/chat/completions', routerKey]); }
  for (final cfg in cfgs) {
    if (cfg[1].isEmpty) { continue; }
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse(cfg[0])); q.headers.set(HttpHeaders.contentTypeHeader, 'application/json'); q.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      q.add(utf8.encode(jsonEncode({ 'model': 'openai/gpt-oss-120b', 'max_tokens': tokens, 'messages': [ if (system != null) { 'role': 'system', 'content': system }, { 'role': 'user', 'content': prompt } ] })));
      final r = await q.close().timeout(const Duration(seconds: 20)); final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) { final d = jsonDecode(t) as Map<String, dynamic>; final o = (d['choices'] as List?)?.first['message']?['content'] ?? ''; if (o.toString().trim().isNotEmpty) { return o.toString().trim(); } }
    } catch (e) { } finally { cl.close(); }
  }
  return null;
}
Future<Uint8List?> aiImage(String prompt, Uint8List? input) async {
  if (geminiKey.isEmpty) { return null; }
  for (final m in ['gemini-3-pro-image', 'gemini-2.5-flash-image']) {
    final cl = HttpClient();
    try {
      final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$geminiKey'));
      q.headers.set(HttpHeaders.contentTypeHeader, 'application/json'); q.headers.set('x-goog-api-key', geminiKey);
      q.add(utf8.encode(jsonEncode({ 'contents': [ { 'role': 'user', 'parts': [ { 'text': prompt }, if (input != null) { 'inlineData': { 'mimeType': 'image/jpeg', 'data': base64Encode(input) } } ] } ], 'generationConfig': { 'responseModalities': ['TEXT', 'IMAGE'] } })));
      final r = await q.close().timeout(const Duration(seconds: 60)); final t = await r.transform(utf8.decoder).join();
      if (r.statusCode == 200) { final d = jsonDecode(t) as Map<String, dynamic>; final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?; for (final e in parts ?? []) { final b = e['inlineData']?['data']; if (b != null) { return base64Decode(b); } } }
    } catch (e) { } finally { cl.close(); }
  }
  return null;
}
Future<String?> aiVisionSign(Uint8List img) async {
  if (geminiKey.isEmpty) { return null; }
  final cl = HttpClient();
  try {
    final q = await cl.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$geminiKey'));
    q.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    q.add(utf8.encode(jsonEncode({ 'contents': [ { 'role': 'user', 'parts': [ { 'text': 'You are expert in ALL sign languages: Moroccan, ASL American, French LSF, Arabic. Look at hand. If thumb + index + pinky up and middle + ring closed, it is I LOVE YOU. Return ONLY the word in ENGLISH, one word or short sentence, no explanation. Examples: I LOVE YOU, HELLO, THANK YOU, PLEASE, YES, NO, I WANT TO EAT, I WANT TO DRINK, GOOD, BYE, I SEE YOU, QUESTION, GOOD JOB. If no clear hand, return WALO.' }, { 'inlineData': { 'mimeType': 'image/jpeg', 'data': base64Encode(img) } } ] } ], 'generationConfig': { 'maxOutputTokens': 30 } })));
    final r = await q.close().timeout(const Duration(seconds: 15)); final t = await r.transform(utf8.decoder).join();
    if (r.statusCode == 200) { final d = jsonDecode(t) as Map<String, dynamic>; final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?; final o = parts?.map((e) => e['text'] ?? '').join().trim() ?? ''; if (o.isEmpty || o.toUpperCase().contains('WALO')) { return null; } return o.toUpperCase(); }
  } catch (e) { } finally { cl.close(); }
  return null;
}
class Msg { final String text; final bool user; final Uint8List? image; const Msg(this.text, this.user, [this.image]); }
class ChatPage extends StatefulWidget { const ChatPage({ super.key }); @override State<ChatPage> createState() => _ChatState(); }
class _ChatState extends State<ChatPage> {
  final controller = TextEditingController(); final scroll = ScrollController(); int mode = 0; XFile? selected; bool loading = false;
  final messages = <Msg>[const Msg('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور، ونبدلو تصاورك.', false)];
  @override void initState() { super.initState(); loadChat(); }
  Future<File> chatFile() async { final d = await getApplicationDocumentsDirectory(); return File('${d.path}/hsisa_chat.json'); }
  Future<void> loadChat() async { try { final f = await chatFile(); if (!await f.exists()) { return; } final list = jsonDecode(await f.readAsString()) as List; if (list.isEmpty) { return; } setState(() { messages.clear(); for (final e in list) { messages.add(Msg(e['t'] ?? '', e['u'] == true)); } }); bottom(); } catch (e) { } }
  Future<void> saveChat() async { try { await (await chatFile()).writeAsString(jsonEncode(messages.where((m) => m.image == null).map((m) => { 't': m.text, 'u': m.user }).toList())); } catch (e) { } }
  void bottom() { WidgetsBinding.instance.addPostFrameCallback((_) { if (scroll.hasClients) { scroll.jumpTo(scroll.position.maxScrollExtent); } }); }
  Future<void> send() async {
    if (loading) { return; }
    final text = controller.text.trim(); if (text.isEmpty) { return; }
    if (text == '/hsisa') { controller.clear(); Navigator.push(context, MaterialPageRoute(builder: (_) => GhostPage())); return; }
    final image = selected == null ? null : await selected!.readAsBytes(); controller.clear();
    setState(() { messages.add(Msg(text, true, image)); selected = null; loading = true; }); bottom(); saveChat();
    try {
      if (mode == 0) {
        final h = messages.length > 11 ? messages.sublist(messages.length - 11, messages.length - 1) : messages.sublist(0, messages.length - 1);
        final ctx = h.map((m) => '${m.user ? 'User' : 'Hsisa'}: ${m.text}').join('\n');
        final o = await aiText(ctx.isEmpty ? text : '$ctx\nUser: $text', system: 'أنت Hsisa، جاوب بالدارجة إلا هضر معاك بالدارجة. كن مختصراً وتذكر المحادثة.');
        if (mounted) { setState(() => messages.add(Msg(o ?? 'السيرفر عامر، عاود من بعد.', false))); }
      } else {
        final b = await aiImage(text, image);
        if (b != null) { final docs = await getApplicationDocumentsDirectory(); final dir = Directory('${docs.path}/hsisa_vault/tsawer'); await dir.create(recursive: true); await File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg').writeAsBytes(b); }
        if (mounted) { setState(() => messages.add(Msg(b == null ? 'السيرفر عامر، عاود من بعد.' : 'ها هي التصويرة، في /k في tsawer.', false, b))); }
      }
    } catch (e) { if (mounted) { setState(() => messages.add(const Msg('وقع خطأ، عاود جرب.', false))); } } finally { if (mounted) { setState(() => loading = false); } bottom(); saveChat(); }
  }
  Widget modeBtn(String l, int v) { return Expanded(child: InkWell(onTap: () => setState(() => mode = v), child: Container(padding: const EdgeInsets.symmetric(vertical: 14), alignment: Alignment.center, decoration: BoxDecoration(color: mode == v ? const Color(0xFF7C3AED) : Colors.white.withOpacity(0.05), border: Border.all(color: Colors.white12), borderRadius: BorderRadius.circular(20)), child: Text(l, style: const TextStyle(fontWeight: FontWeight.bold))))); }
  Widget provBtn(String l, String v) { return Padding(padding: const EdgeInsets.only(right: 10), child: InkWell(onTap: () => setState(() => aiProvider = v), child: Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), decoration: BoxDecoration(color: aiProvider == v ? const Color(0xFFA855F7) : Colors.white.withOpacity(0.06), borderRadius: BorderRadius.circular(20)), child: Text(l, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))))); }
  @override Widget build(BuildContext c) {
    return Scaffold(backgroundColor: Colors.black, appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text('Hsisa'), actions: [ IconButton(onPressed: () async { setState(() { messages.clear(); messages.add(const Msg('سلام! أنا Hsisa.', false)); }); await saveChat(); }, icon: const Icon(Icons.delete_outline)) ]),
      body: Container(decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF160A33), Color(0xFF07162E), Colors.black])), child: Column(children: [
        Padding(padding: const EdgeInsets.all(16), child: Row(children: [modeBtn('هضرة', 0), const SizedBox(width: 10), modeBtn('صاوب تصويرة', 1), const SizedBox(width: 10), modeBtn('بدل تصويرة', 2)])),
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [provBtn('Auto', 'auto'), provBtn('Gemini', 'gemini'), provBtn('Groq', 'groq'), provBtn('OpenRouter', 'router')])),
        Expanded(child: ListView.builder(controller: scroll, padding: const EdgeInsets.all(20), itemCount: messages.length + (loading ? 1 : 0), itemBuilder: (c, i) {
          if (i == messages.length) { return const Text('Hsisa كيفكر...', style: TextStyle(color: Colors.white70)); }
          final m = messages[i];
          return Align(alignment: m.user ? Alignment.centerRight : Alignment.centerLeft, child: Container(margin: const EdgeInsets.symmetric(vertical: 10), padding: const EdgeInsets.all(16), constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * 0.85), decoration: BoxDecoration(color: m.user ? const Color(0xFF2563EB) : const Color(0xFF1E293B), borderRadius: BorderRadius.circular(24)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m.image != null) ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.memory(m.image!)),
            if (m.image != null) const SizedBox(height: 10),
            SelectableText(m.text, style: const TextStyle(fontSize: 16, height: 1.6)),
            if (!m.user) Row(mainAxisSize: MainAxisSize.min, children: [ TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: m.text)), child: const Text('Copy')), if (m.image != null) TextButton(onPressed: () async { try { await Gal.putImageBytes(m.image!, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}'); } catch (e) { } }, child: const Text('Save')) ]),
          ])));
        })),
        if (selected != null) Row(children: [ Image.file(File(selected!.path), width: 60, height: 60, fit: BoxFit.cover), const Expanded(child: Text('التصويرة واجدة')), IconButton(onPressed: () => setState(() => selected = null), icon: const Icon(Icons.close)) ]),
        SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [
          IconButton.filled(onPressed: () async { final img = await ImagePicker().pickImage(source: ImageSource.gallery); if (img != null) { setState(() { selected = img; mode = 2; }); } }, icon: const Icon(Icons.add_photo_alternate)),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: controller, onSubmitted: (_) => send(), decoration: const InputDecoration(hintText: 'كتب هنا... /hsisa للبلاصة السرية', border: InputBorder.none))),
          IconButton.filled(onPressed: loading ? null : send, icon: const Icon(Icons.send)),
        ]))),
      ])));
  }
}
// ===== GHOSTPAGE - BLASSA SIRYA - PASSWORD himm - MSALHA BLA const =====
class GhostPage extends StatefulWidget { GhostPage({ super.key }); @override State<GhostPage> createState() => _GhostState(); }
class _GhostState extends State<GhostPage> with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7); static const green = Color(0xFF22C55E);
  bool locked = !sessionUnlocked; bool exitMode = false; bool busy = false; bool showIntro = false; bool live = false; bool filesMode = false; bool shift = false; bool xMode = false; bool xKeyboard = false; bool launchMode = false; bool pcMode = sessionUnlocked; bool pcMax = false; bool pcMin = false;
  int introPhase = 0; int pcStage = 5; int reveal = sessionUnlocked ? 5 : 0; int kbMode = 0; int xCounter = 0; int sortMode = 0; double font = 12.5;
  String input = ''; String lockMsg = 'ENTER PASSWORD'; String lastGen = ''; String pendingAction = ''; String wGrey = ''; String wGreen = ''; String searchQuery = ''; String pcWin = ''; String pressedKey = '';
  Offset pcOffset = const Offset(18, 90); bool codeBoxOn = false; bool codeBoxBig = false; DateTime? codeStart; String? bigCode;
  List<dynamic> pending = []; List<dynamic> allApps = []; final cmdHistory = <String>[];
  DateTime now = DateTime.now(); Timer? clockTimer; Timer? xTimer; late final AnimationController globeAnim;
  final scroll = ScrollController(); final xLines = <String>[];
  final players = List.generate(12, (_) => AudioPlayer()); final glass = AudioPlayer(); final tts = FlutterTts();
  Directory? vault; List<String> folders = []; String? openFolder; List<File> vaultFiles = [];
  final lines = sessionUnlocked ? <String>['Ghost Console version 2.0-h', '', 'Type /ch for commands', ''] : <String>[];
  bool checkPw(String t) { return sha256.convert(utf8.encode(t)).toString() == sha256.convert(utf8.encode('himm')).toString(); }
  void playRate(double rate, double volume) { SystemSound.play(rate < 1 ? SystemSoundType.alert : SystemSoundType.click); }
  void keySound() { playRate(1.35, 0.9); }
  void keySoundFor(String k) { HapticFeedback.lightImpact(); playRate(1.15 + ((k.isEmpty ? 0 : k.codeUnitAt(0)) % 8) * 0.07, 0.9); }
  void hsisaSound() { playRate(1.8, 0.6); }
  void sendSound() { playRate(0.75, 1.0); }
  Future<void> shatter() async { glass.stop().then((_) => glass.play(AssetSource('glass.mp3'))).catchError((_) { }); for (var i = 0; i < 8; i++) { HapticFeedback.heavyImpact(); await Future.delayed(const Duration(milliseconds: 110)); } }
  Future<void> loadVault() async {
    final docs = await getApplicationDocumentsDirectory(); vault = Directory('${docs.path}/hsisa_vault'); await vault!.create(recursive: true); await Directory('${vault!.path}/.trash').create(recursive: true); await Directory('${vault!.path}/.secrets').create(recursive: true);
    folders = vault!.listSync().whereType<Directory>().map((d) => d.path.split('/').last).where((f) => !f.startsWith('.') && (searchQuery.isEmpty || f.toLowerCase().contains(searchQuery))).toList()..sort();
    if (openFolder != null) { final dir = Directory('${vault!.path}/$openFolder'); vaultFiles = dir.existsSync() ? dir.listSync().whereType<File>().where((f) => searchQuery.isEmpty || f.path.split('/').last.toLowerCase().contains(searchQuery)).toList() : []; if (sortMode == 0) { vaultFiles.sort((a, b) => a.path.compareTo(b.path)); } else if (sortMode == 1) { vaultFiles.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified)); } else { vaultFiles.sort((a, b) => b.lengthSync().compareTo(a.lengthSync())); } }
    if (mounted) { setState(() { }); }
  }
  @override void initState() { super.initState(); globeAnim = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat(); loadVault(); if (sessionUnlocked) { InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true).then((a) { if (mounted) { setState(() => allApps = a); } }).catchError((_) { }); } clockTimer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted && !showIntro) { setState(() => now = DateTime.now()); } }); }
  @override void dispose() { clockTimer?.cancel(); xTimer?.cancel(); globeAnim.dispose(); scroll.dispose(); tts.stop(); for (final p in players) { p.dispose(); } glass.dispose(); super.dispose(); }
  Widget movingMap(double s) { return RepaintBoundary(child: AnimatedBuilder(animation: globeAnim, builder: (c, _) => CustomPaint(size: Size(s, s), painter: RadarPainter(globeAnim.value)))); }
  void toggleX() {
    if (xMode) { xTimer?.cancel(); setState(() { xMode = false; xKeyboard = false; }); add('X MODE :: OFF'); return; }
    setState(() { xMode = true; xKeyboard = false; xLines.clear(); });
    final rnd = Random(); const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 120), (_) { if (!mounted || !xMode) { return; } setState(() { for (var i = 0; i < 16; i++) { xCounter++; xLines.add('${xCounter.toRadixString(16).padLeft(6, '0')} ${List.generate(92, (_) => chars[rnd.nextInt(chars.length)]).join()}'); } if (xLines.length > 220) { xLines.removeRange(0, xLines.length - 220); } }); });
  }
  void add(String t) { addMany([t]); }
  void addMany(List<String> ls) { setState(() { lines.addAll(ls); if (lines.length > 900) { lines.removeRange(0, lines.length - 900); } }); WidgetsBinding.instance.addPostFrameCallback((_) { if (scroll.hasClients) { scroll.jumpTo(scroll.position.maxScrollExtent); } }); }
  void updateLive() { if (locked || filesMode) { return; } final l = 'ghost@hsisa:~\$ $input▌'; setState(() { if (live && lines.isNotEmpty) { lines[lines.length - 1] = l; } else { lines.add(l); live = true; } }); }
  void removeLive() { if (live && lines.isNotEmpty) { setState(() => lines.removeLast()); } live = false; }
  Future<void> typeOut(List<String> ls) async { for (final line in ls) { if (!mounted) { return; } if (line.isEmpty || line.length > 70) { add(line); continue; } add(''); for (var i = 1; i <= line.length; i++) { if (!mounted) { return; } setState(() => lines[lines.length - 1] = line.substring(0, i)); await Future.delayed(const Duration(milliseconds: 14)); } await Future.delayed(const Duration(milliseconds: 90)); } }
  void press(String k) {
    if (busy || showIntro) { return; }
    keySoundFor(k); setState(() => pressedKey = k); Future.delayed(const Duration(milliseconds: 130), () { if (mounted && pressedKey == k) { setState(() => pressedKey = ''); } });
    if (k == '⌫') { if (input.isNotEmpty) { setState(() => input = input.substring(0, input.length - 1)); } }
    else if (k == 'SPACE') { setState(() => input += ' '); }
    else if (k == '⇧') { setState(() => shift = !shift); return; }
    else if (k == '123') { setState(() => kbMode = 1); return; }
    else if (k == '#+=') { setState(() => kbMode = 2); return; }
    else if (k == 'ABC') { setState(() => kbMode = 0); return; }
    else { setState(() => input += shift && kbMode == 0 ? k.toUpperCase() : k); }
    updateLive();
  }
  Future<void> speak() async { final h = DateTime.now().hour; try { await tts.setLanguage('en-US'); await tts.setPitch(0.7); await tts.setSpeechRate(0.45); await tts.speak('Access granted. Welcome back, Hsisa. ${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}.'); } catch (e) { } }
  Future<void> startReveal() async {
    speak(); if (mounted) { setState(() { reveal = 5; pcMode = true; pcStage = 0; }); } keySound(); await Future.delayed(const Duration(milliseconds: 650)); if (!mounted) { return; } setState(() => pcStage = 1); keySound(); await Future.delayed(const Duration(milliseconds: 750)); if (!mounted) { return; } setState(() => pcStage = 2); sendSound(); await Future.delayed(const Duration(milliseconds: 650)); if (!mounted) { return; } setState(() => pcStage = 3); keySound(); await Future.delayed(const Duration(milliseconds: 450)); if (!mounted) { return; } setState(() => pcStage = 4); keySound(); await Future.delayed(const Duration(milliseconds: 450)); if (!mounted) { return; } setState(() => pcStage = 5); sendSound();
    final h = now.hour; await typeOut(['HSISA-UI', 'Access granted.', '${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}, hsisa', 'System online :: secure channel', 'Apps loaded :: ${allApps.length}', 'Type /ch for commands', '']);
  }
  Future<void> playIntro() async {
    setState(() { showIntro = true; introPhase = 0; reveal = 0; wGrey = ''; wGreen = ''; });
    for (var i = 0; i < 14; i++) { if (!mounted) { return; } playRate(0.65, 0.5); await Future.delayed(const Duration(milliseconds: 140)); }
    if (!mounted) { return; } setState(() => introPhase = 2);
    const grey = 'HSISA-UI online hsisa'; for (var i = 1; i <= grey.length; i++) { if (!mounted) { return; } setState(() => wGrey = grey.substring(0, i)); await Future.delayed(const Duration(milliseconds: 30)); }
    await Future.delayed(const Duration(milliseconds: 120)); const gr = 'system online'; for (var i = 1; i <= gr.length; i++) { if (!mounted) { return; } setState(() => wGreen = gr.substring(0, i)); await Future.delayed(const Duration(milliseconds: 30)); }
    await Future.delayed(const Duration(milliseconds: 250)); if (!mounted) { return; } setState(() => introPhase = 3); shatter(); await Future.delayed(const Duration(milliseconds: 1100)); if (mounted) { setState(() => showIntro = false); } await startReveal();
  }
  Future<void> submit() async {
    sendSound(); final text = input.trim(); setState(() => input = '');
    if (!locked) { removeLive(); await runCommand(text); return; }
    if (!checkPw(text)) { HapticFeedback.heavyImpact(); setState(() => lockMsg = 'ACCESS DENIED // TRY AGAIN'); return; }
    if (exitMode) { ghostArmed = false; sessionUnlocked = false; try { await home.invokeMethod('openHomeSettings'); } catch (e) { } if (mounted) { Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const ChatPage()), (r) => false); } return; }
    var isHome = false; try { isHome = await home.invokeMethod<bool>('requestHome') ?? false; } catch (e) { }
    if (!isHome) { setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME'); return; }
    ghostArmed = true; sessionUnlocked = true; setState(() { locked = false; showIntro = true; introPhase = 0; reveal = 0; }); try { allApps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true); } catch (e) { } await playIntro();
  }
  Future<void> launchApp(dynamic app) async {
    if (busy) { add('BUSY :: tsanna chwiya'); return; }
    keySound(); removeLive(); setState(() { busy = true; filesMode = false; xMode = false; xKeyboard = false; launchMode = true; pcMode = false; }); xTimer?.cancel();
    final rnd = Random(); String hex(int n) { return List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join(); }
    add('----- LAUNCH SEQUENCE :: ${app.name} ----- ${hex(16)}');
    for (var i = 0; i < 28; i++) { if (!mounted) { return; } addMany(List.generate(7, (_) => 'handshake 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} token ${hex(18)} :: OK')); await Future.delayed(const Duration(milliseconds: 45)); }
    try { await home.invokeMethod('allowOnce', { 'package': app.packageName }); } catch (e) { }
    var opened = false; try { opened = await home.invokeMethod<bool>('launch', { 'package': app.packageName }) ?? false; } catch (e) { add('LAUNCH ERROR :: $e'); }
    if (!opened) { try { await InstalledApps.startApp(app.packageName); opened = true; add('OPENED :: ${app.name}'); } catch (e) { add('MA T7ALCH :: ${app.name} $e'); } } else { add('OPENED :: ${app.name}'); }
    if (mounted) { setState(() { busy = false; launchMode = false; pcMode = true; pcStage = 5; }); }
  }
  List<dynamic> findApps(String code) {
    code = code.toLowerCase().replaceAll(' ', '');
    const alias = { 'tk': ['tiktok', 'musically'], 'wp': ['whatsapp'], 'im': ['instagram'], 'yt': ['youtube'], 'fb': ['facebook'], 'tg': ['telegram'], 'sc': ['snapchat'], 'gm': ['gmail'], 'gc': ['chrome'], 'tm': ['termux'], 'nf': ['netflix'], 'sp': ['spotify'], 'dc': ['discord'], 'cm': ['camera'], 'gl': ['gallery', 'photos'], 'cl': ['calculator'], 'ck': ['clock'], 'st': ['settings'], 'ph': ['phone'], 'ms': ['messages'], 'mp': ['maps'], 'dr': ['drive'], 'ps': ['playstore', 'googleplay'] };
    final keys = alias[code] ?? [code];
    int score(dynamic a) { final n = a.name.toLowerCase().replaceAll(' ', ''); final p = a.packageName.toLowerCase(); var s = 0; for (final k in keys) { if (n == k) { s += 100; } if (n.startsWith(k)) { s += 80; } if (n.contains(k)) { s += 60; } if (p.contains(k)) { s += 40; } } if (code.length >= 2 && n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[code.length - 1]) { s += 30; } return s; }
    final scored = allApps.map((a) => [score(a), a]).where((e) => (e[0] as int) > 0).toList()..sort((a, b) => (b[0] as int).compareTo(a[0] as int));
    if (scored.isEmpty) { return []; } final best = scored.first[0] as int; return scored.where((e) => (e[0] as int) >= best - 10).map((e) => e[1]).take(12).toList();
  }
  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lp = []; try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (e) { }
    final pkgs = lp.map((e) => e.toString()).toList();
    if (pkgs.contains(app.packageName)) { pkgs.remove(app.packageName); add('UNLOCKED :: ${app.name}'); } else { pkgs.add(app.packageName); add('LOCKED :: ${app.name}'); try { await home.invokeMethod('openAccessibility'); } catch (e) { } }
    try { await home.invokeMethod('setLocked', { 'packages': pkgs }); } catch (e) { }
  }
  void choose(List<dynamic> f, String a) { pending = f; pendingAction = a; add('Found ${f.length} apps, type number:'); for (var i = 0; i < f.length; i++) { add('${i + 1}. ${f[i].name}'); } }
  Future<bool> loadApps() async { try { allApps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true); } catch (e) { add('ERROR apps: $e'); return false; } return allApps.isNotEmpty; }
  Future<void> runCommand(String raw) async {
    var text = raw.trim(); var lower = text.toLowerCase(); if (lower.startsWith('/')) { text = text.substring(1); lower = lower.substring(1); } if (text.isEmpty) { return; }
    if (lower == 'video cod' || lower == 'video' || lower == 'vc') { Navigator.push(context, MaterialPageRoute(builder: (_) => const VideoCodPage())); return; }
    if (lower == 'sign' || lower == 'ichara' || lower == 'loughat ichara') { Navigator.push(context, MaterialPageRoute(builder: (_) => const SignPage())); return; }
    if (text == '&&&') { final docs = await getApplicationDocumentsDirectory(); await Directory('${docs.path}/hsisa_vault/.secrets').create(recursive: true); setState(() => openFolder = '.secrets'); if (pcMode) { setState(() => pcWin = 'Files'); } else { setState(() => filesMode = true); } await loadVault(); keySound(); return; }
    if (lower == 'sawt') { add('SAWT TEST ::'); keySound(); await Future.delayed(const Duration(milliseconds: 350)); sendSound(); await Future.delayed(const Duration(milliseconds: 450)); hsisaSound(); add('Ila sma3ti aswat ra khdam'); return; }
    cmdHistory.remove('/$text'); cmdHistory.insert(0, '/$text'); if (cmdHistory.length > 20) { cmdHistory.removeLast(); }
    if (lower == 'x') { setState(() => pcMode = false); toggleX(); return; }
    if (lower == 'pc') { await loadApps(); setState(() { pcMode = true; pcStage = 5; }); keySound(); return; }
    if (lower == 'clip') { final d = await Clipboard.getData('text/plain'); add('CLIPBOARD :: ${d?.text ?? 'khawi'}'); return; }
    if (pending.isNotEmpty) { final n = int.tryParse(text); if (n != null && n >= 1 && n <= pending.length) { final app = pending[n - 1]; final act = pendingAction; pending = []; pendingAction = ''; if (act == 'lock') { await toggleLock(app); } else { await launchApp(app); } return; } pending = []; pendingAction = ''; }
    const exact = { 'k': 'hsisa/', 'ch': 'help', 'ms': 'clear', 'c': 'copy', 'kh': 'khr', 'd': 'flash', 'b': 'sys', 'kt': 'notes', 'md': '9fal list', 'a': 'apps', 'h': 'hal', 'sk': 'sakat' };
    if (exact.containsKey(lower)) { text = exact[lower]!; lower = text; }
    if (lower == 'hsisa/' || lower == 'hsisa') { setState(() { pcMode = false; filesMode = !filesMode; openFolder = null; }); keySound(); if (filesMode) { await loadVault(); } return; }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') { addMany(['/pc PC, /k files, /f im open, /sawt test sawt', '/video cod VIDEO COD, /sign loughat ichara', '/s wp lock, /x code, /md locked, /h unlock, /d flash, /sk silent', '/b battery, /a apps, /n note, /kt notes, /clip']); return; }
    if (lower == 'clear') { setState(() => lines.clear()); live = false; return; }
    if (lower == 'copy') { if (lastGen.isEmpty) { add('Nothing to copy'); } else { await Clipboard.setData(ClipboardData(text: lastGen)); add('COPIED'); } return; }
    if (lower == 'khr') { sessionUnlocked = false; setState(() { locked = true; exitMode = true; lockMsg = 'ENTER EXIT CODE'; filesMode = false; xMode = false; pcMode = false; }); xTimer?.cancel(); return; }
    if (lower == 'flash') { var on = false; try { on = await home.invokeMethod<bool>('flash') ?? false; } catch (e) { } add(on ? 'FLASH :: ON' : 'FLASH :: OFF'); return; }
    if (lower == 'sakat') { var s = false; try { s = await home.invokeMethod<bool>('sakat') ?? false; } catch (e) { } add(s ? 'SILENT :: ON' : 'SILENT :: OFF'); return; }
    if (lower == 'sys') { var level = -1; try { level = await Battery().batteryLevel; } catch (e) { } addMany(['BATTERY :: $level%', 'APPS :: ${allApps.length}']); return; }
    if (lower.startsWith('note ')) { try { await home.invokeMethod('noteAdd', { 'note': text.substring(5).trim() }); add('NOTE SAVED'); } catch (e) { add('ERROR note: $e'); } return; }
    if (lower == 'notes') { var n = ''; try { n = await home.invokeMethod<String>('notesGet') ?? ''; } catch (e) { } if (n.trim().isEmpty) { add('No notes'); } else { lastGen = n; addMany(n.trim().split('\n')); } return; }
    if (lower == 'hal') { try { await home.invokeMethod('setLocked', { 'packages': <String>[] }); } catch (e) { } add('ALL APPS UNLOCKED'); return; }
    if (lower.startsWith('hder ') || lower.startsWith('comment ')) { final isCode = lower.startsWith('comment '); setState(() => busy = true); add('HSISA AI :: thinking...'); final o = await aiText(text.substring(text.indexOf(' ') + 1).trim(), system: isCode ? 'Reply with ONLY complete code.' : 'أنت Hsisa داخل terminal. جاوب بالدارجة إلا هضر معاك بالدارجة.', tokens: isCode ? 3000 : 500); if (o == null) { add('ERROR: server busy'); } else { if (isCode) { lastGen = o; } await typeOut(o.split('\n')); } if (mounted) { setState(() => busy = false); } return; }
    if (!await loadApps()) { return; }
    if (lower == 'apps') { add('APPS :: ${allApps.length}'); await typeOut(allApps.map((a) => a.name.toString()).toList()); return; }
    if (lower == '9fal list') { List<dynamic> lp = []; try { lp = await home.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (e) { } if (lp.isEmpty) { add('No locked apps'); } for (final pkg in lp) { final a = allApps.where((x) => x.packageName == pkg).toList(); add('${a.isEmpty ? pkg : a.first.name}'); } return; }
    if (lower.startsWith('9fal')) { final code = lower.substring(4).trim(); if (code.length < 2) { return; } final f = findApps(code); if (f.isEmpty) { add('No app'); return; } if (f.length > 1) { choose(f, 'lock'); return; } await toggleLock(f.first); return; }
    if (lower.startsWith('play go')) { final code = lower.substring(7).trim(); if (code.isEmpty) { return; } final f = findApps(code); add('L9IT ${f.length} :: ${f.map((a) => a.name).join(', ')}'); if (f.isEmpty) { return; } if (f.length > 1) { choose(f, 'open'); return; } await launchApp(f.first); return; }
    final f = findApps(lower); if (f.isEmpty) { add('App not found: $lower'); return; } if (f.length > 1) { choose(f, 'open'); return; } await launchApp(f.first);
  }
  Widget chip(String l, VoidCallback fn) { return Padding(padding: const EdgeInsets.only(right: 12), child: InkWell(onTap: fn, child: Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10), decoration: BoxDecoration(color: Colors.white.withOpacity(0.06), border: Border.all(color: (pcMode ? Colors.white : purple).withOpacity(0.8)), borderRadius: BorderRadius.circular(22)), child: Text(l, style: const TextStyle(color: Colors.white, fontFamily: 'monospace'))))); }
  Widget systemResult() {
    final q = input.trim().toLowerCase(); const cmds = ['/pc', '/k', '/f ', '/s ', '/x', '/md', '/h', '/d', '/b', '/a', '/ch', '/sawt', '/video cod', '/sign']; final cs = q.startsWith('/') ? cmds.where((c) => c.startsWith(q)).toList() : (pcMode ? cmds : <String>[]);
    return SizedBox(height: 48, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), children: [ if (cs.isNotEmpty) for (final c in cs) chip(c.trim(), () { keySound(); setState(() => input = c); updateLive(); }) else for (final h in cmdHistory.take(8)) chip(h, () { keySound(); setState(() => input = h); updateLive(); }) ]));
  }
  Widget kbKey(String k, { int flex = 1, bool accent = false }) { final p = pressedKey == k; return Expanded(flex: flex, child: Padding(padding: const EdgeInsets.all(4), child: GestureDetector(onTapDown: (_) => press(k), child: AnimatedContainer(duration: const Duration(milliseconds: 90), height: pcMode ? 56 : 54, alignment: Alignment.center, decoration: BoxDecoration(color: p ? Colors.white : (pcMode ? (accent ? Colors.white.withOpacity(0.18) : const Color(0xFF111111)) : (accent ? purple.withOpacity(0.35) : const Color(0xFF141B2D))), border: Border.all(color: p ? Colors.white : (pcMode ? Colors.white38 : purple.withOpacity(0.55)), width: p ? 1.6 : 1), borderRadius: BorderRadius.circular(pcMode ? 4 : 12)), child: Text(k == 'SPACE' ? '' : (shift && kbMode == 0 && k.length == 1 ? k.toUpperCase() : k), style: TextStyle(color: p ? Colors.black : Colors.white, fontFamily: 'monospace', fontSize: pcMode ? 14 : 16, fontWeight: FontWeight.bold)))))); }
  Widget keyboard() {
    const letters = [ ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'], ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'], ['z', 'x', 'c', 'v', 'b', 'n', 'm'] ];
    const nums = [ ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'], ['@', '#', '\$', '%', '&', '-', '+', '(', ')'], ['*', '"', "'", ':', ';', '!', '?'] ];
    const syms = [ ['~', '`', '|', '•', '√', 'π', '÷', '×', '§', '∆'], ['€', '£', '¥', '¢', '^', '°', '=', '{', '}'], ['\\', '<', '>', '_', '[', ']'] ];
    final rows = kbMode == 0 ? letters : kbMode == 1 ? nums : syms;
    return Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(8, 10, 8, 12), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [for (final k in rows[0]) kbKey(k)]),
      Row(children: [const SizedBox(width: 14), for (final k in rows[1]) kbKey(k), const SizedBox(width: 14)]),
      Row(children: [kbKey(kbMode == 0 ? '⇧' : kbMode == 1 ? '#+=' : '123', flex: 15, accent: true), for (final k in rows[2]) kbKey(k, flex: 10), kbKey('⌫', flex: 15, accent: true)]),
      Row(children: [kbKey(kbMode == 0 ? '123' : 'ABC', flex: 2, accent: true), kbKey(','), kbKey('SPACE', flex: 5), kbKey('.'), kbKey('/'), kbKey('_')]),
    ]));
  }
  Widget lockScreen() {
    const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']; const days = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];
    return Container(decoration: const BoxDecoration(gradient: RadialGradient(center: Alignment(0, -0.35), radius: 1.2, colors: [Color(0xFF1B0B3D), Color(0xFF04122B), Colors.black])), child: Stack(children: [
      Center(child: Opacity(opacity: 0.42, child: movingMap(330))),
      Center(child: Container(margin: const EdgeInsets.symmetric(horizontal: 28), padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 32), decoration: BoxDecoration(color: Colors.black.withOpacity(0.38), border: Border.all(color: purple.withOpacity(0.45)), borderRadius: BorderRadius.circular(32)), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 58, fontWeight: FontWeight.bold, letterSpacing: 3)),
        Text('${days[now.weekday - 1]} ${now.day} ${months[now.month - 1]}', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14, letterSpacing: 3)),
        const SizedBox(height: 34), Text(lockMsg, textAlign: TextAlign.center, style: TextStyle(color: lockMsg.startsWith('ACCESS DENIED') ? Colors.redAccent : purple, fontFamily: 'monospace', fontSize: 13, letterSpacing: 2)), const SizedBox(height: 18),
        Text(input.isEmpty ? '· · · · · · ·' : '•' * input.length, style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 6)),
      ]))),
    ]));
  }
  Widget filesScreen() {
    return Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(18, 48, 18, 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(openFolder == null ? 'hsisa/' : 'hsisa/$openFolder/', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.bold)), const SizedBox(height: 14),
      if (openFolder != null) InkWell(onTap: () { setState(() => openFolder = null); loadVault(); }, child: Text('.. رجوع', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 16))), const SizedBox(height: 14),
      Expanded(child: openFolder == null ? ListView(children: [ for (final f in folders) ListTile(dense: true, leading: Icon(Icons.folder, color: purple), title: Text(f, style: const TextStyle(color: Colors.white, fontFamily: 'monospace')), onTap: () { setState(() => openFolder = f); loadVault(); }) ]) : ListView(children: [ for (final file in vaultFiles) ListTile(dense: true, leading: Icon(Icons.description, color: purple), title: Text(file.path.split('/').last, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12))) ])),
    ]));
  }
  Widget fullLines(List<String> src, Color color, double size) {
    return LayoutBuilder(builder: (c, box) { final count = max(10, (box.maxHeight / (size * 1.25)).ceil() + 2); final shown = src.length > count ? src.sublist(src.length - count) : src; return Container(color: Colors.black, alignment: Alignment.topLeft, child: Directionality(textDirection: TextDirection.ltr, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [ for (final l in shown) Text(l.isEmpty ? ' ' : l, maxLines: 1, softWrap: false, overflow: TextOverflow.clip, textDirection: TextDirection.ltr, style: TextStyle(color: color, fontFamily: 'monospace', fontSize: size, height: 1.35)) ]))); });
  }
  Widget introScreen() {
    if (introPhase == 3) { return TweenAnimationBuilder<double>(tween: Tween(begin: 0, end: 1), duration: const Duration(milliseconds: 1100), builder: (c, t, _) => Container(color: Colors.black, child: CustomPaint(size: Size.infinite, painter: ShatterPainter(t)))); }
    if (introPhase == 2) { return Container(color: Colors.black, alignment: Alignment.center, child: Directionality(textDirection: TextDirection.ltr, child: Column(mainAxisSize: MainAxisSize.min, children: [ Container(padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12), decoration: BoxDecoration(border: Border.all(color: Colors.white)), child: Text(wGrey, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 22, fontWeight: FontWeight.bold))), const SizedBox(height: 16), Text(wGreen, style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 17)) ]))); }
    return AnimatedBuilder(animation: globeAnim, builder: (c, _) => RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: MatrixPainter(globeAnim.value))));
  }
  void onBack() {
    if (codeBoxOn && codeBoxBig) { setState(() => codeBoxBig = false); keySound(); return; }
    if (pcMode) { setState(() => pcMode = false); return; }
    if (xMode) { toggleX(); return; }
    if (filesMode) { if (openFolder != null) { setState(() => openFolder = null); loadVault(); } else { setState(() => filesMode = false); } }
  }
  @override Widget build(BuildContext c) {
    Widget page;
    if (pcMode && !locked && !showIntro) { page = Scaffold(backgroundColor: Colors.black, body: SafeArea(child: Column(children: [ Container(height: 36, padding: const EdgeInsets.symmetric(horizontal: 14), child: Row(children: [ Text('${now.hour}:${now.minute}', style: const TextStyle(color: Colors.white, fontFamily: 'monospace')), const Spacer(), const Text('HSISA-UI', style: TextStyle(color: Colors.white, fontFamily: 'monospace', fontWeight: FontWeight.bold)) ])), Expanded(child: Directionality(textDirection: TextDirection.ltr, child: ListView.builder(controller: scroll, padding: const EdgeInsets.all(12), itemCount: lines.length, itemBuilder: (cc, i) { final l = lines[i]; return Text(l.isEmpty ? ' ' : l, textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12)); }))), systemResult(), Row(children: [ Expanded(child: keyboard()), SizedBox(width: 68, height: 222, child: InkWell(onTap: submit, child: Container(alignment: Alignment.center, color: purple.withOpacity(0.35), child: const Text('⏎', style: TextStyle(color: Colors.white, fontSize: 28)))) ) ]) ]))); }
    else if (xMode) { page = Scaffold(backgroundColor: Colors.black, body: Column(children: [ Expanded(child: GestureDetector(onTap: () => setState(() => xKeyboard = !xKeyboard), child: fullLines(xLines, green, 9))), if (xKeyboard) ...[ Container(width: double.infinity, color: Colors.black, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Text('ghost@hsisa:~\$ $input▌', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15))), Row(children: [ Expanded(child: keyboard()), SizedBox(width: 68, height: 222, child: InkWell(onTap: submit, child: Container(alignment: Alignment.center, color: purple.withOpacity(0.25), child: Text('⏎', style: TextStyle(color: purple, fontSize: 26)))) ) ]) ] ])); }
    else { page = Scaffold(backgroundColor: Colors.black, body: Column(children: [
      Expanded(child: showIntro ? introScreen() : locked ? lockScreen() : filesMode ? filesScreen() : Column(children: [ Expanded(child: Directionality(textDirection: TextDirection.ltr, child: ListView.builder(controller: scroll, padding: const EdgeInsets.symmetric(horizontal: 16), itemCount: lines.length, itemBuilder: (cc, i) { final l = lines[i]; return Text(l.isEmpty ? ' ' : l, textDirection: TextDirection.ltr, style: TextStyle(color: l.contains('ERROR') ? Colors.redAccent : l.startsWith('ghost@') ? purple : Colors.white, fontFamily: 'monospace', fontSize: font, height: 1.5)); }))) ])),
      if (!showIntro && !locked && !filesMode) systemResult(),
      if (!showIntro) Container(width: double.infinity, margin: const EdgeInsets.all(14), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), decoration: BoxDecoration(color: Colors.black, border: Border.all(color: purple.withOpacity(0.45)), borderRadius: BorderRadius.circular(18)), child: Text(locked ? '' : 'ghost@hsisa:~\$ $input▌', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15, fontWeight: FontWeight.bold))),
      if (!showIntro) Row(children: [ Expanded(child: keyboard()), SizedBox(width: 68, height: 222, child: InkWell(onTap: submit, child: Container(alignment: Alignment.center, color: purple.withOpacity(0.35), child: Text('⏎', style: TextStyle(color: purple, fontSize: 28, fontWeight: FontWeight.bold)))) ) ]),
      if (locked) const SizedBox(height: 42),
    ])); }
    return PopScope(canPop: false, onPopInvokedWithResult: (didPop, result) { if (!didPop) { onBack(); } }, child: page);
  }
}
const continents = <List<List<double>>>[
  [[-168, 66], [-140, 70], [-110, 68], [-85, 66], [-65, 50], [-70, 42], [-80, 32], [-90, 29], [-97, 22], [-90, 21], [-83, 9], [-97, 16], [-110, 24], [-122, 37], [-145, 60], [-165, 60]],
  [[-79, 9], [-64, 10], [-44, -3], [-40, -22], [-58, -39], [-68, -54], [-73, -37], [-80, -5], [-77, 4]],
  [[-17, 15], [-9, 31], [10, 37], [25, 32], [35, 24], [48, 11], [40, -15], [28, -33], [15, -27], [9, -1], [-8, 4]],
  [[-9, 43], [10, 44], [20, 32], [35, 24], [50, 24], [60, 55], [85, 50], [110, 52], [135, 45], [120, 25], [100, 7], [80, 13], [55, 17], [35, 28], [12, 44], [5, 58], [25, 71], [60, 69], [105, 77], [150, 70], [178, 66], [142, 45]],
  [[113, -22], [118, -35], [135, -33], [150, -37], [151, -24], [142, -11], [130, -12], [118, -20]],
];
class MatrixPainter extends CustomPainter {
  final double t; MatrixPainter(this.t);
  static bool insideSkull(double x, double y) {
    final cranium = (x * x) / 0.64 + ((y + 0.20) * (y + 0.20)) / 0.5476 <= 1;
    final jaw = (x * x) / 0.25 + ((y - 0.48) * (y - 0.48)) / 0.1936 <= 1;
    if (!cranium && !jaw) { return false; }
    if (((x + 0.35) * (x + 0.35) + (y - 0.08) * (y - 0.08)) < 0.0441) { return false; }
    if (((x - 0.35) * (x - 0.35) + (y - 0.08) * (y - 0.08)) < 0.0441) { return false; }
    return true;
  }
  @override void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    const cell = 14.0; final cols = (size.width / cell).ceil(); final rows = (size.height / cell).ceil(); final frame = (t * 180).floor();
    for (var col = 0; col < cols; col++) {
      for (var stream = 0; stream < 2; stream++) {
        if (stream == 1 && col % 2 == 1) { continue; }
        final speed = 2 + ((col + stream * 3) * 7) % 4;
        final head = ((frame * speed ~/ 3) + (col * 37) + (stream * rows ~/ 2)) % (rows + 24) - 12;
        for (var trail = 0; trail < 20; trail++) {
          final row = head - trail; if (row < 0 || row >= rows) { continue; }
          final ch = ((col * 73856093) ^ (row * 19349663) ^ ((frame ~/ 2) * 83492791)) % 2 == 0 ? '0' : '1';
          final tp = TextPainter(text: TextSpan(text: ch, style: TextStyle(color: trail == 0 ? Colors.white : trail < 4 ? const Color(0xFF00CC33) : const Color(0xFF005C17), fontFamily: 'monospace', fontSize: 10, fontWeight: FontWeight.bold)), textDirection: TextDirection.ltr)..layout();
          tp.paint(canvas, Offset(col * cell, row * cell));
        }
      }
    }
    final skullW = min(size.width * 0.80, size.height * 0.52); final skullH = skullW * 1.12; final startX = (size.width - skullW) / 2; final startY = (size.height - skullH) / 2;
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), skullW * 0.58, Paint()..color = const Color(0xFF00FF41).withOpacity(0.10)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 42));
    const step = 9.0; final nx = (skullW / step).ceil(); final ny = (skullH / step).ceil();
    for (var gy = 0; gy < ny; gy++) { for (var gx = 0; gx < nx; gx++) { final x = (gx / nx) * 2 - 1; final y = (gy / ny) * 2 - 1; if (!insideSkull(x, y)) { continue; } final ch = ((gx * 31 + gy * 17 + frame ~/ 5) % 2 == 0) ? '0' : '1'; final tp = TextPainter(text: TextSpan(text: ch, style: const TextStyle(color: Color(0xFF9DFFB0), fontFamily: 'monospace', fontSize: 7, fontWeight: FontWeight.bold)), textDirection: TextDirection.ltr)..layout(); tp.paint(canvas, Offset(startX + gx * step, startY + gy * step)); } }
  }
  @override bool shouldRepaint(MatrixPainter o) { return o.t != t; }
}
class ClockPainter extends CustomPainter {
  final DateTime now; final Color color; ClockPainter(this.now, this.color);
  @override void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2); final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.5);
    for (var i = 0; i < 60; i++) { final a = i * pi / 30; final big = i % 5 == 0; canvas.drawLine(c + Offset(cos(a) * r * (big ? 0.84 : 0.9), sin(a) * r * (big ? 0.84 : 0.9)), c + Offset(cos(a) * r * 0.97, sin(a) * r * 0.97), Paint()..color = big ? Colors.white : color..strokeWidth = big ? 2 : 1); }
    final sec = now.second / 60 * 2 * pi - pi / 2; canvas.drawLine(c, c + Offset(cos(sec) * r * 0.72, sin(sec) * r * 0.72), Paint()..color = color..strokeWidth = 2); canvas.drawCircle(c, 3, Paint()..color = color);
  }
  @override bool shouldRepaint(ClockPainter o) { return o.now != now; }
}
class RadarPainter extends CustomPainter {
  final double t; RadarPainter(this.t);
  static const cities = [[-7.6, 33.6], [2.3, 48.8], [0.0, 51.5], [-74.0, 40.7], [-118.2, 34.0], [-46.6, -23.5], [3.4, 6.5], [31.2, 30.0], [72.8, 19.0], [103.8, 1.3], [116.4, 39.9], [139.7, 35.7], [37.6, 55.7]];
  static const links = [[0, 1], [0, 6], [1, 2], [1, 12], [2, 3], [3, 4], [3, 5], [6, 7], [7, 8], [8, 9], [9, 10], [10, 11], [1, 7], [0, 3]];
  static bool inside(double lon, double lat, List<List<double>> poly) { var result = false; for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) { final xi = poly[i][0]; final yi = poly[i][1]; final xj = poly[j][0]; final yj = poly[j][1]; if (((yi > lat) != (yj > lat)) && (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi)) { result = !result; } } return result; }
  @override void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2); final r = size.width / 2; const blue = Color(0xFF38BDF8); const gold = Color(0xFFFFC46B);
    canvas.drawCircle(c, r * 1.05, Paint()..color = blue.withOpacity(0.28)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16));
    canvas.drawCircle(c, r, Paint()..shader = RadialGradient(center: const Alignment(-0.45, -0.55), radius: 1.2, colors: [const Color(0xFF0B3D91), const Color(0xFF062A5E), const Color(0xFF020B1F)]).createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.save(); canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r))); final lon0 = t * 360;
    double diff(double lon) { var d = (lon - lon0) % 360; if (d > 180) { d -= 360; } if (d < -180) { d += 360; } return d; }
    Offset proj(double lon, double lat) { final d = diff(lon); return Offset(c.dx + sin(d * pi / 180) * cos(lat * pi / 180) * r, c.dy - sin(lat * pi / 180) * r); }
    bool vis(double lon) { return diff(lon).abs() < 88; }
    for (final poly in continents) { final path = Path(); var started = false; for (final pt in poly) { if (diff(pt[0]).abs() >= 90) { started = false; continue; } final o = proj(pt[0], pt[1]); if (!started) { path.moveTo(o.dx, o.dy); started = true; } else { path.lineTo(o.dx, o.dy); } } canvas.drawPath(path, Paint()..color = const Color(0xFF0A1E3A).withOpacity(0.85)..style = PaintingStyle.fill); canvas.drawPath(path, Paint()..color = gold.withOpacity(0.8)..style = PaintingStyle.stroke..strokeWidth = 1.1); }
    final rnd = Random(7); for (var i = 0; i < 120; i++) { final lon = -180 + rnd.nextDouble() * 360; final lat = -55 + rnd.nextDouble() * 130; if (!vis(lon)) { continue; } var ok = false; for (final poly in continents) { if (inside(lon, lat, poly)) { ok = true; break; } } if (ok) { canvas.drawCircle(proj(lon, lat), 1.2, Paint()..color = gold.withOpacity(0.9)); } }
    for (final link in links) { final a = cities[link[0]]; final b = cities[link[1]]; if (!vis(a[0]) || !vis(b[0])) { continue; } if ((a[0] - b[0]).abs() > 170) { continue; } final pa = proj(a[0], a[1]); final pb = proj(b[0], b[1]); final mid = Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2); final ctrl = c + (mid - c) * 1.22; canvas.drawPath(Path()..moveTo(pa.dx, pa.dy)..quadraticBezierTo(ctrl.dx, ctrl.dy, pb.dx, pb.dy), Paint()..color = blue.withOpacity(0.55)..style = PaintingStyle.stroke..strokeWidth = 0.9); }
    for (final city in cities) { if (!vis(city[0])) { continue; } canvas.drawCircle(proj(city[0], city[1]), 1.8, Paint()..color = Colors.white); }
    canvas.restore(); canvas.drawCircle(c, r, Paint()..color = blue.withOpacity(0.9)..style = PaintingStyle.stroke..strokeWidth = 1.6);
  }
  @override bool shouldRepaint(RadarPainter o) { return o.t != t; }
}
class ArcPainter extends CustomPainter {
  final double part; ArcPainter(this.part);
  @override void paint(Canvas canvas, Size size) { final rect = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8); canvas.drawArc(rect, 0, 2 * pi, false, Paint()..color = const Color(0xFF29B6F6).withOpacity(0.2)..style = PaintingStyle.stroke..strokeWidth = 5); canvas.drawArc(rect, -pi / 2, 2 * pi * part, false, Paint()..color = const Color(0xFF29B6F6)..style = PaintingStyle.stroke..strokeWidth = 5..strokeCap = StrokeCap.round); }
  @override bool shouldRepaint(ArcPainter o) { return o.part != part; }
}
class ShatterPainter extends CustomPainter {
  final double t; ShatterPainter(this.t);
  @override void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    final c = Offset(size.width / 2, size.height / 2); final maxR = sqrt(size.width * size.width + size.height * size.height) / 2;
    final crack = min(1.0, t * 2.6); final fall = max(0.0, (t - 0.32) / 0.68);
    final rnd = Random(42); final angles = <double>[]; var a = 0.0; while (a < 2 * pi) { angles.add(a); a += 0.14 + rnd.nextDouble() * 0.24; }
    for (var i = 0; i < angles.length; i++) {
      var ang = angles[i]; var p = c; final path = Path()..moveTo(p.dx, p.dy);
      for (var s = 1; s <= 9; s++) { ang += (rnd.nextDouble() - 0.5) * 0.10; final r = maxR * s / 9 * crack; p = c + Offset(cos(ang) * r, sin(ang) * r); path.lineTo(p.dx, p.dy); }
      canvas.drawPath(path, Paint()..color = Colors.white.withOpacity(0.85 * (1 - fall * 0.7))..style = PaintingStyle.stroke..strokeWidth = 1.1);
    }
    for (var i = 0; i < 46; i++) {
      final ang = rnd.nextDouble() * 2 * pi; final r0 = rnd.nextDouble() * maxR * 0.55; final p = c + Offset(cos(ang) * (r0 + fall * 90), sin(ang) * (r0 + fall * 90) + fall * fall * (220 + rnd.nextDouble() * 380));
      canvas.save(); canvas.translate(p.dx, p.dy); canvas.rotate(fall * 6 * rnd.nextDouble()); final s = 2 + rnd.nextDouble() * 7;
      canvas.drawPath(Path()..moveTo(0, -s)..lineTo(s, s)..lineTo(-s, s * 0.6)..close(), Paint()..color = Colors.white.withOpacity(0.65 * (1 - fall * 0.5))); canvas.restore();
    }
    canvas.drawCircle(c, 7 * (1 - t) + 1, Paint()..color = Colors.white.withOpacity(1 - t)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
  }
  @override bool shouldRepaint(ShatterPainter o) { return o.t != t; }
}
class VideoCodPage extends StatefulWidget { const VideoCodPage({ super.key }); @override State<VideoCodPage> createState() => _VideoCodState(); }
class _VideoCodState extends State<VideoCodPage> with SingleTickerProviderStateMixin {
  int tab = 0; String shape = 'heart'; Color myColor = const Color(0xFFF472B6); double speed = 1.0; double fontSize = 12; bool playing = true;
  String desc = 'قلب وردي كيضوي، مكتوب بـ I love you بزاف ديال اللغات';
  String codeText = 'I love you\nJe t\'aime\nTe amo\nIch liebe dich\nTi amo\nTe quiero\nEu te amo\nSeni seviyorum\nAishiteru\nWo ai ni\nHsisa';
  late AnimationController anim; final GlobalKey previewKey = GlobalKey();
  final List<Map<String, dynamic>> shapes = [ { 'n': 'heart', 'l': 'قلب' }, { 'n': 'star', 'l': 'نجمة' }, { 'n': 'circle', 'l': 'دائرة' }, { 'n': 'hsisa', 'l': 'HSISA' } ];
  final List<Color> colors = [ const Color(0xFFF472B6), const Color(0xFF38BDF8), const Color(0xFF22C55E), const Color(0xFFFACC15), const Color(0xFFA855F7), Colors.white ];
  @override void initState() { super.initState(); anim = AnimationController(vsync: this, duration: const Duration(seconds: 8))..repeat(); }
  @override void dispose() { anim.dispose(); super.dispose(); }
  Future<void> askAi() async { setState(() { codeText = 'Hsisa كيفكر...'; }); final o = await aiText('بغيت فيديو على شكل $shape: $desc. رجع ليا غير 10 سطور قصار، كل سطر كلمة ولا جملتين قصار بزاف، بلا شرح.', system: 'Reply with ONLY short lines.', tokens: 600); if (mounted) { setState(() { codeText = (o == null || o.isEmpty) ? 'I love you\nHsisa' : o; }); } }
  Future<void> saveShot() async { try { final ro = previewKey.currentContext?.findRenderObject(); final b = await (ro as dynamic)?.toImage(pixelRatio: 2); if (b == null) { return; } final d = await b.toByteData(format: ui.ImageByteFormat.png); if (d == null) { return; } await Gal.putImageBytes(d.buffer.asUint8List(), name: 'videocod_${DateTime.now().millisecondsSinceEpoch}'); if (mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تسجلات ف Gallery'))); } } catch (e) { } }
  @override Widget build(BuildContext c) {
    return Scaffold(backgroundColor: Colors.black, appBar: AppBar(backgroundColor: Colors.black, title: const Text('VIDEO COD', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)), actions: [ IconButton(onPressed: () => setState(() => playing = !playing), icon: Icon(playing ? Icons.pause : Icons.play_arrow)) ]),
      body: Column(children: [
        Row(children: [
          Expanded(child: InkWell(onTap: () => setState(() => tab = 0), child: Container(padding: const EdgeInsets.all(16), color: tab == 0 ? Colors.pink : Colors.white10, alignment: Alignment.center, child: const Text('1. وصف لـ Hsisa', style: TextStyle(fontWeight: FontWeight.bold))))),
          Expanded(child: InkWell(onTap: () => setState(() => tab = 1), child: Container(padding: const EdgeInsets.all(16), color: tab == 1 ? Colors.pink : Colors.white10, alignment: Alignment.center, child: const Text('2. لصق كود واجد', style: TextStyle(fontWeight: FontWeight.bold))))),
        ]),
        if (tab == 0) Padding(padding: const EdgeInsets.all(16), child: Row(children: [ Expanded(child: TextField(onChanged: (v) => desc = v, decoration: InputDecoration(hintText: desc, border: const OutlineInputBorder()))), const SizedBox(width: 12), ElevatedButton(onPressed: askAi, child: const Text('صايب')) ])),
        if (tab == 1) Padding(padding: const EdgeInsets.all(16), child: TextField(maxLines: 3, onChanged: (v) => codeText = v, decoration: const InputDecoration(hintText: 'لصق الكود هنا... خلي الجمل قصار', border: OutlineInputBorder()))),
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: Row(children: [ for (final s in shapes) Padding(padding: const EdgeInsets.only(right: 10), child: ChoiceChip(label: Text(s['l']), selected: shape == s['n'], onSelected: (_) => setState(() => shape = s['n']))) ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: Row(children: [ for (final col in colors) GestureDetector(onTap: () => setState(() => myColor = col), child: Container(margin: const EdgeInsets.only(right: 12), width: 34, height: 34, decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: Border.all(color: myColor == col ? Colors.white : Colors.transparent, width: 2)))), const Spacer(), Text('سرعة ${speed.toStringAsFixed(1)}', style: const TextStyle(fontFamily: 'monospace')) ])),
        Slider(value: speed, min: 0.2, max: 3, onChanged: (v) { setState(() { speed = v; }); anim.duration = Duration(milliseconds: (8000 / v).round()); }),
        Expanded(child: Container(margin: const EdgeInsets.all(16), padding: const EdgeInsets.all(18), decoration: BoxDecoration(border: Border.all(color: Colors.white24)), child: RepaintBoundary(key: previewKey, child: AnimatedBuilder(animation: anim, builder: (c, _) { return CustomPaint(size: Size.infinite, painter: VideoCodPainter(anim.value, codeText, shape, myColor, fontSize)); })))),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          ElevatedButton.icon(onPressed: saveShot, icon: const Icon(Icons.save), label: const Text('Save صورة')),
          ElevatedButton.icon(onPressed: () { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('دير Screen Record من التيليفون دابا'))); }, icon: const Icon(Icons.videocam), label: const Text('سجل فيديو')),
          ElevatedButton(onPressed: () => setState(() => fontSize = fontSize == 12 ? 15 : 12), child: Text(fontSize == 12 ? 'كبر الخط' : 'صغر الخط')),
        ])),
        const SizedBox(height: 18),
      ]));
  }
}
class VideoCodPainter extends CustomPainter {
  final double t; final String code; final String shape; final Color color; final double fs; VideoCodPainter(this.t, this.code, this.shape, this.color, this.fs);
  bool inside(double x, double y) {
    if (shape == 'heart') { final h = (x * x + y * y - 0.38) * (x * x + y * y - 0.38) * (x * x + y * y - 0.38) - x * x * y * y * y; return h < 0.005; }
    if (shape == 'star') { final r = sqrt(x * x + y * y); final a = atan2(y, x); final star = 0.75 + 0.25 * cos(a * 5); return r < star * 0.8; }
    if (shape == 'hsisa') { return (y > -0.1 && y < 0.1 && x.abs() < 0.8) || (x > -0.7 && x < -0.5 && y.abs() < 0.6) || (x > 0.5 && x < 0.7 && y.abs() < 0.6); }
    return x * x + y * y < 0.62;
  }
  @override void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    final words = code.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).map((e) => e.length > 12 ? e.substring(0, 12) : e).toList(); if (words.isEmpty) { return; }
    const cols = 14; const rows = 24; final cellW = size.width / cols;
    for (var gy = 0; gy < rows; gy++) { for (var gx = 0; gx < cols; gx++) { if ((gx + gy) % 2 == 0) { continue; } final x = (gx / cols) * 2 - 1; final y = (gy / rows) * 2 - 1; if (!inside(x, y)) { continue; } final idx = (gx + gy * 2 + (t * 10).toInt()) % words.length; final w = words[idx]; final glow = 0.55 + 0.45 * sin(t * 6 + gx * 0.7 + gy * 0.5); final useFs = w.length > 10 ? fs * 0.75 : w.length > 7 ? fs * 0.9 : fs; final tp = TextPainter(text: TextSpan(text: w, style: TextStyle(color: color.withOpacity(glow), fontSize: useFs, fontFamily: 'monospace', fontWeight: FontWeight.bold, letterSpacing: 1.2)), textDirection: TextDirection.ltr)..layout(maxWidth: cellW * 1.6); tp.paint(canvas, Offset(gx / cols * size.width + 6, gy / rows * size.height + 8)); } }
  }
  @override bool shouldRepaint(VideoCodPainter o) { return o.t != t || o.code != code || o.shape != shape || o.color != color; }
}
// ===== SIGN JDID KAMEL =====
class SignPage extends StatefulWidget { const SignPage({ super.key }); @override State<SignPage> createState() => _SignFinalState(); }
class _SignFinalState extends State<SignPage> {
  CameraController? cam; bool camReady = false; bool busy = false;
  String mode = 'all'; String sentenceEn = ''; String sentenceAr = ''; String currentEn = ''; String currentAr = '';
  bool letterOk = false; int index = 0; Timer? timer; String lastWord = ''; int sameCount = 0;
  static const Map<String, String> translate = {
    'I LOVE YOU': 'أحبك', 'HELLO': 'سلام', 'HI': 'سلام', 'THANK YOU': 'شكرا', 'PLEASE': 'عافاك', 'YES': 'آه', 'NO': 'لا',
    'I WANT TO EAT': 'بغيت ناكل', 'I WANT TO DRINK': 'بغيت نشرب', 'GOOD': 'مزيان', 'BYE': 'باي باي', 'BYE BYE': 'باي باي',
    'I SEE YOU': 'كنشوفك', 'QUESTION': 'سؤال', 'GOOD JOB': 'عمل جيد', 'I AM WATCHING YOU': 'أنا أراقبك', 'YOU': 'أنت', 'OK': 'موافق',
    'THAT IS GREAT': 'هذا رهيب', 'THAT IS AMAZING': 'هذا ممتاز', 'NOT SURE': 'لست متأكد', 'I LAUGH': 'أضحكتني',
  };
  static const asl = [
    {'t':'A','h':'يد مسدودة'}, {'t':'B','h':'يد محلولة 4 صبعان للفوق'}, {'t':'C','h':'يد على شكل C'}, {'t':'D','h':'السبابة للفوق'}, {'t':'E','h':'الصبعان معكوفين'},
    {'t':'F','h':'السبابة و الكبير دائرة'}, {'t':'G','h':'السبابة و الكبير للقدام'}, {'t':'H','h':'السبابة و الوسطاني للقدام'}, {'t':'I','h':'غير الصغير للفوق'}, {'t':'J','h':'الصغير دير بيه J'},
    {'t':'K','h':'السبابة و الوسطاني للفوق'}, {'t':'L','h':'شكل L'}, {'t':'M','h':'3 صبعان على الكبير'}, {'t':'N','h':'2 صبعان على الكبير'}, {'t':'O','h':'دائرة O'},
    {'t':'P','h':'بحال K للتحت'}, {'t':'Q','h':'بحال G للتحت'}, {'t':'R','h':'السبابة و الوسطاني معكوفين'}, {'t':'S','h':'يد مسدودة الكبير للقدام'}, {'t':'T','h':'الكبير بين السبابة و الوسطاني'},
    {'t':'U','h':'السبابة و الوسطاني لاصقين'}, {'t':'V','h':'شكل V'}, {'t':'W','h':'3 صبعان للفوق'}, {'t':'X','h':'السبابة معكوفة'}, {'t':'Y','h':'الكبير و الصغير للفوق'}, {'t':'Z','h':'السبابة دير بيها Z'},
    {'t':'1','h':'السبابة للفوق'}, {'t':'2','h':'السبابة و الوسطاني V'}, {'t':'3','h':'3 صبعان'}, {'t':'4','h':'4 صبعان'}, {'t':'5','h':'يد محلولة كاملة'},
    {'t':'6','h':'الكبير و الصغير'}, {'t':'7','h':'السبابة و الكبير دائرة + 2'}, {'t':'8','h':'الوسطاني و الكبير'}, {'t':'9','h':'السبابة و الكبير'}, {'t':'10','h':'👍'},
  ];
  static const arabic = [
    {'t':'أ','h':'الإبهام للفوق'}, {'t':'ب','h':'4 صبعان لقدام'}, {'t':'ت','h':'2 صبعان لقدام'}, {'t':'ث','h':'3 صبعان لقدام'}, {'t':'ج','h':'يد معكوفة'},
    {'t':'ح','h':'يد محلولة على جنب'}, {'t':'خ','h':'السبابة معكوفة'}, {'t':'د','h':'يد معكوفة لتحت'}, {'t':'ذ','h':'يد معكوفة + حركة'}, {'t':'ر','h':'السبابة معكوفة و حركة'},
    {'t':'ز','h':'يد محلولة'}, {'t':'س','h':'يد محلولة'}, {'t':'ش','h':'يد محلولة'}, {'t':'ص','h':'يد مسدودة'}, {'t':'ض','h':'يد مسدودة على جنب'},
    {'t':'ط','h':'السبابة للقدام'}, {'t':'ظ','h':'السبابة للقدام + حركة'}, {'t':'ع','h':'يد معكوفة'}, {'t':'غ','h':'يد معكوفة + حركة'}, {'t':'ف','h':'السبابة و الكبير'},
    {'t':'ق','h':'يد مسدودة'}, {'t':'ك','h':'يد محلولة'}, {'t':'ل','h':'السبابة للفوق'}, {'t':'م','h':'يد مسدودة'}, {'t':'ن','h':'السبابة للفوق'},
    {'t':'ه','h':'يد معكوفة'}, {'t':'و','h':'يد مسدودة'}, {'t':'ي','h':'السبابة و الصغير'}, {'t':'ة','h':'يد مسدودة'}, {'t':'لا','h':'السبابة و الوسطاني'},
  ];
  static const words = [
    {'t':'I LOVE YOU','h':'الكبير + السبابة + الصغير'}, {'t':'HELLO','h':'✋ يد محلولة'}, {'t':'THANK YOU','h':'يدك على فمك و لقدام'},
    {'t':'PLEASE','h':'يديك بجوج للقدام'}, {'t':'YES','h':'👍'}, {'t':'NO','h':'السبابة يمين و يسار'}, {'t':'I WANT TO EAT','h':'يدك لفمك'},
    {'t':'I WANT TO DRINK','h':'يدك على شكل كاس'}, {'t':'GOOD JOB','h':'👍'}, {'t':'BYE','h':'يد محلولة باي باي'},
  ];
  List<Map<String,String>> get list => mode == 'asl' ? asl : mode == 'arabic' ? arabic : words;
  @override void initState() { super.initState(); startCam(); }
  Future<void> startCam() async {
    try {
      final cams = await availableCameras();
      cam = CameraController(cams.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cams.first), ResolutionPreset.medium, enableAudio: false);
      await cam!.initialize();
      if (!mounted) { return; }
      setState(() { camReady = true; });
      timer = Timer.periodic(const Duration(seconds: 2), (_) { if (mode == 'all') captureAndTranslate(); });
    } catch (e) { setState(() { currentEn = 'ما تحلاتش الكاميرا'; }); }
  }
  void addWord(String en) {
    final ar = translate[en] ?? en;
    setState(() { currentEn = en; currentAr = ar; letterOk = true; sentenceEn = (sentenceEn + ' ' + en).trim(); sentenceAr = (sentenceAr + ' ' + ar).trim(); });
    Future.delayed(const Duration(milliseconds: 900), () { if (mounted) setState(() => letterOk = false); });
  }
  Future<void> captureAndTranslate() async {
    if (cam == null || !cam!.value.isInitialized || busy) { return; }
    setState(() { busy = true; });
    try {
      final pic = await cam!.takePicture(); final bytes = await File(pic.path).readAsBytes(); final word = await aiVisionSign(bytes);
      if (word != null && word.isNotEmpty) {
        if (word == lastWord) { sameCount++; } else { lastWord = word; sameCount = 1; }
        if (sameCount == 2) { sameCount = 0; addWord(word); }
      }
    } catch (e) { }
    if (mounted) { setState(() { busy = false; }); }
  }
  void confirmLearn() { if (mode == 'all') return; addWord(list[index]['t']!); }
  Future<void> speakArabic() async {
    if (sentenceAr.isEmpty) { return; }
    try { final t = FlutterTts(); await t.setLanguage('ar-SA'); await t.setSpeechRate(0.9); await t.speak(sentenceAr); } catch (e) { }
  }
  @override void dispose() { timer?.cancel(); cam?.dispose(); super.dispose(); }
  @override Widget build(BuildContext c) {
    final cur = mode == 'all' ? {'t': currentEn.isEmpty ? '...' : currentEn, 'h': 'دير أي حركة و بقى شادها 3 ثواني، الكاميرا غادي تقراها'} : list[index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, title: const Text('SIGN - كيبني الجمل', style: TextStyle(fontWeight: FontWeight.bold)), actions: [ IconButton(onPressed: speakArabic, icon: const Icon(Icons.volume_up)) ]),
      body: Column(children: [
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (var m in ['all','asl','arabic','words'])
            Padding(padding: const EdgeInsets.all(6), child: InkWell(onTap: () { setState(() { mode = m; index = 0; }); }, child: Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), decoration: BoxDecoration(color: mode == m ? Colors.green : Colors.white10, borderRadius: BorderRadius.circular(20)), child: Text(m == 'all' ? '🌍 كلشي - أي حركة' : m == 'asl' ? '🇺🇸 ASL' : m == 'arabic' ? '🇲🇦 عربي' : '💬 كلمات', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white))))),
        ])),
        Container(width: double.infinity, padding: const EdgeInsets.all(16), color: letterOk ? Colors.green.withOpacity(0.3) : Colors.green.withOpacity(0.15), child: Column(children: [
          const Text('الجملة بالإنجليزية:', style: TextStyle(color: Colors.white70, fontSize: 12)),
          Text(sentenceEn.isEmpty ? '... باقي ما كاين والو، بدا بالإشارة' : sentenceEn, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold, height: 1.4)),
          const SizedBox(height: 4),
          Text(sentenceAr.isEmpty ? '' : 'بالعربية: $sentenceAr', textAlign: TextAlign.center, style: const TextStyle(color: Colors.greenAccent, fontSize: 14)),
        ])),
        Container(width: double.infinity, padding: const EdgeInsets.all(14), color: Colors.white.withOpacity(0.06), child: Column(children: [
          Text(cur['t']!, style: const TextStyle(color: Colors.greenAccent, fontSize: 30, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(cur['h']!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
          const SizedBox(height: 10),
          if (mode != 'all') Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            ElevatedButton(onPressed: () { setState(() { index = (index - 1 + list.length) % list.length; }); }, child: const Text('◀')),
            const SizedBox(width: 10),
            ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.green), onPressed: confirmLearn, child: const Text('✅ درتها')),
            const SizedBox(width: 10),
            ElevatedButton(onPressed: () { setState(() { index = (index + 1) % list.length; }); }, child: const Text('▶')),
          ]) else Text(busy ? 'Hsisa كيشوف...' : 'الكاميرا خدامة... دير الحركة و بقى شادها', style: const TextStyle(color: Colors.white70)),
        ])),
        Expanded(child: Stack(children: [
          if (camReady && cam != null) Positioned.fill(child: CameraPreview(cam!)) else const Center(child: CircularProgressIndicator(color: Colors.green)),
          Positioned.fill(child: CustomPaint(painter: SkeletonPainterSign(letterOk))),
          Center(child: Container(width: 280, height: 340, decoration: BoxDecoration(border: Border.all(color: letterOk ? Colors.greenAccent : Colors.greenAccent, width: 3), borderRadius: BorderRadius.circular(20)))),
          Positioned(bottom: 16, left: 0, right: 0, child: Center(child: Container(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12), decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(25)), child: Text(busy ? 'Hsisa كيشوف...' : 'الكلمة دابا: $currentEn', style: const TextStyle(color: Colors.greenAccent, fontSize: 18, fontWeight: FontWeight.bold))))),
        ])),
        Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          Expanded(child: ElevatedButton(onPressed: () { setState(() { sentenceEn += ' '; sentenceAr += ' '; }); }, child: const Text('مسافة'))),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton(onPressed: () { if (sentenceEn.isEmpty) return; final p = sentenceEn.trim().split(' '); p.removeLast(); setState(() { sentenceEn = p.join(' '); }); }, child: const Text('مسح آخر'))),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton(onPressed: () { setState(() { sentenceEn = ''; sentenceAr = ''; currentEn = ''; currentAr = ''; lastWord = ''; }); }, child: const Text('مسح الكل'))),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.green), onPressed: speakArabic, child: const Text('🔊 نطق بالعربية'))),
        ])),
      ]),
    );
  }
}
class SkeletonPainterSign extends CustomPainter {
  final bool ok; SkeletonPainterSign(this.ok);
  @override void paint(Canvas canvas, Size size) {
    final p = Paint()..color = ok ? Colors.greenAccent : Colors.white..strokeWidth = ok ? 3 : 2..style = PaintingStyle.stroke;
    final cx = size.width / 2; final cy = size.height / 2;
    canvas.drawCircle(Offset(cx, cy - 60), 18, p);
    canvas.drawLine(Offset(cx, cy - 42), Offset(cx, cy + 40), p);
    canvas.drawLine(Offset(cx, cy - 20), Offset(cx - 50, cy + 20), p);
    canvas.drawLine(Offset(cx, cy - 20), Offset(cx + 50, cy + 20), p);
    canvas.drawLine(Offset(cx, cy + 40), Offset(cx - 30, cy + 110), p);
    canvas.drawLine(Offset(cx, cy + 40), Offset(cx + 30, cy + 110), p);
    canvas.drawCircle(Offset(cx + 50, cy + 20), 6, Paint()..color = ok ? Colors.greenAccent : Colors.white);
    canvas.drawCircle(Offset(cx, cy - 60), 6, Paint()..color = Colors.white);
  }
  @override bool shouldRepaint(SkeletonPainterSign o) => true;
}
