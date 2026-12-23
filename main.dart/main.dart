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
  @override void didChangeAppLifecycleState(AppLifecycleState s) async { if (s != AppLifecycleState.resumed) { return; } var p = false; try { p = await home.invokeMethod<bool>('consumeLock') ?? false; } catch (e) { } if (p) { sessionUnlocked = false; navKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const GhostPage()), (r) => false); } }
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
// ===== ZYADA JADIDA: aiVisionSign - AY HARKA - ENGLISH =====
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
    if (text == '/hsisa') { controller.clear(); Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage())); return; }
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
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text('Hsisa'), actions: [ IconButton(onPressed: () async { setState(() { messages.clear(); messages.add(const Msg('سلام! أنا Hsisa.', false)); }); await saveChat(); }, icon: const Icon(Icons.delete_outline)) ]),
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF160A33), Color(0xFF07162E), Colors.black])),
        child: Column(children: [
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
            Expanded(child: TextField(controller: controller, onSubmitted: (_) => send(), decoration: const InputDecoration(hintText: 'كتب هنا...', border: InputBorder.none))),
            IconButton.filled(onPressed: loading ? null : send, icon: const Icon(Icons.send)),
          ]))),
        ]),
      ),
    );
  }
}
// ===== HNA KIBDA GHOSTPAGE + VIDEO COD + KOLCHI DYALK - KHLIH KIFMA HOWA =====
// NOTE: Khod GhostPage, VideoCodPage, VideoCodPainter, MatrixPainter, ClockPainter, RadarPainter, ArcPainter, ShatterPainter, continents - kamlin men cod 9dim dyalk w lsa9hom hna, ma tbadal fihom walo.
// ===== HNA SALA GHOSTPAGE + VIDEO COD =====
// ===== SIGN JDID KAMEL - AY HARKA - EN KITABA / AR NAT9 =====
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
