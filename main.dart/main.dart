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
bool ghostArmed = false, sessionUnlocked = false;
const homeChannel = MethodChannel('hsisa/home');
void main() => runApp(const HsisaApp());
class HsisaApp extends StatefulWidget { const HsisaApp({super.key});
  @override State<HsisaApp> createState() => _HsisaAppState(); }
class _HsisaAppState extends State<HsisaApp> with WidgetsBindingObserver {
  @override void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); }
  @override void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s != AppLifecycleState.resumed) return;
    var pending = false;
    try { pending = await homeChannel.invokeMethod<bool>('consumeLock') ?? false; } catch (_) {}
    if (pending) { sessionUnlocked = false;
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const GhostPage()), (r) => false); }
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
        final req = await client.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey'));
        req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        req.headers.set('x-goog-api-key', geminiApiKey);
        req.add(utf8.encode(jsonEncode({
          if (system != null) 'systemInstruction': {'parts': [{'text': system}]},
          'contents': [if (hist != null) for (final h in hist) {'role': h['role'], 'parts': [{'text': h['text']}]},
            {'role': 'user', 'parts': [{'text': prompt}]}],
          'generationConfig': {'maxOutputTokens': tokens, 'temperature': 0.7}})));
        final res = await req.close().timeout(const Duration(seconds: 20));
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
  for (final cfg in [['https://api.groq.com/openai/v1/chat/completions', groqApiKey, 'openai/gpt-oss-120b'],
      ['https://openrouter.ai/api/v1/chat/completions', openRouterApiKey, 'openai/gpt-oss-120b:free']]) {
    if (cfg[1].isEmpty) continue;
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(cfg[0]));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cfg[1]}');
      req.add(utf8.encode(jsonEncode({'model': cfg[2], 'max_tokens': tokens, 'temperature': 0.7, 'messages': [
        if (system != null) {'role': 'system', 'content': system},
        if (hist != null) for (final h in hist) {'role': h['role'] == 'model' ? 'assistant' : 'user', 'content': h['text']},
        {'role': 'user', 'content': prompt}]})));
      final res = await req.close().timeout(const Duration(seconds: 20));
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
      final req = await client.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey'));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set('x-goog-api-key', geminiApiKey);
      req.add(utf8.encode(jsonEncode({'contents': [{'role': 'user', 'parts': [
        {'text': prompt}, if (input != null) {'inlineData': {'mimeType': mime, 'data': base64Encode(input)}}]}],
        'generationConfig': {'responseModalities': ['TEXT', 'IMAGE']}})));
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
class ChatMessage { final String text; final bool isUser; final Uint8List? imageBytes;
  const ChatMessage(this.text, this.isUser, [this.imageBytes]); }
class ChatPage extends StatefulWidget { const ChatPage({super.key});
  @override State<ChatPage> createState() => _ChatPageState(); }
class _ChatPageState extends State<ChatPage> {
  final controller = TextEditingController(), scrollController = ScrollController(), picker = ImagePicker();
  HsisaMode mode = HsisaMode.chat; XFile? selectedImage; bool isLoading = false;
  String? lastText; HsisaMode lastMode = HsisaMode.chat; Uint8List? lastImageBytes; String lastMime = 'image/jpeg';
  List<Map<String, dynamic>> convos = []; String currentId = '';
  List<ChatMessage> messages = [const ChatMessage('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور خيالية، ونبدلو تصاورك.', false)];
  String get hint => mode == HsisaMode.chat ? 'كتب سؤالك هنا...' : mode == HsisaMode.image ? 'وصف التصويرة اللي بغيتي نصاوب ليك...' : 'شنو بغيتي نبدل في هاد التصويرة؟';
  @override void initState() { super.initState(); loadConvos(); }
  @override void dispose() { controller.dispose(); scrollController.dispose(); super.dispose(); }
  Future<File> convosFile() async { final d = await getApplicationDocumentsDirectory();
    return File('${d.path}/hsisa_convos.json'); }
  Map<String, dynamic> msgToJson(ChatMessage m) => {'t': m.text, 'u': m.isUser,
    if (m.imageBytes != null) 'i': base64Encode(m.imageBytes!)};
  ChatMessage msgFromJson(Map<String, dynamic> j) => ChatMessage(j['t']?.toString() ?? '',
    j['u'] == true, j['i'] == null ? null : base64Decode(j['i'].toString()));
  Future<void> loadConvos() async {
    try { final f = await convosFile();
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        convos = list.map((e) => Map<String, dynamic>.from(e as Map)).toList(); }
    } catch (_) { convos = []; }
    if (convos.isEmpty) { currentId = '${DateTime.now().millisecondsSinceEpoch}';
      convos = [{'id': currentId, 'title': 'محادثة جديدة', 'msgs': messages.map(msgToJson).toList()}]; }
    else { currentId = convos.first['id'].toString();
      messages = (convos.first['msgs'] as List).map((e) => msgFromJson(Map<String, dynamic>.from(e as Map))).toList(); }
    if (mounted) setState(() {}); scrollBottom();
  }
  Future<void> saveConvos() async {
    final i = convos.indexWhere((c) => c['id'] == currentId);
    if (i < 0) return;
    convos[i]['msgs'] = messages.map(msgToJson).toList();
    final firstUser = messages.where((m) => m.isUser).toList();
    if (firstUser.isNotEmpty && convos[i]['title'] == 'محادثة جديدة') {
      final t = firstUser.first.text;
      convos[i]['title'] = t.length > 30 ? t.substring(0, 30) : t; }
    try { await (await convosFile()).writeAsString(jsonEncode(convos)); } catch (_) {}
  }
  void newConvo() { saveConvos();
    setState(() { currentId = '${DateTime.now().millisecondsSinceEpoch}';
      messages = [const ChatMessage('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور خيالية، ونبدلو تصاورك.', false)];
      convos.insert(0, {'id': currentId, 'title': 'محادثة جديدة', 'msgs': messages.map(msgToJson).toList()}); });
    saveConvos(); }
  void openConvo(Map<String, dynamic> c) { saveConvos();
    setState(() { currentId = c['id'].toString();
      messages = (c['msgs'] as List).map((e) => msgFromJson(Map<String, dynamic>.from(e as Map))).toList(); });
    scrollBottom(); }
  Future<void> showConvos() async {
    await showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF141422),
      title: const Text('المحادثات', style: TextStyle(color: Colors.white)),
      content: SizedBox(width: double.maxFinite, child: ListView(shrinkWrap: true, children: [
        for (final c in convos) ListTile(
          title: Text(c['title']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c['id'] == currentId ? const Color(0xFFA855F7) : Colors.white)),
          onTap: () { Navigator.pop(ctx); openConvo(c); },
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(icon: const Icon(Icons.edit, color: Colors.white70, size: 20), onPressed: () async {
              final ctrl = TextEditingController(text: c['title']?.toString() ?? '');
              final name = await showDialog<String>(context: ctx, builder: (ctx2) => AlertDialog(
                backgroundColor: const Color(0xFF1E1E2E),
                title: const Text('سمية جديدة', style: TextStyle(color: Colors.white)),
                content: TextField(controller: ctrl, autofocus: true, style: const TextStyle(color: Colors.white)),
                actions: [TextButton(onPressed: () => Navigator.pop(ctx2, ctrl.text.trim()),
                  child: const Text('حفظ'))]));
              ctrl.dispose();
              if (name != null && name.isNotEmpty) { c['title'] = name; await saveConvos();
                if (ctx.mounted) Navigator.pop(ctx); showConvos(); } }),
            IconButton(icon: const Icon(Icons.delete, color: Colors.red, size: 20), onPressed: () async {
              convos.remove(c);
              if (convos.isEmpty) { Navigator.pop(ctx); newConvo(); return; }
              if (c['id'] == currentId) openConvo(convos.first); else await saveConvos();
              if (ctx.mounted) Navigator.pop(ctx); showConvos(); })]))])),
      actions: [TextButton(onPressed: () { Navigator.pop(ctx); newConvo(); },
          child: const Text('+ محادثة جديدة')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('سد'))]));
  }
  void scrollBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (scrollController.hasClients) scrollController.animateTo(scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300), curve: Curves.easeOut); });
  Future<void> pickImage() async { final img = await picker.pickImage(source: ImageSource.gallery);
    if (img != null) setState(() { selectedImage = img; mode = HsisaMode.edit; }); }
  Future<void> send({bool regen = false}) async {
    if (isLoading) return;
    if (!regen && controller.text.trim() == '/hsisa') { controller.clear();
      Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage())); return; }
    final String text; final HsisaMode sendMode; Uint8List? imgBytes; var mime = 'image/jpeg';
    if (regen) { if (lastText == null) return;
      text = lastText!; sendMode = lastMode; imgBytes = lastImageBytes; mime = lastMime;
      if (messages.isNotEmpty && !messages.last.isUser) setState(() => messages.removeLast());
    } else { text = controller.text.trim();
      if (text.isEmpty || (mode == HsisaMode.edit && selectedImage == null)) return;
      sendMode = mode; controller.clear();
      if (selectedImage != null) { imgBytes = await selectedImage!.readAsBytes();
        final p = selectedImage!.path.toLowerCase();
        mime = p.endsWith('.png') ? 'image/png' : p.endsWith('.webp') ? 'image/webp' : 'image/jpeg'; }
      lastText = text; lastMode = sendMode; lastImageBytes = imgBytes; lastMime = mime;
      setState(() { messages.add(ChatMessage(text, true, imgBytes)); selectedImage = null; }); }
    setState(() => isLoading = true); scrollBottom(); saveConvos();
    try {
      if (sendMode == HsisaMode.chat) {
        final hist = messages.where((m) => m.text.isNotEmpty).map((m) => {'role': m.isUser ? 'user' : 'model', 'text': m.text}).toList();
        final out = await aiText(text, hist: hist.length > 20 ? hist.sublist(hist.length - 20) : hist,
          system: 'أنت Hsisa، مساعد ذكي ودود. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن مختصراً، جوج سطور على الأكثر إلا طلب تفصيل.');
        if (mounted) setState(() => messages.add(ChatMessage(out ?? 'السيرفر عامر دابا، عاود من بعد شوية.', false)));
      } else { final bytes = await aiImage(text, imgBytes, mime);
        if (bytes != null) { try { final d = await getApplicationDocumentsDirectory();
          final dir = Directory('${d.path}/hsisa_vault/tsawer');
          await dir.create(recursive: true);
          await File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg').writeAsBytes(bytes); } catch (_) {} }
        if (mounted) setState(() => messages.add(ChatMessage(bytes == null ? 'السيرفر عامر دابا، عاود من بعد شوية.' : 'ها هي التصويرة اللي صاوبت ليك، تحفظات في /k في ملف tsawer.', false, bytes))); }
    } catch (_) { if (mounted) setState(() => messages.add(const ChatMessage('وقع شي خطأ، عاود جرب.', false))); }
    finally { if (mounted) setState(() => isLoading = false); scrollBottom(); saveConvos(); }
  }
  Widget modeBtn(String label, HsisaMode v, IconData icon) => Expanded(child: InkWell(
    onTap: () => setState(() => mode = v), borderRadius: BorderRadius.circular(16),
    child: Container(padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(color: mode == v ? const Color(0xFF7C3AED) : Colors.transparent, borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, size: 18), const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13))]))));
  Widget smallBtn(IconData icon, String label, VoidCallback fn) => InkWell(onTap: fn,
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15, color: Colors.white70),
        const SizedBox(width: 4), Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70))])));
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: const Color(0xFF141422),
      actions: [IconButton(onPressed: newConvo, icon: const Icon(Icons.add_comment_outlined)),
        IconButton(onPressed: showConvos, icon: const Icon(Icons.forum_outlined))],
      title: const Row(children: [
      CircleAvatar(backgroundColor: Color(0xFF8B5CF6), child: Icon(Icons.auto_awesome, color: Colors.white)),
      SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Hsisa', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        Text('هضرة • تصاور • تعديل', style: TextStyle(fontSize: 13, color: Colors.white70))])])),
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
              decoration: BoxDecoration(color: m.isUser ? const Color(0xFF7C3AED) : const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(20)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (m.imageBytes != null) ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(m.imageBytes!)),
                if (m.imageBytes != null) const SizedBox(height: 8),
                SelectableText(m.text, style: const TextStyle(fontSize: 16, height: 1.5)),
                if (!m.isUser) Wrap(children: [
                  smallBtn(Icons.copy, 'Copy', () => Clipboard.setData(ClipboardData(text: m.text))),
                  if (m.imageBytes != null) smallBtn(Icons.download, 'Save', () async {
                    try { await Gal.putImageBytes(m.imageBytes!, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}'); } catch (_) {} }),
                  if (i == messages.length - 1 && lastText != null && !isLoading)
                    smallBtn(Icons.refresh, 'Regenerate', () => send(regen: true))])])));
        })),
      if (selectedImage != null) Container(margin: const EdgeInsets.symmetric(horizontal: 12), padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [ClipRRect(borderRadius: BorderRadius.circular(10),
            child: Image.file(File(selectedImage!.path), width: 55, height: 55, fit: BoxFit.cover)),
          const SizedBox(width: 10), const Expanded(child: Text('التصويرة واجدة. كتب شنو بغيتي نبدل فيها.')),
          IconButton(onPressed: () => setState(() => selectedImage = null), icon: const Icon(Icons.close))])),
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
          style: IconButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, padding: const EdgeInsets.all(14)))]))),
    ]));
}
class GhostVideo extends StatefulWidget { final File file; const GhostVideo(this.file, {super.key});
  @override State<GhostVideo> createState() => _GhostVideoState(); }
class _GhostVideoState extends State<GhostVideo> {
  late final VideoPlayerController ctrl;
  @override void initState() { super.initState();
    ctrl = VideoPlayerController.file(widget.file)..initialize().then((_) { if (mounted) setState(() {}); ctrl.play(); }); }
  @override void dispose() { ctrl.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Dialog(backgroundColor: Colors.black,
    child: ctrl.value.isInitialized ? Column(mainAxisSize: MainAxisSize.min, children: [
      AspectRatio(aspectRatio: ctrl.value.aspectRatio, child: VideoPlayer(ctrl)),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(onPressed: () => setState(() => ctrl.value.isPlaying ? ctrl.pause() : ctrl.play()),
          icon: Icon(ctrl.value.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white)),
        IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white))])])
      : const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
}
class GhostPage extends StatefulWidget { const GhostPage({super.key});
  @override State<GhostPage> createState() => _GhostPageState(); }
class _GhostPageState extends State<GhostPage> {
  static Color purple = const Color(0xFFA855F7), dim = const Color(0xFF7C3AED);
  static const green = Color(0xFF22C55E);
  bool locked = !sessionUnlocked, exitMode = false, busy = false, showIntro = false,
      liveLine = false, filesMode = false, namingFolder = false, writingNote = false, searching = false, shift = false,
      xMode = false;
  int introPhase = 0, autoIndex = 0, tick = 0, reveal = sessionUnlocked ? 5 : 0, playerIndex = 0, histIndex = -1, kbMode = 0,
      xCounter = 0;
  double consoleFont = 12.5;
  String input = '', lockMsg = 'ENTER PASSWORD', lastGenerated = '', vaultQuery = '', pendingAction = '',
      welcomeGrey = '', welcomeGreen = '';
  String? renameFolderOld, renameFileOld;
  List<dynamic> pendingApps = [];
  DateTime now = DateTime.now();
  Timer? clockTimer, sideTimer, tickTimer, xTimer, thinkTimer;
  final scroll = ScrollController(), sideScroll = ScrollController(), introScroll = ScrollController(), xScroll = ScrollController();
  List<dynamic> allApps = [];
  final introLines = <String>[], sideLines = <String>[], cmdHistory = <String>[], xLines = <String>[];
  final aiHistory = <Map<String,String>>[];
  final players = List.generate(12, (_) => AudioPlayer());
  final glassPlayer = AudioPlayer();
  final tts = FlutterTts();
  Directory? vaultDir; List<String> vaultFolders = []; String? openFolder; List<File> vaultFiles = [];
  static const autoPool = ['auto eth1','iface eth1 inet dhcp','interface {','  eth0: {','    ipv4: 192.168.1.42/24',
    '    gateway: 192.168.1.1','    dns: 8.8.8.8','  }','}','fs {','  root: /dev/sda1','  secret: /dev/sdb1',
    '  mount: /mnt/secret','  type: crypto_fs','}','ssh-keygen -t rsa','secrets {','  root: "**********"',
    '  backdoor: "letmein"','}','dnsspoof -i eth0','proxy: 8080','SocksPort 9050','users { hsisa, ghost }',
    'ping 192.168.1.1 OK','decrypt [████] 100%',''];
  final lines = sessionUnlocked ? <String>['Ghost Console version 2.0-h','','Type /ch for commands',''] : <String>[];
  bool checkPassword(String t) => sha256.convert(utf8.encode(t)).toString() == sha256.convert(utf8.encode('_hsisa_')).toString();
  void keySound() { HapticFeedback.lightImpact();
    final p = players[playerIndex++ % players.length];
    p.stop().then((_) => p.play(AssetSource('key.mp3'), mode: PlayerMode.lowLatency))
      .catchError((_) {}); }
  Future<void> shatterSound() async {
    glassPlayer.stop().then((_) => glassPlayer.play(AssetSource('glass.mp3')))
      .catchError((_) {});
    for (var i = 0; i < 8; i++) {
      HapticFeedback.heavyImpact();
      await Future.delayed(const Duration(milliseconds: 110)); }
  }
  Future<void> loadVault() async {
    try { final base = await getApplicationDocumentsDirectory();
      vaultDir = Directory('${base.path}/hsisa_vault');
      if (!await vaultDir!.exists()) await vaultDir!.create(recursive: true);
      vaultFolders = vaultDir!.listSync().whereType<Directory>().map((d) => d.path.split('/').last).toList()..sort();
      if (openFolder != null) { final dir = Directory('${vaultDir!.path}/$openFolder');
        vaultFiles = dir.existsSync() ? dir.listSync().whereType<File>().toList() : [];
        vaultFiles.sort((a, b) => a.path.compareTo(b.path)); }
      if (mounted) setState(() {});
    } catch (e) { if (!locked) add('ERROR vault: $e'); }
  }
  void createFolder() { keySound(); setState(() { namingFolder = true; writingNote = false; searching = false; input = ''; }); }
  void addNote() { keySound(); setState(() { writingNote = true; namingFolder = false; searching = false; input = ''; }); }
  void startSearch() { keySound(); setState(() { searching = true; namingFolder = false; writingNote = false; input = vaultQuery; }); }
  Future<void> addPhoto() async {
    if (openFolder == null || vaultDir == null) return;
    final img = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (img == null) return;
    final ext = img.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    await File('${vaultDir!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.$ext').writeAsBytes(await img.readAsBytes());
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
  Future<void> speakIntro() async {
    final h = DateTime.now().hour;
    final greet = h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
    try { await tts.setLanguage('en-US'); await tts.setPitch(0.7); await tts.setSpeechRate(0.45);
      await tts.speak('Access granted. Welcome back, Hsisa. Quantum encryption is active. $greet.'); } catch (_) {}
  }
  @override void initState() {
    super.initState(); loadVault();
    for (final p in players) p.setReleaseMode(ReleaseMode.stop);
    if (sessionUnlocked) InstalledApps.getInstalledApps()
        .then((a) { if (mounted) setState(() => allApps = a); }).catchError((_) {});
    clockTimer = Timer.periodic(const Duration(milliseconds: 1000), (_) {
      if (mounted) setState(() => now = DateTime.now()); });
    sideTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || locked || showIntro || reveal < 4 || xMode) return;
      setState(() { for (var i = 0; i < 3; i++) sideLines.add(autoPool[autoIndex++ % autoPool.length]);
        if (sideLines.length > 90) sideLines.removeRange(0, sideLines.length - 90); });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sideScroll.hasClients) sideScroll.jumpTo(sideScroll.position.maxScrollExtent); }); });
    tickTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted && !locked && !xMode) setState(() => tick++); });
  }
  @override void dispose() { clockTimer?.cancel(); sideTimer?.cancel(); tickTimer?.cancel();
    xTimer?.cancel(); thinkTimer?.cancel();
    scroll.dispose(); sideScroll.dispose(); introScroll.dispose(); xScroll.dispose(); tts.stop();
    for (final p in players) p.dispose(); glassPlayer.dispose(); super.dispose(); }
  void toggleX() {
    if (xMode) { xTimer?.cancel(); xTimer = null;
      setState(() => xMode = false); add('X MODE :: OFF'); return; }
    setState(() { xMode = true; xLines.clear(); });
    final rnd = Random();
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || !xMode) return;
      setState(() {
        for (var i = 0; i < 15; i++) {
          xCounter++;
          final body = List.generate(40, (_) => chars[rnd.nextInt(chars.length)]).join();
          xLines.add('${xCounter.toRadixString(16).padLeft(6, '0')} $body'); }
        if (xLines.length > 140) xLines.removeRange(0, xLines.length - 140); });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (xScroll.hasClients) xScroll.jumpTo(xScroll.position.maxScrollExtent); }); });
  }
  void startThinking(String label) {
    add(label);
    final idx = lines.length - 1;
    var dots = 0;
    thinkTimer?.cancel();
    thinkTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!mounted || idx >= lines.length) return;
      dots = dots % 3 + 1;
      setState(() => lines[idx] = '$label${'.' * dots}'); });
  }
  void stopThinking() { thinkTimer?.cancel(); thinkTimer = null; }
  void add(String t) => addMany([t]);
  void addMany(List<String> ls) {
    setState(() { lines.addAll(ls); if (lines.length > 900) lines.removeRange(0, lines.length - 900); });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); }); }
  void updateLive() {
    if (locked || filesMode || xMode) return;
    final line = 'ghost@hsisa:~\$ $input▌';
    setState(() { if (liveLine && lines.isNotEmpty) lines[lines.length - 1] = line;
      else { lines.add(line); liveLine = true; } });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); }); }
  void removeLive() { if (liveLine && lines.isNotEmpty) setState(() => lines.removeLast()); liveLine = false; }
  Future<void> typeOut(List<String> ls) async {
    for (final line in ls) { if (!mounted) return;
      if (line.isEmpty) { add(''); continue; }
      final words = line.split(' ');
      add(words.first); keySound();
      var shown = words.first;
      for (var i = 1; i < words.length; i++) { if (!mounted) return;
        shown += ' ${words[i]}';
        setState(() => lines[lines.length - 1] = shown);
        keySound();
        await Future.delayed(const Duration(milliseconds: 45)); }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent); }); } }
  void pressKey(String key) {
    if (busy || showIntro) return;
    keySound();
    if (key == '⌫') { if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1)); }
    else if (key == '⏎') { submit(); return; }
    else if (key == 'SPACE') setState(() => input += ' ');
    else if (key == '⇧') { setState(() => shift = !shift); return; }
    else if (key == '123') { setState(() => kbMode = 1); return; }
    else if (key == '#+=') { setState(() => kbMode = 2); return; }
    else if (key == 'ABC') { setState(() => kbMode = 0); return; }
    else setState(() => input += shift && kbMode == 0 ? key.toUpperCase() : key);
    updateLive();
  }
  void historyMove(int dir) {
    if (cmdHistory.isEmpty) return;
    keySound();
    setState(() { histIndex = (histIndex + dir).clamp(-1, cmdHistory.length - 1);
      input = histIndex < 0 ? '' : cmdHistory[histIndex]; });
    updateLive();
  }
  Future<void> startReveal() async {
    speakIntro();
    for (var i = 1; i <= 5; i++) { if (!mounted) return;
      setState(() => reveal = i); keySound();
      await Future.delayed(const Duration(milliseconds: 450)); }
    await typeOut(['Initializing quantum encryption...','Access granted.','Running decryption algorithm...',
      'Initializing completed.','Ghost Console version 2.0-h','','users {','  hsisa: {','    uid: 1001',
      '    gid: 1001','    home: /home/hsisa','    shell: /bin/bash','  }','  ghost: {','    uid: 1337',
      '    gid: 1337','    home: /home/ghost','    shell: /bin/bash','  }','}','','Type /ch for commands','']);
  }
  Future<void> playIntro() async {
    setState(() { showIntro = true; introPhase = 0; introLines.clear(); reveal = 0;
      welcomeGrey = ''; welcomeGreen = ''; });
    final rnd = Random();
    String hex(int n) => List.generate(n, (_) => rnd.nextInt(16).toRadixString(16)).join();
    String ip() => '192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)}';
    const files = ['kernel','crypto','ghost','net','proxy','shell','root','memory','dns','ssh','core','vault'];
    const actions = ['loading','decrypting','patching','mounting','scanning','injecting','routing','syncing','verifying','bypassing','reading','writing'];
    final boot = List.generate(500, (i) {
      final t = '[${(i * 0.02).toStringAsFixed(3)}]';
      final f = files[rnd.nextInt(files.length)], a = actions[rnd.nextInt(actions.length)];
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
        _ => '$t $a $f :: ${hex(6)}:${hex(6)}:${hex(6)} :: DONE'}; });
    final watch = Stopwatch()..start();
    for (var i = 0; i < boot.length; i += 5) {
      if (!mounted) return;
      setState(() => introLines.addAll(boot.sublist(i, min(i + 5, boot.length))));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (introScroll.hasClients) introScroll.jumpTo(introScroll.position.maxScrollExtent); });
      keySound();
      final wait = (i + 5) * 20 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait)); }
    if (!mounted) return;
    setState(() => introPhase = 2);
    const greyText = 'GHOST-UI online hsisa';
    for (var i = 1; i <= greyText.length; i++) { if (!mounted) return;
      setState(() => welcomeGrey = greyText.substring(0, i)); keySound();
      await Future.delayed(const Duration(milliseconds: 90)); }
    await Future.delayed(const Duration(milliseconds: 350));
    const greenText = 'system online';
    for (var i = 1; i <= greenText.length; i++) { if (!mounted) return;
      setState(() => welcomeGreen = greenText.substring(0, i)); keySound();
      await Future.delayed(const Duration(milliseconds: 90)); }
    await Future.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    setState(() => introPhase = 3);
    shatterSound();
    await Future.delayed(const Duration(milliseconds: 950));
    if (mounted) setState(() => showIntro = false);
    await startReveal();
  }
  Future<void> submit() async {
    final text = input.trim(); setState(() => input = '');
    if (searching) { setState(() { searching = false; vaultQuery = text.toLowerCase(); }); return; }
    if (renameFolderOld != null) { final old = renameFolderOld; renameFolderOld = null;
      if (text.isNotEmpty && vaultDir != null) {
        try { await Directory('${vaultDir!.path}/$old')
            .rename('${vaultDir!.path}/${text.replaceAll(RegExp(r'[/\\]'), '_')}');
          if (openFolder == old) openFolder = text; } catch (e) { add('ERROR rename: $e'); }
        await loadVault(); } return; }
    if (renameFileOld != null) { final old = renameFileOld; renameFileOld = null;
      if (text.isNotEmpty && vaultDir != null && openFolder != null) {
        final ext = old!.contains('.') ? '.${old.split('.').last}' : '';
        try { await File('${vaultDir!.path}/$openFolder/$old')
            .rename('${vaultDir!.path}/$openFolder/${text.replaceAll(RegExp(r'[/\\]'), '_')}$ext'); }
        catch (e) { add('ERROR rename: $e'); }
        await loadVault(); } return; }
    if (namingFolder) { setState(() => namingFolder = false);
      if (text.isNotEmpty && vaultDir != null) {
        await Directory('${vaultDir!.path}/${text.replaceAll(RegExp(r'[/\\]'), '_')}').create(recursive: true);
        await loadVault(); } return; }
    if (writingNote) { setState(() => writingNote = false);
      if (text.isNotEmpty && vaultDir != null && openFolder != null) {
        await File('${vaultDir!.path}/$openFolder/${DateTime.now().millisecondsSinceEpoch}.txt').writeAsString(text);
        await loadVault(); } return; }
    if (!locked) { removeLive();
      if (text.isNotEmpty) { cmdHistory.insert(0, text); histIndex = -1; }
      await runCommand(text); return; }
    if (!checkPassword(text)) { HapticFeedback.heavyImpact();
      setState(() => lockMsg = exitMode ? 'ACCESS DENIED // WRONG EXIT CODE' : 'ACCESS DENIED // TRY AGAIN'); return; }
    if (exitMode) { ghostArmed = false; sessionUnlocked = false;
      try { await homeChannel.invokeMethod('openHomeSettings'); } catch (_) {}
      if (mounted) Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const ChatPage()), (r) => false);
      return; }
    var isHome = false;
    try { isHome = await homeChannel.invokeMethod<bool>('requestHome') ?? false; } catch (_) {}
    if (!isHome) { ghostArmed = false; HapticFeedback.heavyImpact();
      if (mounted) setState(() => lockMsg = 'ACCESS DENIED // SELECT HSISA AS HOME'); return; }
    ghostArmed = true; sessionUnlocked = true;
    setState(() { locked = false; lockMsg = 'ENTER PASSWORD'; showIntro = true; introPhase = 0; introLines.clear(); reveal = 0; });
    try { allApps = await InstalledApps.getInstalledApps(); } catch (_) { allApps = []; }
    await playIntro();
  }
  Future<void> fakeHack(String appName) async {
    final rnd = Random();
    final templates = ['resolving package :: $appName','handshake :: 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} OK',
      'loading module /system/app/$appName.so','bypass check ............ OK','injecting intent :: android.intent.action.MAIN',
      'decrypting token [██████████] 100%','sync core ${rnd.nextInt(8)} :: ${40 + rnd.nextInt(60)}%',
      'quantum tunnel established :: port 9050','verifying signature ............ OK','ssh-keygen -t rsa -b 4096',
      'dnsspoof -i eth0 :: spoofing...','opening $appName ...'];
    add('----- LAUNCH SEQUENCE x7 :: $appName -----');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) { if (!mounted) return;
      addMany(List.generate(7, (_) => templates[rnd.nextInt(templates.length)]));
      if (i % 3 == 0) keySound();
      final wait = (i + 1) * 70 - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait)); }
    add('> LAUNCHING $appName');
  }
  Future<void> launchApp(dynamic app) async {
    if (busy) return;
    keySound(); removeLive(); setState(() { busy = true; input = ''; filesMode = false; });
    try { await fakeHack(app.name);
      try { await homeChannel.invokeMethod('allowOnce', {'package': app.packageName}); } catch (_) {}
      var opened = false;
      try { opened = await homeChannel.invokeMethod<bool>('launch', {'package': app.packageName}) ?? false; }
      catch (e) { add('ERROR launch native: $e'); }
      if (!opened) {
        add('native launch failed, trying fallback :: ${app.packageName}');
        await InstalledApps.startApp(app.packageName); }
      else add('OPENED :: ${app.name}');
    } catch (e) { add('ERROR: could not open ${app.name}: $e'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  List<dynamic> findApps(String code) => allApps.where((a) {
    final n = a.name.toLowerCase().trim();
    return n.isNotEmpty && n[0] == code[0] && n[n.length - 1] == code[1]; }).toList();
  Future<void> toggleLock(dynamic app) async {
    List<dynamic> lockedPkgs = [];
    try { lockedPkgs = await homeChannel.invokeMethod<List<dynamic>>('getLocked') ?? []; }
    catch (e) { add('ERROR getLocked: $e'); }
    final packages = lockedPkgs.map((e) => e.toString()).toList();
    if (packages.contains(app.packageName)) { packages.remove(app.packageName); add('🔓 UNLOCKED :: ${app.name}'); }
    else { packages.add(app.packageName); add('🔒 LOCKED :: ${app.name}');
      add('Enable Accessibility for hsisa once, or it will not block.');
      try { await homeChannel.invokeMethod('openAccessibility'); } catch (_) {} }
    try { await homeChannel.invokeMethod('setLocked', {'packages': packages}); }
    catch (e) { add('ERROR setLocked: $e'); }
  }
  void chooseApps(List<dynamic> found, String action) {
    pendingApps = found; pendingAction = action;
    add('Found ${found.length} apps, type number:');
    for (var i = 0; i < found.length; i++) add('${i + 1}. ${found[i].name}');
  }
  Future<void> runCommand(String raw) async {
    var text = raw.trim(); var lower = text.toLowerCase();
    if (lower.startsWith('/')) { text = text.substring(1); lower = lower.substring(1); }
    if (text.isEmpty) return;
    if (lower == 'x') { toggleX(); return; }
    if (pendingApps.isNotEmpty) {
      final n = int.tryParse(text);
      if (n != null && n >= 1 && n <= pendingApps.length) {
        final app = pendingApps[n - 1]; final action = pendingAction;
        pendingApps = []; pendingAction = '';
        add('ghost@hsisa:~\$ $text :: ${app.name}');
        if (action == 'lock') await toggleLock(app); else await launchApp(app);
        return; }
      pendingApps = []; pendingAction = ''; }
    const exact = {'k': 'hsisa/', 'khabi': 'hsisa/', 'ch': 'help', 'chno': 'help',
      'ms': 'clear', 'msah': 'clear', 'c': 'copy', 'copi': 'copy',
      'kh': 'khr', 'khroj': 'khr', 'd': 'flash', 'daw': 'flash',
      'b': 'sys', 'batariya': 'sys', 'kt': 'notes', 'ktabat': 'notes',
      'sl': 'islah', 'salah': 'islah', 'md': '9fal list', 'msdodin': '9fal list',
      'a': 'apps', 'h': 'hal', 'sk': 'sakat'};
    if (exact.containsKey(lower)) { text = exact[lower]!; lower = text; }
    for (final p in [['f ', 'play go '], ['ftah ', 'play go '],
        ['s ', '9fal '], ['sadd ', '9fal '],
        ['n ', 'note '], ['ktab ', 'note '],
        ['sw ', 'comment '], ['sawb ', 'comment '],
        ['hd ', 'hder '], ['ln ', 'loun '], ['kf ', 'khat ']]) {
      if (lower.startsWith(p[0])) { text = p[1] + text.substring(p[0].length); lower = text.toLowerCase(); break; } }
    if (lower == 'hsisa/' || lower == 'hsisa') {
      setState(() { filesMode = !filesMode; openFolder = null; namingFolder = false; writingNote = false; searching = false; vaultQuery = ''; });
      keySound();
      if (filesMode) await loadVault(); else add('ghost@hsisa:~\$ /k :: files closed');
      return; }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') { addMany(['/k = khabi files, again to go back','/f im = open app',
      '/s wp = lock app, /md = locked, /h = unlock all','/d = flash, /sk = silent',
      '/b = battery, /a = all apps','/n ... = note, /kt = notes',
      '/sw ... = make code, /sl = fix copied code, /c = copy',
      '/hd ... = chat AI, /ms = clear, /kh = exit, /ch = help',
      '/x = full screen code, again to stop',
      '/ln azra9 = theme blue, akhdar, ahmar, banafsaji','/kf kbir = big font, sghir = small']); return; }
    if (lower.startsWith('loun ')) {
      final name = lower.substring(5).trim();
      const themes = {'azra9': Color(0xFF38BDF8), 'akhdar': Color(0xFF22C55E),
        'ahmar': Color(0xFFEF4444), 'banafsaji': Color(0xFFA855F7), 'asfar': Color(0xFFFACC15)};
      final col = themes[name];
      if (col == null) add('Themes: azra9 akhdar ahmar banafsaji asfar');
      else { setState(() { purple = col; dim = col.withOpacity(0.75); }); add('THEME :: $name'); }
      return; }
    if (lower.startsWith('khat ')) {
      final name = lower.substring(5).trim();
      setState(() => consoleFont = name == 'kbir' ? 16 : name == 'sghir' ? 10.5 : 12.5);
      add('FONT :: $name'); return; }
    if (lower == 'clear') { setState(() => lines.clear()); liveLine = false; return; }
    if (lower == 'copy') {
      if (lastGenerated.isEmpty) add('Nothing to copy. Use /sw first.');
      else { await Clipboard.setData(ClipboardData(text: lastGenerated)); add('COPIED ✅'); } return; }
    if (lower == 'khr' || lower == 'exit' || lower == 'lock') { sessionUnlocked = false;
      setState(() { locked = true; exitMode = true; lockMsg = 'ENTER EXIT CODE'; input = ''; reveal = 0; filesMode = false; }); return; }
    if (lower == 'flash') { var on = false;
      try { on = await homeChannel.invokeMethod<bool>('flash') ?? false; }
      catch (e) { add('ERROR flash: $e'); return; }
      add(on ? 'FLASH :: ON 🔦' : 'FLASH :: OFF'); return; }
    if (lower == 'sakat') { var silent = false;
      try { silent = await homeChannel.invokeMethod<bool>('sakat') ?? false; }
      catch (e) { add('ERROR sakat: $e'); return; }
      add(silent ? 'SILENT MODE :: ON 🔇' : 'SILENT MODE :: OFF 🔊'); return; }
    if (lower == 'sys') { var level = -1;
      try { level = await Battery().batteryLevel; } catch (e) { add('ERROR battery: $e'); }
      addMany(['BATTERY :: $level%','APPS LOADED :: ${allApps.length}','GHOST ARMED :: $ghostArmed']); return; }
    if (lower.startsWith('note ')) {
      try { await homeChannel.invokeMethod('noteAdd', {'note': text.substring(5).trim()}); }
      catch (e) { add('ERROR note: $e'); return; }
      add('NOTE SAVED 🔒'); return; }
    if (lower == 'notes') { var notes = '';
      try { notes = await homeChannel.invokeMethod<String>('notesGet') ?? ''; }
      catch (e) { add('ERROR notes: $e'); return; }
      if (notes.trim().isEmpty) add('No notes yet. Use /n + text'); else addMany(notes.trim().split('\n')); return; }
    if (lower == 'hal') {
      try { await homeChannel.invokeMethod('setLocked', {'packages': <String>[]}); }
      catch (e) { add('ERROR unlock: $e'); return; }
      add('ALL APPS UNLOCKED 🔓'); return; }
    if (lower == 'islah' || lower == 'fix') {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final code = data?.text?.trim() ?? '';
      if (code.isEmpty) { add('ERROR: copy the code first, then /sl'); return; }
      setState(() => busy = true); startThinking('FIXING CODE :: ${code.split('\n').length} lines');
      final out = await aiText(code, tokens: 3000,
        system: 'You are a code fixer inside a terminal. The user pasted code that has errors. Reply with ONLY the complete fixed code, ready to copy-paste, no explanation. Keep the same language and structure, fix only what is broken.');
      stopThinking();
      if (out == null) add('ERROR: server busy, try again.');
      else { lastGenerated = out; add('----- FIXED CODE -----'); await typeOut(out.split('\n'));
        add('----- END -----'); add('Type /c to copy the fixed code'); }
      if (mounted) setState(() => busy = false); return; }
    if (lower.startsWith('hder ') || lower.startsWith('chat ')) {
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      setState(() => busy = true); startThinking('HSISA AI :: thinking');
      final out = await aiText(prompt, hist: aiHistory,
        system: 'أنت Hsisa، مساعد ذكي ودود داخل terminal. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن مختصراً، جوج سطور على الأكثر إلا طلب تفصيل.');
      stopThinking();
      if (out == null) add('ERROR: server busy, try again.');
      else { aiHistory.add({'role': 'user', 'text': prompt}); aiHistory.add({'role': 'model', 'text': out});
        if (aiHistory.length > 20) aiHistory.removeRange(0, aiHistory.length - 20);
        await typeOut(out.split('\n').map((l) => 'HSISA :: $l').toList()); }
      if (mounted) setState(() => busy = false); return; }
    if (lower.startsWith('comment ') || lower.startsWith('code ')) {
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      setState(() => busy = true); startThinking('GENERATING CODE :: $prompt');
      final out = await aiText(prompt, tokens: 3000,
        system: 'You are a code generator inside a terminal. The user describes code they want, possibly in Moroccan Darija. Reply with ONLY the code, complete and ready to copy-paste, no explanation. If language is not specified, use Dart/Flutter.');
      stopThinking();
      if (out == null) add('ERROR: server busy, try again.');
      else { lastGenerated = out; add('----- GENERATED CODE -----'); await typeOut(out.split('\n'));
        add('----- END -----'); add('Type /c to copy this code'); }
      if (mounted) setState(() => busy = false); return; }
    setState(() => busy = true);
    try { if (allApps.isEmpty) allApps = await InstalledApps.getInstalledApps(); }
    catch (e) { add('ERROR permission: cannot read apps: $e'); setState(() => busy = false); return; }
    if (allApps.isEmpty) { add('ERROR permission: no apps found, check QUERY_ALL_PACKAGES');
      setState(() => busy = false); return; }
    if (lower == 'apps') { await typeOut(allApps.map((a) => a.name.toString()).toList());
      setState(() => busy = false); return; }
    if (lower == '9fal list') { List<dynamic> lockedPkgs = [];
      try { lockedPkgs = await homeChannel.invokeMethod<List<dynamic>>('getLocked') ?? []; }
      catch (e) { add('ERROR getLocked: $e'); }
      if (lockedPkgs.isEmpty) add('No locked apps. Use /s wp');
      for (final pkg in lockedPkgs) { final app = allApps.where((a) => a.packageName == pkg).toList();
        add('🔒 ${app.isEmpty ? pkg : app.first.name}'); }
      setState(() => busy = false); return; }
    if (lower.startsWith('9fal')) {
      final code = lower.substring(4).trim();
      if (code.length < 2) { add('Usage: /s wp'); setState(() => busy = false); return; }
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); setState(() => busy = false); return; }
      setState(() => busy = false);
      if (found.length > 1) { chooseApps(found, 'lock'); return; }
      await toggleLock(found.first); return; }
    if (lower.startsWith('play go')) {
      final code = lower.substring(7).trim();
      if (code.length < 2) { add('Usage: /f im'); setState(() => busy = false); return; }
      final found = findApps(code);
      if (found.isEmpty) { add('No app for "$code"'); setState(() => busy = false); return; }
      setState(() => busy = false);
      if (found.length > 1) { chooseApps(found, 'open'); return; }
      await launchApp(found.first); return; }
    final search = {'ig': 'instagram', 'wa': 'whatsapp'}[lower] ?? lower;
    final found = allApps.where((a) => a.name.toLowerCase().contains(search)).toList();
    if (found.isEmpty) { add('App not found: $lower'); setState(() => busy = false); return; }
    setState(() => busy = false);
    if (found.length > 1) { chooseApps(found, 'open'); return; }
    await launchApp(found.first);
  }
  Widget chip(String label, VoidCallback fn) => Padding(padding: const EdgeInsets.only(right: 8),
    child: InkWell(onTap: fn, child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(border: Border.all(color: purple.withOpacity(0.8)), borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 14)))));
  Widget systemResult() {
    final q = input.trim().toLowerCase();
    const cmds = ['/k','/f ','/s ','/md','/h','/d','/sk','/b','/a','/n ','/kt','/sw ','/sl','/c','/hd ','/ms','/kh','/ch','/x','/ln ','/kf '];
    final cmdSugg = q.startsWith('/') ? cmds.where((c) => c.startsWith(q)).toList() : <String>[];
    final sugg = (locked || q.isEmpty || q.startsWith('/')) ? <dynamic>[]
        : allApps.where((a) => a.name.toLowerCase().contains(q)).take(8).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Text('SYSTEM RESULT', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 12))),
      SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10), children: [
          if (cmdSugg.isNotEmpty) for (final c in cmdSugg) chip(c.trim(), () {
            keySound(); setState(() => input = c); updateLive(); })
          else if (sugg.isEmpty) ...[chip('/a', () => runCommand('a')), chip('/d', () => runCommand('d')),
            chip('/b', () => runCommand('b')), chip('/kt', () => runCommand('kt'))]
          else for (final app in sugg) chip(app.name, () => launchApp(app))]))]);
  }
  Widget folder(String name, {double size = 34, double icon = 24, double font = 7}) => InkWell(
    onTap: () async { keySound(); setState(() { filesMode = true; openFolder = name; vaultQuery = ''; }); await loadVault(); },
    onLongPress: () async {
      if (vaultDir == null) return;
      final choice = await showDialog<String>(context: context, builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF141422),
        title: Text(name, style: TextStyle(color: purple, fontFamily: 'monospace')),
        actions: [TextButton(onPressed: () => Navigator.pop(context, 'rename'),
            child: const Text('بدل السمية', style: TextStyle(color: Colors.white))),
          TextButton(onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('مسح', style: TextStyle(color: Colors.red))),
          TextButton(onPressed: () => Navigator.pop(context),
            child: const Text('لا', style: TextStyle(color: Colors.white70)))]));
      if (choice == 'rename') setState(() { renameFolderOld = name; input = ''; });
      if (choice == 'delete') { await Directory('${vaultDir!.path}/$name').delete(recursive: true);
        if (openFolder == name) openFolder = null; await loadVault(); } },
    child: SizedBox(width: size, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.folder, color: Colors.white, size: icon),
      Text(name, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: font))])));
  Widget vaultBtn(String label, VoidCallback fn) => InkWell(onTap: fn, child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(border: Border.all(color: purple), borderRadius: BorderRadius.circular(8)),
    child: Text(label, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12))));
  Widget matrixBox() => RepaintBoundary(child: Container(height: 165,
    decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.6))),
    child: ClipRect(child: CustomPaint(size: Size.infinite, painter: MatrixPainter(tick)))));
  Widget xScreen() => Expanded(child: Container(color: Colors.black,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: ListView.builder(controller: xScroll, itemCount: xLines.length,
      itemBuilder: (_, i) => Text(xLines[i], maxLines: 1, softWrap: false,
        style: TextStyle(color: i % 7 == 0 ? Colors.white : purple,
          fontFamily: 'monospace', fontSize: 11, height: 1.25)))));
  Widget filesScreen() {
    final shownFolders = vaultFolders.where((n) => n.toLowerCase().contains(vaultQuery)).toList();
    final shownFiles = vaultFiles.where((f) => f.path.split('/').last.toLowerCase().contains(vaultQuery)).toList();
    return Expanded(child: Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
    child: Container(width: double.infinity,
      decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
      child: openFolder == null ? Column(children: [
        const Padding(padding: EdgeInsets.only(top: 10),
          child: Text('WORLD VIEW // /k', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 13, letterSpacing: 2))),
        const SizedBox(height: 8),
        RepaintBoundary(child: CustomPaint(size: const Size(190, 190), painter: GlobePainter(tick, purple))),
        const SizedBox(height: 10),
        if (namingFolder || renameFolderOld != null || searching) Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(border: Border.all(color: green), borderRadius: BorderRadius.circular(8)),
          child: Text('${searching ? 'قلب على' : renameFolderOld != null ? 'سمية جديدة' : 'سمي الملف'}: $input▌',
            style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 14)))
        else Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          vaultBtn('+ ملف جديد', createFolder), const SizedBox(width: 8),
          vaultBtn('🔍 قلب', startSearch),
          if (vaultQuery.isNotEmpty) ...[const SizedBox(width: 8),
            vaultBtn('✕ $vaultQuery', () => setState(() => vaultQuery = ''))]]),
        const SizedBox(height: 12),
        Expanded(child: shownFolders.isEmpty
          ? Center(child: Text(vaultQuery.isEmpty ? 'ما كاين حتى ملف دابا\nصاوب أول ملف وسميه' : 'ما لقينا والو',
              textAlign: TextAlign.center, style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 13, height: 1.6)))
          : SingleChildScrollView(child: Wrap(spacing: 14, runSpacing: 16, alignment: WrapAlignment.center,
              children: [for (final name in shownFolders) folder(name, size: 62, icon: 46, font: 11)]))),
        Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Text('Type /k again to go back', style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 11)))])
      : Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 4), child: Row(children: [
          InkWell(onTap: () { keySound(); setState(() { openFolder = null; writingNote = false; vaultQuery = ''; }); },
            child: Text('← رجوع', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15))),
          const SizedBox(width: 10),
          Expanded(child: Text(openFolder!, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 15))),
          vaultBtn('🔍', startSearch), const SizedBox(width: 5),
          vaultBtn('+ تصويرة', addPhoto), const SizedBox(width: 5),
          vaultBtn('+ فيديو', addVideo), const SizedBox(width: 5),
          vaultBtn('+ مذكرة', addNote)])),
        if (writingNote || renameFileOld != null || searching) Container(margin: const EdgeInsets.all(10), width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(border: Border.all(color: green), borderRadius: BorderRadius.circular(8)),
          child: Text('${searching ? 'قلب على' : renameFileOld != null ? 'سمية جديدة' : 'المذكرة'}: $input▌',
            style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 14))),
        Expanded(child: shownFiles.isEmpty
          ? Center(child: Text(vaultQuery.isEmpty ? 'هاد الملف خاوي\nزيد تصويرة ولا فيديو ولا مذكرة' : 'ما لقينا والو',
              textAlign: TextAlign.center, style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 13, height: 1.6)))
          : GridView.builder(padding: const EdgeInsets.all(10),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: shownFiles.length, itemBuilder: (_, i) {
                final file = shownFiles[i], path = file.path.toLowerCase();
                final isNote = path.endsWith('.txt'), isVideo = path.endsWith('.mp4') || path.endsWith('.mov');
                return InkWell(
                  onTap: () async {
                    if (isVideo) { showDialog(context: context, builder: (_) => GhostVideo(file)); }
                    else if (isNote) { final text = await file.readAsString();
                      if (!mounted) return;
                      showDialog(context: context, builder: (_) => AlertDialog(backgroundColor: const Color(0xFF141422),
                        content: SingleChildScrollView(child: SelectableText(text,
                          style: const TextStyle(color: Colors.white, fontFamily: 'monospace', height: 1.5))),
                        actions: [TextButton(onPressed: () => Navigator.pop(context),
                          child: Text('سد', style: TextStyle(color: purple)))])); }
                    else { showDialog(context: context, builder: (_) => Dialog(backgroundColor: Colors.black,
                        child: Image.file(file, fit: BoxFit.contain))); } },
                  onLongPress: () async {
                    final choice = await showDialog<String>(context: context, builder: (_) => AlertDialog(
                      backgroundColor: const Color(0xFF141422),
                      title: Text(file.path.split('/').last, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14)),
                      actions: [TextButton(onPressed: () => Navigator.pop(context, 'rename'),
                          child: const Text('بدل السمية', style: TextStyle(color: Colors.white))),
                        TextButton(onPressed: () => Navigator.pop(context, 'export'),
                          child: const Text('صدّر', style: TextStyle(color: Colors.white))),
                        TextButton(onPressed: () => Navigator.pop(context, 'delete'),
                          child: const Text('مسح', style: TextStyle(color: Colors.red)))]));
                    if (choice == 'rename') setState(() { renameFileOld = file.path.split('/').last; input = ''; });
                    if (choice == 'export') { try {
                      if (isNote) await Clipboard.setData(ClipboardData(text: await file.readAsString()));
                      else if (isVideo) await Gal.putVideo(file.path);
                      else await Gal.putImageBytes(await file.readAsBytes(),
                        name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}'); }
                      catch (e) { add('ERROR export: $e'); } }
                    if (choice == 'delete') { await file.delete(); await loadVault(); } },
                  child: isVideo
                    ? Container(decoration: BoxDecoration(color: const Color(0xFF1E1E2E),
                          border: Border.all(color: dim.withOpacity(0.7)), borderRadius: BorderRadius.circular(8)),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(Icons.play_circle_fill, color: purple, size: 40), const SizedBox(height: 4),
                          const Text('فيديو', style: TextStyle(color: Colors.white70, fontSize: 11))]))
                    : isNote
                    ? Container(padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: const Color(0xFF1E1E2E),
                          border: Border.all(color: dim.withOpacity(0.7)), borderRadius: BorderRadius.circular(8)),
                        child: FutureBuilder<String>(future: file.readAsString(), builder: (_, snap) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(Icons.sticky_note_2, color: purple, size: 20), const SizedBox(height: 4),
                            Expanded(child: Text(snap.data ?? '',
                              style: const TextStyle(color: Colors.white70, fontSize: 10, height: 1.3)))])))
                    : ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(file, fit: BoxFit.cover))); })),
        Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Text('ضغط طويل: بدل السمية، صدّر، ولا مسح', style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 11)))]))));
  }
  Widget keyBtn(String label, {int flex = 1}) {
    final shown = shift && kbMode == 0 && label.length == 1 ? label.toUpperCase() : label;
    return Expanded(flex: flex, child: InkWell(
    onTap: () => pressKey(label),
    child: Container(height: 52, alignment: Alignment.center,
      decoration: label == '⇧' && shift ? BoxDecoration(color: purple.withOpacity(0.25),
        borderRadius: BorderRadius.circular(8)) : null,
      child: label == 'SPACE'
        ? Container(height: 44, margin: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(border: Border.all(color: purple), borderRadius: BorderRadius.circular(8)))
        : Text(shown, style: TextStyle(color: purple, fontFamily: 'monospace',
            fontSize: label.length > 2 ? 15 : 21))))); }
  Widget keyboard() {
    final rows = kbMode == 1
      ? [['1','2','3','4','5','6','7','8','9','0'],['-','/',':',';','(',')','@','&','.','⌫'],
         ['#+=',',','?','!','_','+','=','*','%']]
      : kbMode == 2
      ? [['[',']','{','}','#','%','^','*','+','='],['_','\\','|','~','<','>','€','£','¥','⌫'],
         ['123','.',',','?','!','@','&','(',')']]
      : [['q','w','e','r','t','y','u','i','o','p'],['a','s','d','f','g','h','j','k','l','_'],
         ['⇧','z','x','c','v','b','n','m','⌫']];
    return Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 8), child: Column(children: [
      for (final row in rows) Row(children: [for (final k in row) keyBtn(k)]),
      Row(children: [keyBtn('/'), keyBtn(kbMode == 0 ? '123' : 'ABC', flex: 2),
        keyBtn('SPACE', flex: 5), keyBtn(kbMode == 2 ? 'ABC' : '#+=', flex: 2)])]));
  }
  Widget lockScreen() => Expanded(child: Container(color: Colors.black, alignment: Alignment.center,
    child: Container(width: 300, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
      decoration: BoxDecoration(border: Border.all(color: purple, width: 1.6),
        boxShadow: [BoxShadow(color: purple.withOpacity(0.35), blurRadius: 22)]),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.lock, color: purple, size: 52), const SizedBox(height: 16),
        Text(exitMode ? 'GHOST // EXIT LOCK' : 'GHOST // LOCKED',
          style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15, letterSpacing: 2)),
        const SizedBox(height: 10),
        Text(lockMsg, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 13)),
        const SizedBox(height: 20),
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(border: Border.all(color: dim)), alignment: Alignment.center,
          child: Text(input.isEmpty ? '_ _ _ _ _ _ _' : '●' * input.length,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, letterSpacing: 4)))]))));
  Widget welcomeText() => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
    Text('$welcomeGrey${welcomeGreen.isEmpty ? '▌' : ''}',
      style: const TextStyle(color: Color(0xFF9CA3AF), fontFamily: 'monospace', fontSize: 21)),
    const SizedBox(height: 14),
    Text(welcomeGreen.isEmpty ? ' ' : '$welcomeGreen▌',
      style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 19))]);
  Widget introScreen() {
    if (introPhase == 0) return Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(6, 40, 6, 6),
      child: ListView.builder(controller: introScroll, itemCount: introLines.length,
        itemBuilder: (_, i) => Text(introLines[i], maxLines: 1, softWrap: false,
          style: const TextStyle(color: Colors.red, fontFamily: 'monospace', fontSize: 13, height: 1.25))));
    if (introPhase == 2) return Container(color: Colors.black, alignment: Alignment.center,
      child: welcomeText());
    return TweenAnimationBuilder<double>(tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 950), curve: Curves.easeIn,
      builder: (_, t, child) => Container(color: Colors.black, child: Stack(children: [
        Positioned.fill(child: Transform.translate(offset: Offset(0, t * 260),
          child: Opacity(opacity: 1 - t, child: Center(child: welcomeText())))),
        Positioned.fill(child: CustomPaint(painter: ShatterPainter(t)))])));
  }
  @override Widget build(BuildContext context) {
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sec = now.second.toString().padLeft(2, '0');
    const days = ['MON','TUE','WED','THU','FRI','SAT','SUN'];
    return PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) {},
      child: Scaffold(backgroundColor: Colors.black, body: SafeArea(child: Stack(children: [
      Column(children: [
        if (locked) lockScreen(),
        if (!locked && xMode) xScreen(),
        if (!locked && !xMode && filesMode) filesScreen(),
        if (!locked && !xMode && !filesMode) ...[
          if (reveal >= 5) Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RepaintBoundary(child: SizedBox(width: 165, height: 165, child: Stack(alignment: Alignment.center, children: [
                CustomPaint(size: const Size(165, 165), painter: ClockPainter(now, purple)),
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(days[now.weekday - 1], style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12, letterSpacing: 2)),
                  Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(time, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 27, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 3),
                    Text(sec, style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14))]),
                  Text('${now.day}', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 13))])]))),
              const SizedBox(width: 10),
              Expanded(child: matrixBox())])) else const SizedBox(height: 171),
          if (reveal >= 3) Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Align(alignment: Alignment.centerLeft,
              child: Text('⚒ console', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14))))
          else const SizedBox(height: 26),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(flex: 7, child: reveal >= 3 ? Container(padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                child: ListView.builder(controller: scroll, itemCount: lines.length,
                  itemBuilder: (_, i) => Text(lines[i],
                    style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: consoleFont, height: 1.35))))
                : const SizedBox()),
              const SizedBox(width: 8),
              Expanded(flex: 3, child: reveal >= 4 ? Column(children: [
                Container(height: 160, width: double.infinity, padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                  child: ListView.builder(controller: sideScroll, itemCount: sideLines.length,
                    itemBuilder: (_, i) => Text(sideLines[i], maxLines: 1, softWrap: false,
                      style: TextStyle(color: dim, fontFamily: 'monospace', fontSize: 7.5, height: 1.3)))),
                const SizedBox(height: 8),
                Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                  child: Column(children: [
                    const Text('WORLD VIEW', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 9, letterSpacing: 1)),
                    const SizedBox(height: 4),
                    RepaintBoundary(child: CustomPaint(size: const Size(105, 105), painter: GlobePainter(tick, purple)))])),
                const Expanded(child: SizedBox())]) : const SizedBox())]))),
          if (reveal >= 4) systemResult() else const SizedBox(height: 64)],
        if (locked || reveal >= 2) Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Row(children: [
          Expanded(child: Text(
            input.isEmpty ? (locked ? 'Enter code' : xMode ? '/x to stop' : namingFolder ? 'folder name' : writingNote ? 'note' : searching ? 'search' : '/ch ...')
              : (locked ? '●' * input.length : input),
            style: TextStyle(color: input.isEmpty ? dim : purple, fontFamily: 'monospace', fontSize: 19,
              decoration: TextDecoration.underline, decorationColor: purple))),
          if (!locked && !filesMode && !xMode) ...[
            InkWell(onTap: () => historyMove(1),
              child: Text('↑', style: TextStyle(color: purple, fontSize: 24))),
            const SizedBox(width: 10),
            InkWell(onTap: () => historyMove(-1),
              child: Text('↓', style: TextStyle(color: purple, fontSize: 24))),
            const SizedBox(width: 14)],
          InkWell(onTap: () async { keySound();
            final data = await Clipboard.getData(Clipboard.kTextPlain);
            final pasted = (data?.text ?? '').replaceAll('\n', ' ').trim();
            if (pasted.isNotEmpty) { setState(() => input += pasted); updateLive(); } },
            child: const Text('📋', style: TextStyle(fontSize: 22))),
          const SizedBox(width: 14),
          if (input.isNotEmpty) InkWell(onTap: () { keySound(); setState(() => input = ''); updateLive(); },
            child: Text('✕', style: TextStyle(color: purple, fontSize: 24))),
          const SizedBox(width: 14),
          InkWell(onTap: () { keySound(); submit(); },
            child: Text('⏎', style: TextStyle(color: purple, fontSize: 26)))]))
        else const SizedBox(height: 36),
        if (locked || reveal >= 1) keyboard() else const SizedBox(height: 220)]),
      if (showIntro) Positioned.fill(child: introScreen())]))));
  }
}
class ShatterPainter extends CustomPainter {
  final double t; ShatterPainter(this.t);
  @override void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rnd = Random(7);
    final crack = Paint()..color = Colors.white.withOpacity(0.85 * (1 - t * 0.6))
      ..strokeWidth = 1.4;
    for (var i = 0; i < 26; i++) {
      final angle = i * 2 * pi / 26 + rnd.nextDouble() * 0.2;
      var p = center;
      for (var s = 0; s < 5; s++) {
        final len = (60 + rnd.nextDouble() * 90) * min(1.0, t * 2.2);
        final next = p + Offset(cos(angle + (rnd.nextDouble() - 0.5) * 0.5) * len,
          sin(angle + (rnd.nextDouble() - 0.5) * 0.5) * len);
        canvas.drawLine(p, next, crack);
        p = next; } }
    for (final r in const [50.0, 110.0, 190.0, 290.0]) {
      canvas.drawCircle(center, r * min(1.0, t * 2),
        Paint()..color = Colors.white.withOpacity(0.35 * (1 - t))
          ..style = PaintingStyle.stroke..strokeWidth = 1); }
    final shard = Paint()..color = const Color(0xFF9CA3AF).withOpacity(0.7 * (1 - t));
    for (var i = 0; i < 40; i++) {
      final x = rnd.nextDouble() * size.width;
      final y = rnd.nextDouble() * size.height + t * t * 420;
      final s = 4 + rnd.nextDouble() * 14;
      final path = Path()..moveTo(x, y)..lineTo(x + s, y + s * 0.4)..lineTo(x + s * 0.3, y + s)..close();
      canvas.drawPath(path, shard); }
  }
  @override bool shouldRepaint(ShatterPainter old) => old.t != t;
}
class MatrixPainter extends CustomPainter {
  final int tick; MatrixPainter(this.tick);
  @override void paint(Canvas canvas, Size size) {
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>';
    const cols = 42, rows = 34;
    final cw = size.width / cols, ch = size.height / rows;
    for (var col = 0; col < cols; col++) {
      final head = ((tick + col * 11) % (rows + 18)) - 9;
      for (var row = 0; row < rows; row++) {
        final dist = head - row;
        final base = ((col * 37 + row * 53) % 10) / 40;
        final opacity = dist < 0 || dist > 12 ? 0.12 + base : min(1.0, 1.0 - dist / 13 + base);
        final c = chars[(col * 31 + row * 17 + (dist >= 0 && dist < 3 ? tick : 0)) % chars.length];
        final tp = TextPainter(
          text: TextSpan(text: c, style: TextStyle(
            color: (dist == 0 ? Colors.white : const Color(0xFF38BDF8)).withOpacity(opacity),
            fontFamily: 'monospace', fontSize: 6.5)),
          textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(col * cw, row * ch)); } }
  }
  @override bool shouldRepaint(MatrixPainter old) => old.tick != tick;
}
class GlobePainter extends CustomPainter {
  final int tick; final Color purple; GlobePainter(this.tick, this.purple);
  static const map = [
    '    #####          ##   ##################    ',
    '  #########       ####  ####################   ',
    ' ###########     ##### ########################',
    '  #########       ##  ######################  ',
    '   #######            ####################    ',
    '    #####        ##  ##################       ',
    '     ####       #### ################         ',
    '      ###      #####  ########  ##           ',
    '      ##      #######  ######  ####          ',
    '      ##     ########   ####  ######         ',
    '      #      #########   ##  ########        ',
    '             #########       #########       ',
    '              #######         #######        ',
    '              ######           #####    #    ',
    '               ####             ###   ###    ',
    '               ###              ##   #####   ',
    '               ##                    ####    ',
    '               #                      ##     '];
  @override void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2), r = size.width / 2 - 3;
    canvas.drawCircle(center, r, Paint()..color = purple.withOpacity(0.9)
      ..style = PaintingStyle.stroke..strokeWidth = 1.4);
    final line = Paint()..color = purple.withOpacity(0.25)..style = PaintingStyle.stroke..strokeWidth = 0.8;
    for (final f in const [-0.66, -0.33, 0.0, 0.33, 0.66]) {
      final y = center.dy + f * r, w = r * sqrt(1 - f * f);
      canvas.drawOval(Rect.fromCenter(center: Offset(center.dx, y), width: w * 2, height: w * 0.36), line); }
    final phase = tick * 0.04;
    for (var i = 0; i < 6; i++) {
      final w = (r * cos(phase + i * pi / 6)).abs();
      canvas.drawOval(Rect.fromCenter(center: center, width: max(w * 2, 0.1), height: r * 2), line); }
    final dot = Paint()..color = const Color(0xFF9CA3AF);
    for (var row = 0; row < map.length; row++) {
      final lat = 75 - row * (135 / (map.length - 1));
      for (var col = 0; col < map[row].length; col++) {
        if (map[row][col] != '#') continue;
        final lon = -180 + col * (360 / 47);
        final latR = lat * pi / 180, lonR = lon * pi / 180 + phase;
        if (cos(lonR) <= 0.05) continue;
        canvas.drawCircle(Offset(center.dx + r * cos(latR) * sin(lonR),
          center.dy - r * sin(latR)), size.width / 90, dot); } }
  }
  @override bool shouldRepaint(GlobePainter old) => old.tick != tick || old.purple != purple;
}
class ClockPainter extends CustomPainter {
  final DateTime now; final Color purple; ClockPainter(this.now, this.purple);
  @override void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2), radius = size.width / 2;
    final ring = Paint()..color = purple.withOpacity(0.85)..style = PaintingStyle.stroke..strokeWidth = 1.6;
    canvas.drawCircle(center, radius - 4, ring);
    canvas.drawCircle(center, radius - 18, ring..color = purple.withOpacity(0.35));
    for (var i = 0; i < 60; i++) {
      final angle = i * pi / 30, long = i % 5 == 0;
      canvas.drawLine(
        center + Offset(cos(angle - pi / 2) * (radius - (long ? 16 : 10)), sin(angle - pi / 2) * (radius - (long ? 16 : 10))),
        center + Offset(cos(angle - pi / 2) * (radius - 4), sin(angle - pi / 2) * (radius - 4)),
        Paint()..color = i == 0 ? Colors.red : purple.withOpacity(long ? 0.95 : 0.45)..strokeWidth = long ? 2.4 : 1); }
    void hand(double f, double len, double w, Color col) {
      final a = f * 2 * pi - pi / 2;
      canvas.drawLine(center, center + Offset(cos(a) * len, sin(a) * len),
        Paint()..color = col..strokeWidth = w..strokeCap = StrokeCap.round); }
    hand(now.second / 60, radius - 24, 1.6, Colors.red);
    hand((now.minute + now.second / 60) / 60, radius - 34, 3, purple);
    hand(((now.hour % 12) + now.minute / 60) / 12, radius - 52, 4.5, Colors.white);
    canvas.drawCircle(center, 4, Paint()..color = purple);
  }
  @override bool shouldRepaint(ClockPainter old) => old.now != now || old.purple != purple;
}
