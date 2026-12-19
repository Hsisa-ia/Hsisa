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
import 'package:video_player/video_player.dart';

const geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const groqApiKey = String.fromEnvironment('GROQ_API_KEY');
const openRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');
final navigatorKey = GlobalKey<NavigatorState>();
bool ghostArmed = false;
bool sessionUnlocked = false;
const homeChannel = MethodChannel('hsisa/home');
void main() => runApp(const HsisaApp());

class HsisaApp extends StatefulWidget {
  const HsisaApp({super.key});
  @override State<HsisaApp> createState() => _HsisaAppState();
}
class _HsisaAppState extends State<HsisaApp> with WidgetsBindingObserver {
  @override void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); }
  @override void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s != AppLifecycleState.resumed) return;
    var pending = false;
    try { pending = await homeChannel.invokeMethod<bool>('consumeLock') ?? false; } catch (_) {}
    if (pending) {
      sessionUnlocked = false;
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const GhostPage()), (r) => false);
    }
  }
  @override Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigatorKey, debugShowCheckedModeBanner: false, title: 'Hsisa',
    theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF0B0B12),
      colorScheme: const ColorScheme.dark(primary: Color(0xFF8B5CF6), secondary: Color(0xFF22D3EE))),
    home: const ChatPage());
}

Future<String?> aiText(String prompt, {String? system, List<Map<String,String>>? hist, int tokens = 500}) async {
  if (geminiApiKey.isNotEmpty) {
    for (final model in const ['gemini-3-flash','gemini-2.5-flash','gemini-2.5-pro','gemini-2.0-flash']) {
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey'));
        req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        req.headers.set('x-goog-api-key', geminiApiKey);
        req.add(utf8.encode(jsonEncode({
          if (system != null) 'systemInstruction': {'parts': [{'text': system}]},
          'contents': [
            if (hist != null) for (final h in hist) {'role': h['role'], 'parts': [{'text': h['text']}]},
            {'role': 'user', 'parts': [{'text': prompt}]},
          ],
          'generationConfig': {'maxOutputTokens': tokens, 'temperature': 0.7},
        })));
        final res = await req.close().timeout(const Duration(seconds: 40));
        final txt = await res.transform(utf8.decoder).join();
        if (res.statusCode == 200) {
          final d = jsonDecode(txt) as Map<String, dynamic>;
          final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
          final out = parts?.map((p) => p['text']?.toString() ?? '').join().trim() ?? '';
          if (out.isNotEmpty) return out;
        }
      } catch (_) {} finally { client.close(); }
    }
  }
  for (final cfg in [
    ['https://api.groq.com/openai/v1/chat/completions', groqApiKey, 'openai/gpt-oss-120b'],
    ['https://openrouter.ai/api/v1/chat/completions', openRouterApiKey, 'openai/gpt-oss-120b:free'],
  ]) {
    if (cfg[1].isEmpty) continue;
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(cfg[0]));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      req.add(utf8.encode(jsonEncode({'model': cfg[2], 'max_tokens': tokens, 'temperature': 0.7, 'messages': [
        if (system != null) {'role': 'system', 'content': system},
        if (hist != null) for (final h in hist)
          {'role': h['role'] == 'model' ? 'assistant' : 'user', 'content': h['text']},
        {'role': 'user', 'content': prompt},
      ]})));
      final res = await req.close().timeout(const Duration(seconds: 40));
      final txt = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final d = jsonDecode(txt) as Map<String, dynamic>;
        final out = (d['choices'] as List?)?.first['message']?['content']?.toString().trim() ?? '';
        if (out.isNotEmpty) return out;
      }
    } catch (_) {} finally { client.close(); }
  }
  return null;
}

Future<Uint8List?> aiImage(String prompt, Uint8List? input, String mime) async {
  if (geminiApiKey.isEmpty) return null;
  for (final model in const ['gemini-3-pro-image','gemini-2.5-flash-image']) {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey'));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set('x-goog-api-key', geminiApiKey);
      req.add(utf8.encode(jsonEncode({
        'contents': [{'role': 'user', 'parts': [
          {'text': prompt},
          if (input != null) {'inlineData': {'mimeType': mime, 'data': base64Encode(input)}},
        ]}],
        'generationConfig': {'responseModalities': ['TEXT', 'IMAGE']},
      })));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final txt = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final d = jsonDecode(txt) as Map<String, dynamic>;
        final parts = (d['candidates'] as List?)?.first['content']?['parts'] as List?;
        for (final p in parts ?? []) {
          final b64 = p['inlineData']?['data']?.toString();
          if (b64 != null && b64.isNotEmpty) return base64Decode(b64);
        }
      }
    } catch (_) {} finally { client.close(); }
  }
  return null;
}

enum HsisaMode { chat, image, edit }
class ChatMessage {
  final String text; final bool isUser; final Uint8List? imageBytes;
  const ChatMessage(this.text, this.isUser, [this.imageBytes]);
}
class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override State<ChatPage> createState() => _ChatPageState();
}
class _ChatPageState extends State<ChatPage> {
  final controller = TextEditingController();
  final scrollController = ScrollController();
  final picker = ImagePicker();
  HsisaMode mode = HsisaMode.chat;
  XFile? selectedImage;
  bool isLoading = false;
  String? lastText; HsisaMode lastMode = HsisaMode.chat;
  Uint8List? lastImageBytes; String lastMime = 'image/jpeg';
  final messages = <ChatMessage>[
    const ChatMessage('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور خيالية، ونبدلو تصاورك.', false)];
  String get hint => mode == HsisaMode.chat ? 'كتب سؤالك هنا...'
      : mode == HsisaMode.image ? 'وصف التصويرة اللي بغيتي نصاوب ليك...' : 'شنو بغيتي نبدل في هاد التصويرة؟';
  void scrollBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (scrollController.hasClients) scrollController.animateTo(
      scrollController.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  });
  Future<void> pickImage() async {
    final img = await picker.pickImage(source: ImageSource.gallery);
    if (img != null) setState(() { selectedImage = img; mode = HsisaMode.edit; });
  }
  Future<void> send({bool regen = false}) async {
    if (isLoading) return;
    if (!regen && controller.text.trim() == '/hsisa') {
      controller.clear();
      Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage()));
      return;
    }
    final String text; final HsisaMode sendMode; Uint8List? imgBytes; var mime = 'image/jpeg';
    if (regen) {
      if (lastText == null) return;
      text = lastText!; sendMode = lastMode; imgBytes = lastImageBytes; mime = lastMime;
      if (messages.isNotEmpty && !messages.last.isUser) setState(() => messages.removeLast());
    } else {
      text = controller.text.trim();
      if (text.isEmpty || (mode == HsisaMode.edit && selectedImage == null)) return;
      sendMode = mode; controller.clear();
      if (selectedImage != null) {
        imgBytes = await selectedImage!.readAsBytes();
        final p = selectedImage!.path.toLowerCase();
        mime = p.endsWith('.png') ? 'image/png' : p.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
      }
      lastText = text; lastMode = sendMode; lastImageBytes = imgBytes; lastMime = mime;
      setState(() { messages.add(ChatMessage(text, true, imgBytes)); selectedImage = null; });
    }
    setState(() => isLoading = true); scrollBottom();
    try {
      if (sendMode == HsisaMode.chat) {
        final hist = messages.where((m) => m.text.isNotEmpty)
            .map((m) => {'role': m.isUser ? 'user' : 'model', 'text': m.text}).toList();
        final out = await aiText(text, hist: hist.length > 20 ? hist.sublist(hist.length - 20) : hist,
          system: 'أنت Hsisa، مساعد ذكي ودود. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن مختصراً، جوج سطور على الأكثر إلا طلب تفصيل.');
        if (mounted) setState(() => messages.add(ChatMessage(out ?? 'السيرفر عامر دابا، عاود من بعد شوية.', false)));
      } else {
        final bytes = await aiImage(text, imgBytes, mime);
        if (mounted) setState(() => messages.add(ChatMessage(
          bytes == null ? 'السيرفر عامر دابا، عاود من بعد شوية.' : 'ها هي التصويرة اللي صاوبت ليك.', false, bytes)));
      }
    } catch (_) {
      if (mounted) setState(() => messages.add(const ChatMessage('وقع شي خطأ، عاود جرب.', false)));
    } finally { if (mounted) setState(() => isLoading = false); scrollBottom(); }
  }
  Widget modeBtn(String label, HsisaMode v, IconData icon) => Expanded(child: InkWell(
    onTap: () => setState(() => mode = v), borderRadius: BorderRadius.circular(16),
    child: Container(padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(color: mode == v ? const Color(0xFF7C3AED) : Colors.transparent,
        borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 18), const SizedBox(width: 6), Text(label, style: const TextStyle(fontSize: 13))]))));
  Widget smallBtn(IconData icon, String label, VoidCallback fn) => InkWell(onTap: fn,
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: Colors.white70), const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70))])));
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: const Color(0xFF141422),
      title: const Row(children: [
        CircleAvatar(backgroundColor: Color(0xFF8B5CF6), child: Icon(Icons.auto_awesome, color: Colors.white)),
        SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Hsisa', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          Text('هضرة • تصاور • تعديل', style: TextStyle(fontSize: 13, color: Colors.white70)),
        ])])),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: Container(padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [modeBtn('هضرة', HsisaMode.chat, Icons.chat),
          modeBtn('صاوب تصويرة', HsisaMode.image, Icons.image), modeBtn('بدل تصويرة', HsisaMode.edit, Icons.edit)]))),
      Expanded(child: ListView.builder(controller: scrollController, padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: messages.length + (isLoading ? 1 : 0), itemBuilder: (_, i) {
          if (i == messages.length) return const Padding(padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 10), Text('Hsisa كيفكر...')]));
          final m = messages[i];
          return Align(alignment: m.isUser ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(margin: const EdgeInsets.symmetric(vertical: 6), padding: const EdgeInsets.all(12),
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
              decoration: BoxDecoration(color: m.isUser ? const Color(0xFF7C3AED) : const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(20)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (m.imageBytes != null) ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(m.imageBytes!)),
                if (m.imageBytes != null) const SizedBox(height: 8),
                SelectableText(m.text, style: const TextStyle(fontSize: 16, height: 1.5)),
                if (!m.isUser) Wrap(children: [
                  smallBtn(Icons.copy, 'Copy', () => Clipboard.setData(ClipboardData(text: m.text))),
                  if (m.imageBytes != null) smallBtn(Icons.download, 'Save', () async {
                    try { await Gal.putImageBytes(m.imageBytes!, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}'); } catch (_) {}
                  }),
                  if (i == messages.length - 1 && lastText != null && !isLoading)
                    smallBtn(Icons.refresh, 'Regenerate', () => send(regen: true)),
                ]),
              ])));
        })),
      if (selectedImage != null) Container(margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10),
            child: Image.file(File(selectedImage!.path), width: 55, height: 55, fit: BoxFit.cover)),
          const SizedBox(width: 10),
          const Expanded(child: Text('التصويرة واجدة. كتب شنو بغيتي نبدل فيها.')),
          IconButton(onPressed: () => setState(() => selectedImage = null), icon: const Icon(Icons.close)),
        ])),
      SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12), child: Row(children: [
        IconButton.filled(onPressed: pickImage, icon: const Icon(Icons.add_photo_alternate),
          style: IconButton.styleFrom(backgroundColor: const Color(0xFF1E1E2E), foregroundColor: Colors.white, padding: const EdgeInsets.all(12))),
        const SizedBox(width: 8),
        Expanded(child: TextField(controller: controller, minLines: 1, maxLines: 4,
          textInputAction: TextInputAction.send, onSubmitted: (_) => send(),
          decoration: InputDecoration(hintText: hint, filled: true, fillColor: const Color(0xFF1E1E2E),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14)))),
        const SizedBox(width: 8),
        IconButton.filled(onPressed: isLoading ? null : () => send(), icon: const Icon(Icons.send),
          style: IconButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, padding: const EdgeInsets.all(14))),
      ]))),
    ]));
}

class GhostVideo extends StatefulWidget {
  final File file;
  const GhostVideo(this.file, {super.key});
  @override State<GhostVideo> createState() => _GhostVideoState();
}
class _GhostVideoState extends State<GhostVideo> {
  late final VideoPlayerController ctrl;
  @override void initState() {
    super.initState();
    ctrl = VideoPlayerController.file(widget.file)
      ..initialize().then((_) { if (mounted) setState(() {}); ctrl.play(); });
  }
  @override void dispose() { ctrl.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.black,
    child: ctrl.value.isInitialized
      ? Column(mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(aspectRatio: ctrl.value.aspectRatio, child: VideoPlayer(ctrl)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(onPressed: () => setState(() =>
              ctrl.value.isPlaying ? ctrl.pause() : ctrl.play()),
              icon: Icon(ctrl.value.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white)),
            IconButton(onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close, color: Colors.white)),
          ]),
        ])
      : const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
}

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override State<GhostPage> createState() => _GhostPageState();
}
class _GhostPageState extends State<GhostPage> {
  static const purple = Color(0xFFA855F7);
  static const dim = Color(0xFF7C3AED);
  bool locked = !sessionUnlocked, exitMode = false, busy = false, showIntro = false, liveLine = false, filesMode = false;
  int introPhase = 0, autoIndex = 0, matrixTick = 0, reveal = sessionUnlocked ? 5 : 0;
  String input = '', lockMsg = 'ENTER PASSWORD', lastGenerated = '';
  DateTime now = DateTime.now();
  Timer? clockTimer, sideTimer, matrixTimer;
  final scroll = ScrollController(), sideScroll = ScrollController(), introScroll = ScrollController();
  List<dynamic> allApps = [];
  final introLines = <String>[], sideLines = <String>[], aiHistory = <Map<String,String>>[];
  final player = AudioPlayer();
  final tts = FlutterTts();
  Directory? vaultDir;
  List<String> vaultFolders = [];
  String? openFolder;
  List<File> vaultFiles = [];
  static const autoPool = [
    'auto eth1','iface eth1 inet dhcp','interface {','  eth0: {','    ipv4: 192.168.1.42/24',
    '    gateway: 192.168.1.1','    dns: 8.8.8.8','  }','}','fs {','  root: /dev/sda1',
    '  secret: /dev/sdb1','  mount: /mnt/secret','  type: crypto_fs','}','ssh-keygen -t rsa',
    'secrets {','  root: "**********"','  backdoor: "letmein"','}','dnsspoof -i eth0','proxy: 8080',
    'SocksPort 9050','users { hsisa, ghost }','ping 192.168.1.1 OK','decrypt [████] 100%',''];
  final lines = sessionUnlocked ? <String>[
    'Ghost Console version 2.0-h','','Type /help for commands',''] : <String>[];
  bool checkPassword(String t) =>
    sha256.convert(utf8.encode(t)).toString() == sha256.convert(utf8.encode('_hsisa_')).toString();
  void keySound() {
    HapticFeedback.lightImpact();
    player.play(AssetSource('key.mp3'), mode: PlayerMode.lowLatency);
  }
  Future<void> loadVault() async {
    try {
      final base = await getApplicationDocumentsDirectory();
      vaultDir = Directory('${base.path}/hsisa_vault');
      if (!await vaultDir!.exists()) await vaultDir!.create(recursive: true);
      vaultFolders = vaultDir!.listSync().whereType<Directory>()
          .map((d) => d.path.split('/').last).toList()..sort();
      if (openFolder != null) {
        final dir = Directory('${vaultDir!.path}/$openFolder');
        vaultFiles = dir.existsSync() ? dir.listSync().whereType<File>().toList() : [];
        vaultFiles.sort((a, b) => a.path.compareTo(b.path));
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }
  Future<void> createFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(context: context, builder: (_) => AlertDialog(
      backgroundColor: const Color(0xFF141422),
      title: const Text('سمي الملف', style: TextStyle(color: purple, fontFamily: 'monospace')),
      content: TextField(controller: ctrl, autofocus: true,
        style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
        decoration: const InputDecoration(hintText: 'folder name', hintStyle: TextStyle(color: dim))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء', style: TextStyle(color: Colors.white70))),
        TextButton(onPressed: () => Navigator.pop(context, ctrl.text.trim()),
          child: const Text('صاوب', style: TextStyle(color: purple))),
      ]));
    if (name == null || name.isEmpty || vaultDir == null) return;
    await Directory('${vaultDir!.path}/${name.replaceAll(RegExp(r'[/\\]'), '_')}').create(recursive: true);
    keySound(); await loadVault();
  }
  Future<void> addPhoto() async {
    if (openFolder == null || vaultDir == null) return;
    final img = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (img == null) return;
    final ext = img.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    await File('${vaultDir!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.$ext')
        .writeAsBytes(await img.readAsBytes());
    keySound(); await loadVault();
  }
  Future<void> addVideo() async {
    if (openFolder == null || vaultDir == null) return;
    final vid = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (vid == null) return;
    final ext = vid.path.toLowerCase().endsWith('.mov') ? 'mov' : 'mp4';
    await File(vid.path).copy('${vaultDir!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.$ext');
    keySound(); await loadVault();
  }
  Future<void> addNote() async {
    if (openFolder == null || vaultDir == null) return;
    final ctrl = TextEditingController();
    final text = await showDialog<String>(context: context, builder: (_) => AlertDialog(
      backgroundColor: const Color(0xFF141422),
      title: const Text('مذكرة جديدة', style: TextStyle(color: purple, fontFamily: 'monospace')),
      content: TextField(controller: ctrl, autofocus: true, minLines: 4, maxLines: 8,
        style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
        decoration: const InputDecoration(hintText: 'كتب هنا...', hintStyle: TextStyle(color: dim))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء', style: TextStyle(color: Colors.white70))),
        TextButton(onPressed: () => Navigator.pop(context, ctrl.text.trim()),
          child: const Text('خبيها', style: TextStyle(color: purple))),
      ]));
    if (text == null || text.isEmpty) return;
    await File('${vaultDir!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt').writeAsString(text);
    keySound(); await loadVault();
  }
  Future<void> speakIntro() async {
    final h = DateTime.now().hour;
    final greet = h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
    try {
      await tts.setLanguage('en-US'); await tts.setPitch(0.7); await tts.setSpeechRate(0.45);
      await tts.speak('Access granted. Welcome back, Hsisa. Quantum encryption is active. $greet.');
    } catch (_) {}
  }
  @override void initState() {
    super.initState(); loadVault();
    if (sessionUnlocked) {
      InstalledApps.getInstalledApps().then((a) { if (mounted) setState(() => allApps = a); }).catchError((_) {});
    }
    clockTimer = Timer.periodic(const Duration(milliseconds: 100), (_) { if (mounted) setState(() => now = DateTime.now()); });
    sideTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted || locked || showIntro || reveal < 4) return;
      setState(() {
        for (var i = 0; i < 5; i++) sideLines.add(autoPool[autoIndex++ % autoPool.length]);
        if (sideLines.length > 120) sideLines.removeRange(0, sideLines.length - 120); });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sideScroll.hasClients) sideScroll.jumpTo(sideScroll.position.maxScrollExtent); });
    });
    matrixTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (mounted && !locked) setState(() => matrixTick++); });
  }
  @override void dispose() {
    clockTimer?.cancel(); sideTimer?.cancel(); matrixTimer?.cancel();
    scroll.dispose(); sideScroll.dispose(); introScroll.dispose();
    tts.stop(); player.dispose(); super.dispose();
  }
  void add(String t) => addMany([t]);
  void addMany(List<String> ls) {
    setState(() { lines.addAll(ls); if (lines.length > 900) lines.removeRange(0, lines.length - 900); });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); });
  }
  void updateLive() {
    if (locked || filesMode) return;
    final line = 'ghost@hsisa:~\$ $input▌';
    setState(() {
      if (liveLine && lines.isNotEmpty) lines[lines.length - 1] = line;
      else { lines.add(line); liveLine = true; }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); });
  }
  void removeLive() {
    if (liveLine && lines.isNotEmpty) setState(() => lines.removeLast());
    liveLine = false;
  }
  Future<void> typeOut(List<String> ls) async {
    for (var i = 0; i < ls.length; i++) {
      if (!mounted) return;
      add(ls[i]); if (i % 2 == 0) keySound();
      await Future.delayed(const Duration(milliseconds: 35));
    }
  }
  void pressKey(String key) {
    if (busy || showIntro) return;
    keySound();
    if (key == '⌫') { if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1)); }
    else if (key == '⏎') { submit(); return; }
    else if (key == 'SPACE') setState(() => input += ' ');
    else if (key == '⇧' || key == '123' || key == '#+=') return;
    else setState(() => input += key);
    updateLive();
  }
  Future<void> startReveal() async {
    speakIntro();
    for (var i = 1; i <= 5; i++) {
      if (!mounted) return;
      setState(() => reveal = i); keySound();
      await Future.delayed(const Duration(milliseconds: 450));
    }
    await typeOut([
      'Initializing quantum encryption...','Access granted.','Running decryption algorithm...',
      'Initializing completed.','Ghost Console version 2.0-h','','users {','  hsisa: {','    uid: 1001',
      '    gid: 1001','    home: /home/hsisa','    shell: /bin/bash','  }','  ghost: {','    uid: 1337',
      '    gid: 1337','    home: /home/ghost','    shell: /bin/bash','  }','}','',
      'Type /help for commands','']);
  }
  Future<void> playIntro() async {
    setState(() { showIntro = true; introPhase = 0; introLines.clear(); reveal = 0; });
    final rnd = Random();
    String hex(int n) => List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    String ip() => '192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)}';
    const files = ['kernel','crypto','ghost','net','proxy','shell','root','memory','dns','ssh','core','vault'];
    const actions = ['loading','decrypting','patching','mounting','scanning','injecting','routing','syncing','verifying','bypassing','reading','writing'];
    final boot = List.generate(500, (i) {
      final t = '[${(i * 0.02).toStringAsFixed(3)}]';
      final f = files[rnd.nextInt(files.length)];
      final a = actions[rnd.nextInt(actions.length)];
      return switch (rnd.nextInt(12)) {
        0 => '$t $a /system/$f/${hex(6)}.so :: 0x${hex(8)} OK',
        1 => '$t handshake ${ip()}:${1024 + rnd.nextInt(60000)} :: token ${hex(12)}',
        2 => '$t $a block $i/500 [${'█' * (i % 20)}] ${rnd.nextInt(100)}%',
        3 => '$t ssh ghost@${ip()} -p ${22 + rnd.nextInt(9000)} :: key ${hex(10)}',
        4 => '$t dnsspoof -i eth${rnd.nextInt(4)} :: ${ip()} -> ${ip()}',
        5 => '$t $a memory 0x${hex(8)}-0x${hex(8)} :: ${rnd.nextInt(4096)} KB',
        6 => '$t proxy 127.0.0.1:${8000 + rnd.nextInt(999)} :: tunnel ${hex(8)} OPEN',
        7 => '$t $a /mnt/secret/$f/${hex(5)}.dat :: AES-${128 + rnd.nextInt(3) * 64}',
        8 => '$t ping ${ip()} time=${rnd.nextInt(90)}ms ttl=${32 + rnd.nextInt(96)}',
        9 => '$t $a core ${rnd.nextInt(8)} :: temp ${35 + rnd.nextInt(45)}C :: ${hex(6)}',
        10 => '$t chmod ${700 + rnd.nextInt(77)} /home/ghost/$f :: uid ${1000 + rnd.nextInt(900)}',
        _ => '$t $a $f :: ${hex(6)}:${hex(6)}:${hex(6)} :: DONE',
      };
    });
    final watch = Stopwatch()..start();
    for (var i = 0; i < boot.length; i += 5) {
      if (!mounted) return;
      setState(() => introLines.addAll(boot.sublist(i, min(i + 5, boot.length))));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (introScroll.hasClients) introScroll.jumpTo(introScroll.position.maxScrollExtent); });
      keySound();
      final wait = (i + 5) * 20 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
    }
    if (!mounted) return; setState(() => introPhase = 1); keySound();
    await Future.delayed(const Duration(milliseconds: 1300));
    if (!mounted) return; setState(() => introPhase = 2);
    await Future.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => showIntro = false);
    await startReveal();
  }
  Future<void> submit() async {
    final text = input.trim(); setState(() => input = '');
    if (!locked) { removeLive(); await runCommand(text); return; }
    if (!checkPassword(text)) {
      HapticFeedback.heavyImpact();
      setState(() => lockMsg = exitMode ? 'ACCESS DENIED // WRONG EXIT CODE' : 'ACCESS DENIED // TRY AGAIN');
      return;
    }
    if (exitMode) {
      ghostArmed = false; sessionUnlocked = false;
      try { await homeChannel.invokeMethod('openHomeSettings'); } catch (_) {}
      if (mounted) Navigator.pushAndRemoveUntil(context,
        MaterialPageRoute(builder: (_) => const ChatPage()), (r) => false);
      return;
    }
    var isHome = false;
    try { isHome = await homeChannel.invokeMethod<bool>('requestHome') ?? false; } catch (_) {}
    if (!isHome) {
      ghostArmed = false; HapticFeedback.heavyImpact();
      if (mounted) setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME');
      return;
    }
    ghostArmed = true; sessionUnlocked = true;
    setState(() { locked = false; lockMsg = 'ENTER PASSWORD'; showIntro = true; introPhase = 0; introLines.clear(); reveal = 0; });
    try { allApps = await InstalledApps.getInstalledApps(); } catch (_) { allApps = []; }
    await playIntro();
  }
  Future<void> fakeHack(String appName) async {
    final rnd = Random();
    final templates = [
      'resolving package :: $appName','handshake :: 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} OK',
      'loading module /system/app/$appName.so','bypass check ............ OK',
      'injecting intent :: android.intent.action.MAIN',
      'decrypting token [██████████] 100%','sync core ${rnd.nextInt(8)} :: ${40 + rnd.nextInt(60)}%',
      'quantum tunnel established :: port 9050','verifying signature ............ OK',
      'ssh-keygen -t rsa -b 4096','dnsspoof -i eth0 :: spoofing...','opening $appName ...'];
    add('----- LAUNCH SEQUENCE x7 :: $appName -----');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      if (!mounted) return;
      addMany(List.generate(7, (_) => templates[rnd.nextInt(templates.length)]));
      if (i % 3 == 0) keySound();
      final wait = (i + 1) * 70 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
    }
    add('> LAUNCHING $appName');
  }
  Future<void> launchApp(dynamic app) async {
    if (busy) return;
    keySound(); removeLive(); setState(() { busy = true; input = ''; filesMode = false; });
    try {
      await fakeHack(app.name);
      try { await homeChannel.invokeMethod('allowOnce', {'package': app.packageName}); } catch (_) {}
      await InstalledApps.startApp(app.packageName);
    } catch (_) { add('ERROR: could not open ${app.name}'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  List<dynamic> findApps(String code) => allApps.where((a) {
    final n = a.name.toLowerCase().trim();
    return n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[1];
  }).toList();
  Future<void> runCommand(String raw) async {
    var text = raw.trim(); var lower = text.toLowerCase();
    if (lower.startsWith('/')) { text = text.substring(1); lower = lower.substring(1); }
    if (text.isEmpty) return;
    if (lower == 'hsisa/' || lower == 'hsisa') {
      setState(() { filesMode = !filesMode; openFolder = null; });
      keySound();
      if (filesMode) await loadVault();
      else add('ghost@hsisa:~\$ /hsisa/ :: files closed');
      return;
    }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') {
      addMany(['help - apps - clear - khr - copy - flash - sakat - sys',
        '/hsisa/ -> hidden files + globe, again to go back',
        '/play go im -> open app','/9fal wp -> lock/unlock app','/9fal list - /hal',
        '/comment <desc> -> generate code','/islah -> fix copied code',
        '/hder <question> -> chat with AI','/note <text> - /notes']);
      return;
    }
    if (lower == 'clear') { setState(() => lines.clear()); liveLine = false; return; }
    if (lower == 'copy') {
      if (lastGenerated.isEmpty) add('Nothing to copy. Use /comment first.');
      else { await Clipboard.setData(ClipboardData(text: lastGenerated)); add('COPIED ✅'); }
      return;
    }
    if (lower == 'khr' || lower == 'exit' || lower == 'lock') {
      sessionUnlocked = false;
      setState(() { locked = true; exitMode = true; lockMsg = 'ENTER EXIT CODE'; input = ''; reveal = 0; filesMode = false; });
      return;
    }
    if (lower == 'flash') {
      var on = false;
      try { on = await homeChannel.invokeMethod<bool>('flash') ?? false; } catch (_) {}
      add(on ? 'FLASH :: ON 🔦' : 'FLASH :: OFF'); return;
    }
    if (lower == 'sakat') {
      var silent = false;
      try { silent = await homeChannel.invokeMethod<bool>('sakat') ?? false; } catch (_) {}
      add(silent ? 'SILENT MODE :: ON 🔇' : 'SILENT MODE :: OFF 🔊'); return;
    }
    if (lower == 'sys') {
      var level = -1;
      try { level = await Battery().batteryLevel; } catch (_) {}
      addMany(['BATTERY :: $level%','APPS LOADED :: ${allApps.length}','GHOST ARMED :: $ghostArmed']);
      return;
    }
    if (lower.startsWith('note ')) {
      try { await homeChannel.invokeMethod('noteAdd', {'note': text.substring(5).trim()}); } catch (_) {}
      add('NOTE SAVED 🔒'); return;
    }
    if (lower == 'notes') {
      var notes = '';
      try { notes = await homeChannel.invokeMethod<String>('notesGet') ?? ''; } catch (_) {}
      if (notes.trim().isEmpty) add('No notes yet. Use /note + text');
      else addMany(notes.trim().split('\n'));
      return;
    }
    if (lower == 'hal') {
      try { await homeChannel.invokeMethod('setLocked', {'packages': <String>[]}); } catch (_) {}
      add('ALL APPS UNLOCKED 🔓'); return;
    }
    if (lower == 'islah' || lower == 'fix') {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final code = data?.text?.trim() ?? '';
      if (code.isEmpty) { add('ERROR: copy the code first, then /islah'); return; }
      setState(() => busy = true);
      add('FIXING CODE :: ${code.split('\n').length} lines');
      final out = await aiText(code, tokens: 3000,
        system: 'You are a code fixer inside a terminal. The user pasted code that has errors. Reply with ONLY the complete fixed code, ready to copy-paste, no explanation. Keep the same language and structure, fix only what is broken.');
      if (out == null) add('ERROR: server busy, try again.');
      else {
        lastGenerated = out;
        add('----- FIXED CODE -----');
        await typeOut(out.split('\n'));
        add('----- END -----'); add('Type /copy to copy the fixed code');
      }
      if (mounted) setState(() => busy = false);
      return;
    }
    if (lower.startsWith('hder ') || lower.startsWith('chat ')) {
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      setState(() => busy = true); add('HSISA AI :: thinking...');
      final out = await aiText(prompt, hist: aiHistory,
        system: 'أنت Hsisa، مساعد ذكي ودود داخل terminal. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن مختصراً، جوج سطور على الأكثر إلا طلب تفصيل.');
      if (out == null) add('ERROR: server busy, try again.');
      else {
        aiHistory.add({'role': 'user', 'text': prompt});
        aiHistory.add({'role': 'model', 'text': out});
        if (aiHistory.length > 20) aiHistory.removeRange(0, aiHistory.length - 20);
        await typeOut(out.split('\n').map((l) => 'HSISA :: $l').toList());
      }
      if (mounted) setState(() => busy = false);
      return;
    }
    if (lower.startsWith('comment ') || lower.startsWith('code ')) {
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      setState(() => busy = true); add('GENERATING CODE :: $prompt');
      final out = await aiText(prompt, tokens: 3000,
        system: 'You are a code generator inside a terminal. The user describes code they want, possibly in Moroccan Darija. Reply with ONLY the code, complete and ready to copy-paste, no explanation. If language is not specified, use Dart/Flutter.');
      if (out == null) add('ERROR: server busy, try again.');
      else {
        lastGenerated = out;
        add('----- GENERATED CODE -----');
        await typeOut(out.split('\n'));
        add('----- END -----'); add('Type /copy to copy this code');
      }
      if (mounted) setState(() => busy = false);
      return;
    }
    setState(() => busy = true);
    try { if (allApps.isEmpty) allApps = await InstalledApps.getInstalledApps(); }
    catch (_) { add('ERROR: no permission to read apps'); setState(() => busy = false); return; }
    if (lower == 'apps') {
      await typeOut(allApps.map((a) => a.name.toString()).toList());
      setState(() => busy = false); return;
    }
    if (lower == '9fal list') {
      List<dynamic> lockedPkgs = [];
      try { lockedPkgs = await homeChannel.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
      if (lockedPkgs.isEmpty) add('No locked apps. Use /9fal wp');
      for (final pkg in lockedPkgs) {
        final app = allApps.where((a) => a.packageName == pkg).toList();
        add('🔒 ${app.isEmpty ? pkg : app.first.name}');
      }
      setState(() => busy = false); return;
    }
    if (lower.startsWith('9fal')) {
      final code = lower.substring(4).trim();
      if (code.length < 2) { add('Usage: /9fal wp'); setState(() => busy = false); return; }
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); setState(() => busy = false); return; }
      final app = found.first;
      List<dynamic> lockedPkgs = [];
      try { lockedPkgs = await homeChannel.invokeMethod<List<dynamic>>('getLocked') ?? []; } catch (_) {}
      final packages = lockedPkgs.map((e) => e.toString()).toList();
      if (packages.contains(app.packageName)) {
        packages.remove(app.packageName); add('🔓 UNLOCKED :: ${app.name}');
      } else {
        packages.add(app.packageName); add('🔒 LOCKED :: ${app.name}');
        add('Enable Accessibility for hsisa once, or it will not block.');
        try { await homeChannel.invokeMethod('openAccessibility'); } catch (_) {}
      }
      try { await homeChannel.invokeMethod('setLocked', {'packages': packages}); } catch (_) {}
      setState(() => busy = false); return;
    }
    if (lower.startsWith('play go')) {
      final code = lower.substring(7).trim();
      if (code.length < 2) { add('Usage: /play go im'); setState(() => busy = false); return; }
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); setState(() => busy = false); return; }
      if (found.length > 1) add('Found ${found.length}: ${found.map((a) => a.name).join(', ')}');
      setState(() => busy = false);
      await launchApp(found.first); return;
    }
    final search = {'ig': 'instagram', 'wa': 'whatsapp'}[lower] ?? lower;
    final found = allApps.where((a) => a.name.toLowerCase().contains(search)).toList();
    if (found.isEmpty) { add('App not found: $lower'); setState(() => busy = false); return; }
    setState(() => busy = false);
    await launchApp(found.first);
  }
  Widget chip(String label, VoidCallback fn) => Padding(padding: const EdgeInsets.only(right: 8),
    child: InkWell(onTap: fn, child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(border: Border.all(color: purple.withOpacity(0.8)), borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 14)))));
  Widget systemResult() {
    final q = input.trim().toLowerCase();
    final sugg = (locked || q.isEmpty || q.startsWith('/')) ? <dynamic>[]
        : allApps.where((a) => a.name.toLowerCase().contains(q)).take(8).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Text('SYSTEM RESULT', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 12))),
      SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10), children: [
          if (sugg.isEmpty) ...[
            chip('Apps', () => runCommand('apps')),
            chip('flash', () => runCommand('flash')),
            chip('sys', () => runCommand('sys')),
            chip('notes', () => runCommand('notes')),
          ] else for (final app in sugg) chip(app.name, () => launchApp(app)),
        ])),
    ]);
  }
  Widget folder(String name, {double size = 34, double icon = 24, double font = 7}) => InkWell(
    onTap: () async {
      keySound();
      setState(() { filesMode = true; openFolder = name; });
      await loadVault();
    },
    onLongPress: () async {
      if (vaultDir == null) return;
      final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF141422),
        title: Text('تمسح $name؟', style: const TextStyle(color: purple, fontFamily: 'monospace')),
        content: const Text('غادي يتمسح الملف وكلشي اللي فيه.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('لا', style: TextStyle(color: Colors.white70))),
          TextButton(onPressed: () => Navigator.pop(context, true),
            child: const Text('مسح', style: TextStyle(color: Colors.red))),
        ]));
      if (ok == true) {
        await Directory('${vaultDir!.path}/$name').delete(recursive: true);
        if (openFolder == name) openFolder = null;
        await loadVault();
      }
    },
    child: SizedBox(width: size, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.folder, color: Colors.white, size: icon),
      Text(name, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: font)),
    ])));
  Widget vaultBtn(String label, VoidCallback fn) => InkWell(onTap: fn, child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(border: Border.all(color: purple), borderRadius: BorderRadius.circular(8)),
    child: Text(label, style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12))));
  Widget filesScreen() => Expanded(child: Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
    child: Container(width: double.infinity,
      decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
      child: openFolder == null ? Column(children: [
        const Padding(padding: EdgeInsets.only(top: 10),
          child: Text('WORLD VIEW // /hsisa/',
            style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 13, letterSpacing: 2))),
        const SizedBox(height: 8),
        CustomPaint(size: const Size(190, 190), painter: GlobePainter(matrixTick)),
        const SizedBox(height: 10),
        vaultBtn('+ ملف جديد', createFolder),
        const SizedBox(height: 12),
        Expanded(child: vaultFolders.isEmpty
          ? const Center(child: Text('ما كاين حتى ملف دابا\nصاوب أول ملف وسميه',
              textAlign: TextAlign.center,
              style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 13, height: 1.6)))
          : SingleChildScrollView(child: Wrap(
              spacing: 14, runSpacing: 16, alignment: WrapAlignment.center, children: [
                for (final name in vaultFolders) folder(name, size: 62, icon: 46, font: 11),
              ]))),
        const Padding(padding: EdgeInsets.only(bottom: 8),
          child: Text('Type /hsisa/ again to go back',
            style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 11))),
      ]) : Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 4), child: Row(children: [
          InkWell(onTap: () { keySound(); setState(() => openFolder = null); },
            child: const Text('← رجوع', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15))),
          const SizedBox(width: 10),
          Expanded(child: Text(openFolder!, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 15))),
          vaultBtn('+ تصويرة', addPhoto),
          const SizedBox(width: 5),
          vaultBtn('+ فيديو', addVideo),
          const SizedBox(width: 5),
          vaultBtn('+ مذكرة', addNote),
        ])),
        Expanded(child: vaultFiles.isEmpty
          ? const Center(child: Text('هاد الملف خاوي\nزيد تصويرة ولا فيديو ولا مذكرة',
              textAlign: TextAlign.center,
              style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 13, height: 1.6)))
          : GridView.builder(padding: const EdgeInsets.all(10),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: vaultFiles.length,
              itemBuilder: (_, i) {
                final file = vaultFiles[i];
                final path = file.path.toLowerCase();
                final isNote = path.endsWith('.txt');
                final isVideo = path.endsWith('.mp4') || path.endsWith('.mov');
                return InkWell(
                  onTap: () async {
                    if (isVideo) {
                      showDialog(context: context, builder: (_) => GhostVideo(file));
                    } else if (isNote) {
                      final text = await file.readAsString();
                      if (!mounted) return;
                      showDialog(context: context, builder: (_) => AlertDialog(
                        backgroundColor: const Color(0xFF141422),
                        content: SingleChildScrollView(child: SelectableText(text,
                          style: const TextStyle(color: Colors.white, fontFamily: 'monospace', height: 1.5))),
                        actions: [TextButton(onPressed: () => Navigator.pop(context),
                          child: const Text('سد', style: TextStyle(color: purple)))]));
                    } else {
                      showDialog(context: context, builder: (_) => Dialog(
                        backgroundColor: Colors.black,
                        child: Image.file(file, fit: BoxFit.contain)));
                    }
                  },
                  onLongPress: () async { await file.delete(); await loadVault(); },
                  child: isVideo
                    ? Container(decoration: BoxDecoration(color: const Color(0xFF1E1E2E),
                          border: Border.all(color: dim.withOpacity(0.7)),
                          borderRadius: BorderRadius.circular(8)),
                        child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(Icons.play_circle_fill, color: purple, size: 40),
                          SizedBox(height: 4),
                          Text('فيديو', style: TextStyle(color: Colors.white70, fontSize: 11)),
                        ]))
                    : isNote
                    ? Container(padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: const Color(0xFF1E1E2E),
                          border: Border.all(color: dim.withOpacity(0.7)),
                          borderRadius: BorderRadius.circular(8)),
                        child: FutureBuilder<String>(future: file.readAsString(),
                          builder: (_, snap) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Icon(Icons.sticky_note_2, color: purple, size: 20),
                              const SizedBox(height: 4),
                              Expanded(child: Text(snap.data ?? '',
                                style: const TextStyle(color: Colors.white70, fontSize: 10, height: 1.3))),
                            ])))
                    : ClipRRect(borderRadius: BorderRadius.circular(8),
                        child: Image.file(file, fit: BoxFit.cover)));
              })),
        const Padding(padding: EdgeInsets.only(bottom: 8),
          child: Text('ضغط طويل على أي حاجة باش تمسحها',
            style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 11))),
      ]))));
  Widget keyBtn(String label, {int flex = 1}) => Expanded(flex: flex, child: InkWell(
    onTap: () => pressKey(label),
    child: Container(height: 52, alignment: Alignment.center,
      child: label == 'SPACE'
        ? Container(height: 44, margin: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(border: Border.all(color: purple), borderRadius: BorderRadius.circular(8)))
        : Text(label, style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 21)))));
  Widget keyboard() {
    const rows = [['q','w','e','r','t','y','u','i','o','p'],
      ['a','s','d','f','g','h','j','k','l','_'],['⇧','z','x','c','v','b','n','m','⌫']];
    return Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 8), child: Column(children: [
      for (final row in rows) Row(children: [for (final k in row) keyBtn(k)]),
      Row(children: [keyBtn('/'), keyBtn('123', flex: 2), keyBtn('SPACE', flex: 5), keyBtn('#+=', flex: 2)]),
    ]));
  }
  Widget lockScreen() => Expanded(child: Container(color: Colors.black, alignment: Alignment.center,
    child: Container(width: 300, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
      decoration: BoxDecoration(border: Border.all(color: purple, width: 1.6),
        boxShadow: [BoxShadow(color: purple.withOpacity(0.35), blurRadius: 22)]),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.lock, color: purple, size: 52), const SizedBox(height: 16),
        Text(exitMode ? 'GHOST // EXIT LOCK' : 'GHOST // LOCKED',
          style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15, letterSpacing: 2)),
        const SizedBox(height: 10),
        Text(lockMsg, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 13)),
        const SizedBox(height: 20),
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(border: Border.all(color: dim)), alignment: Alignment.center,
          child: Text(input.isEmpty ? '_ _ _ _ _ _ _' : '●' * input.length,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, letterSpacing: 4))),
      ]))));
  Widget introScreen() {
    if (introPhase == 0) return Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(6, 40, 6, 6),
      child: ListView.builder(controller: introScroll, itemCount: introLines.length,
        itemBuilder: (_, i) => Text(introLines[i], maxLines: 1, softWrap: false,
          style: const TextStyle(color: Colors.red, fontFamily: 'monospace', fontSize: 13, height: 1.25))));
    if (introPhase == 1) return Container(color: Colors.black, alignment: Alignment.center,
      child: Container(padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
        decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 1.6),
          boxShadow: [BoxShadow(color: purple.withOpacity(0.6), blurRadius: 24)]),
        child: const Text('GHOST-UI', style: TextStyle(color: Colors.white, fontFamily: 'monospace',
          fontSize: 30, fontWeight: FontWeight.bold, letterSpacing: 2))));
    return Container(color: Colors.black, alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: TweenAnimationBuilder<double>(tween: Tween(begin: 60, end: 280),
        duration: const Duration(milliseconds: 900), curve: Curves.easeOut,
        builder: (_, h, child) => Container(width: double.infinity, height: h,
          decoration: BoxDecoration(border: Border.all(color: Colors.white70)),
          alignment: Alignment.center, child: child),
        child: const Text('Welcome back, hsisa',
          style: TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 16))));
  }
  @override Widget build(BuildContext context) {
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sec = now.second.toString().padLeft(2, '0');
    const days = ['MON','TUE','WED','THU','FRI','SAT','SUN'];
    return PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) {},
      child: Scaffold(backgroundColor: Colors.black, body: SafeArea(child: Stack(children: [
      Column(children: [
        if (locked) lockScreen(),
        if (!locked && filesMode) filesScreen(),
        if (!locked && !filesMode) ...[
          if (reveal >= 5) Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 165, height: 165, child: Stack(alignment: Alignment.center, children: [
                CustomPaint(size: const Size(165, 165), painter: ClockPainter(now)),
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(days[now.weekday - 1], style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12, letterSpacing: 2)),
                  Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(time, style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 27, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 3),
                    Text(sec, style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14)),
                  ]),
                  Text('${now.day}', style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 13)),
                ]),
              ])),
              const SizedBox(width: 10),
              Expanded(child: Container(height: 165,
                decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.6))),
                child: ClipRect(child: CustomPaint(size: const Size(double.infinity, 165),
                  painter: MatrixPainter(matrixTick))))),
            ])) else const SizedBox(height: 171),
          if (reveal >= 3) const Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Align(alignment: Alignment.centerLeft,
              child: Text('⚒ console', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14))))
          else const SizedBox(height: 26),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(flex: 7, child: reveal >= 3 ? Container(padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                child: ListView.builder(controller: scroll, itemCount: lines.length,
                  itemBuilder: (_, i) => Text(lines[i],
                    style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12.5, height: 1.35))))
                : const SizedBox()),
              const SizedBox(width: 8),
              Expanded(flex: 3, child: reveal >= 4 ? Column(children: [
                Container(height: 160, width: double.infinity, padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                  child: ListView.builder(controller: sideScroll, itemCount: sideLines.length,
                    itemBuilder: (_, i) => Text(sideLines[i], maxLines: 1, softWrap: false,
                      style: const TextStyle(color: dim, fontFamily: 'monospace', fontSize: 7.5, height: 1.3)))),
                const SizedBox(height: 8),
                Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                  child: Column(children: [
                    const Text('WORLD VIEW', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 9, letterSpacing: 1)),
                    const SizedBox(height: 4),
                    CustomPaint(size: const Size(105, 105), painter: GlobePainter(matrixTick)),
                    const SizedBox(height: 6),
                    if (vaultFolders.isEmpty)
                      const Text('no files', style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 9))
                    else Wrap(spacing: 2, runSpacing: 6, alignment: WrapAlignment.center, children: [
                      for (final name in vaultFolders.take(6)) folder(name),
                    ]),
                  ])),
                const Expanded(child: SizedBox()),
              ]) : const SizedBox()),
            ]))),
          if (reveal >= 4) systemResult() else const SizedBox(height: 64),
        ],
        if (locked || reveal >= 2) Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Row(children: [
          Expanded(child: Text(
            input.isEmpty ? (locked ? 'Enter code' : '/hder ...') : (locked ? '●' * input.length : input),
            style: TextStyle(color: input.isEmpty ? dim : purple, fontFamily: 'monospace', fontSize: 19,
              decoration: TextDecoration.underline, decorationColor: purple))),
          InkWell(onTap: () async {
            keySound();
            final data = await Clipboard.getData(Clipboard.kTextPlain);
            final pasted = (data?.text ?? '').replaceAll('\n', ' ').trim();
            if (pasted.isNotEmpty) { setState(() => input += pasted); updateLive(); }
          }, child: const Text('📋', style: TextStyle(fontSize: 22))),
          const SizedBox(width: 14),
          if (input.isNotEmpty) InkWell(onTap: () { keySound(); setState(() => input = ''); updateLive(); },
            child: const Text('✕', style: TextStyle(color: purple, fontSize: 24))),
          const SizedBox(width: 14),
          InkWell(onTap: () { keySound(); submit(); },
            child: const Text('⏎', style: TextStyle(color: purple, fontSize: 26))),
        ])) else const SizedBox(height: 36),
        if (locked || reveal >= 1) keyboard() else const SizedBox(height: 220),
      ]),
      if (showIntro) Positioned.fill(child: introScreen()),
    ]))));
  }
}

class GlobePainter extends CustomPainter {
  final int tick; GlobePainter(this.tick);
  @override void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2), r = size.width / 2 - 3;
    const purple = Color(0xFFA855F7);
    canvas.drawCircle(center, r, Paint()..color = purple.withOpacity(0.12));
    canvas.drawCircle(center, r, Paint()..color = purple.withOpacity(0.9)
      ..style = PaintingStyle.stroke..strokeWidth = 1.4);
    final line = Paint()..color = purple.withOpacity(0.45)
      ..style = PaintingStyle.stroke..strokeWidth = 0.8;
    for (final f in const [-0.66, -0.33, 0.0, 0.33, 0.66]) {
      final y = center.dy + f * r, w = r * sqrt(1 - f * f);
      canvas.drawOval(Rect.fromCenter(center: Offset(center.dx, y), width: w * 2, height: w * 0.36), line);
    }
    final phase = tick * 0.06;
    for (var i = 0; i < 6; i++) {
      final a = phase + i * pi / 6;
      final w = (r * cos(a)).abs();
      canvas.drawOval(Rect.fromCenter(center: center, width: max(w * 2, 0.1), height: r * 2), line);
    }
    final rnd = Random(42);
    final dot = Paint()..color = Colors.white.withOpacity(0.85);
    for (var i = 0; i < 90; i++) {
      final lat = (rnd.nextDouble() - 0.5) * pi * 0.9;
      final lon = rnd.nextDouble() * 2 * pi + phase;
      if (cos(lon) <= 0) continue;
      canvas.drawCircle(Offset(center.dx + r * cos(lat) * sin(lon), center.dy - r * sin(lat)), 1.3, dot);
    }
  }
  @override bool shouldRepaint(GlobePainter old) => old.tick != tick;
}
class MatrixPainter extends CustomPainter {
  final int tick; MatrixPainter(this.tick);
  @override void paint(Canvas canvas, Size size) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@#%&*+=<>:/\\|';
    final cols = (size.width / 8).floor(), rows = (size.height / 9).floor();
    for (var c = 0; c < cols; c++) {
      for (var r = 0; r < rows; r++) {
        final rnd = Random(c * 1000 + r * 37 + tick ~/ 3);
        final ch = chars[rnd.nextInt(chars.length)];
        final bright = rnd.nextInt(10) == 0;
        TextPainter(text: TextSpan(text: ch, style: TextStyle(
          color: bright ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1).withOpacity(0.55 + rnd.nextDouble() * 0.45),
          fontFamily: 'monospace', fontSize: 7)), textDirection: TextDirection.ltr)
          ..layout()..paint(canvas, Offset(c * 8.0, r * 9.0));
      }
    }
  }
  @override bool shouldRepaint(MatrixPainter old) => old.tick != tick;
}
class ClockPainter extends CustomPainter {
  final DateTime now; ClockPainter(this.now);
  @override void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2), radius = size.width / 2;
    const purple = Color(0xFFA855F7);
    final ring = Paint()..color = purple.withOpacity(0.85)..style = PaintingStyle.stroke..strokeWidth = 1.6;
    canvas.drawCircle(center, radius - 4, ring);
    canvas.drawCircle(center, radius - 18, ring..color = purple.withOpacity(0.35));
    for (var i = 0; i < 60; i++) {
      final angle = i * pi / 30, long = i % 5 == 0;
      canvas.drawLine(
        center + Offset(cos(angle - pi / 2) * (radius - (long ? 16 : 10)), sin(angle - pi / 2) * (radius - (long ? 16 : 10))),
        center + Offset(cos(angle - pi / 2) * (radius - 4), sin(angle - pi / 2) * (radius - 4)),
        Paint()..color = i == 0 ? Colors.red : purple.withOpacity(long ? 0.95 : 0.45)..strokeWidth = long ? 2.4 : 1);
    }
    void hand(double f, double len, double w, Color col) {
      final a = f * 2 * pi - pi / 2;
      canvas.drawLine(center, center + Offset(cos(a) * len, sin(a) * len),
        Paint()..color = col..strokeWidth = w..strokeCap = StrokeCap.round);
    }
    hand((now.second + now.millisecond / 1000) / 60, radius - 24, 1.6, Colors.red);
    hand((now.minute + now.second / 60) / 60, radius - 34, 3, purple);
    hand(((now.hour % 12) + now.minute / 60) / 12, radius - 52, 4.5, Colors.white);
    canvas.drawCircle(center, 4, Paint()..color = purple);
  }
  @override bool shouldRepaint(ClockPainter old) => old.now != now;
}
