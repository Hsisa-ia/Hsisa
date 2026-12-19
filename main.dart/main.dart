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
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:installed_apps/installed_apps.dart';

const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');
const String openRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
bool ghostArmed = false;
const MethodChannel homeChannel = MethodChannel('hsisa/home');

void main() {
  runApp(const HsisaApp());
}

class HsisaApp extends StatefulWidget {
  const HsisaApp({super.key});
  @override
  State<HsisaApp> createState() => _HsisaAppState();
}

class _HsisaAppState extends State<HsisaApp> with WidgetsBindingObserver {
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && ghostArmed) {
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const GhostPage()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Hsisa',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B12),
        colorScheme: const ColorScheme.dark(primary: Color(0xFF8B5CF6), secondary: Color(0xFF22D3EE)),
      ),
      home: const ChatPage(),
    );
  }
}

enum HsisaMode { chat, image, edit }

class ChatMessage {
  final String text;
  final bool isUser;
  final Uint8List? imageBytes;
  const ChatMessage(this.text, this.isUser, [this.imageBytes]);
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController controller = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final ImagePicker picker = ImagePicker();
  HsisaMode mode = HsisaMode.chat;
  XFile? selectedImage;
  bool isLoading = false;
  String? lastText;
  HsisaMode lastMode = HsisaMode.chat;
  Uint8List? lastImageBytes;
  String? lastMime;
  final List<ChatMessage> messages = [
    const ChatMessage('سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور خيالية، ونبدلو تصاورك.', false),
  ];

  @override
  void dispose() {
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scrollController.hasClients) {
        scrollController.animateTo(scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  String get modeHint {
    switch (mode) {
      case HsisaMode.chat:
        return 'كتب سؤالك هنا...';
      case HsisaMode.image:
        return 'وصف التصويرة اللي بغيتي نصاوب ليك...';
      case HsisaMode.edit:
        return 'شنو بغيتي نبدل في هاد التصويرة؟';
    }
  }

  String mimeOf(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.png')) return 'image/png';
    if (p.endsWith('.webp')) return 'image/webp';
    if (p.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> pickImage() async {
    try {
      final image = await picker.pickImage(source: ImageSource.gallery);
      if (image == null) return;
      setState(() {
        selectedImage = image;
        mode = HsisaMode.edit;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ما قدرتش نفتح التصاور، عاود جرب.')),
      );
    }
  }

  List<Map<String, String>> history() {
    final items = messages
        .where((m) => m.text.trim().isNotEmpty)
        .map((m) => {'role': m.isUser ? 'user' : 'model', 'text': m.text})
        .toList();
    if (items.length > 20) return items.sublist(items.length - 20);
    return items;
  }

  Future<Map<String, dynamic>?> callGemini({
    required String model,
    required List<Map<String, dynamic>> parts,
    String? systemText,
    bool isImage = false,
    List<Map<String, String>>? chatHistory,
  }) async {
    if (geminiApiKey.isEmpty) return null;
    final client = HttpClient();
    try {
      final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey');
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set('x-goog-api-key', geminiApiKey);
      final contents = <Map<String, dynamic>>[];
      if (chatHistory != null) {
        for (final h in chatHistory) {
          contents.add({'role': h['role'], 'parts': [{'text': h['text']}]});
        }
      }
      contents.add({'role': 'user', 'parts': parts});
      final body = <String, dynamic>{'contents': contents};
      if (systemText != null) {
        body['systemInstruction'] = {'parts': [{'text': systemText}]};
      }
      body['generationConfig'] = isImage
          ? {'responseModalities': ['TEXT', 'IMAGE']}
          : {'maxOutputTokens': 500, 'temperature': 0.7};
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      return jsonDecode(responseText) as Map<String, dynamic>;
    } catch (e) {
      return {'_error': 'EXCEPTION: $e'};
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>?> callGeminiWithFallback({
    required List<String> models,
    required List<Map<String, dynamic>> parts,
    String? systemText,
    bool isImage = false,
    List<Map<String, String>>? chatHistory,
  }) async {
    Map<String, dynamic>? lastError;
    for (final model in models) {
      Map<String, dynamic>? data;
      try {
        data = await callGemini(model: model, parts: parts, systemText: systemText, isImage: isImage, chatHistory: chatHistory)
            .timeout(const Duration(seconds: 25));
      } catch (_) {
        lastError = {'_error': 'TIMEOUT'};
        continue;
      }
      if (data == null) return null;
      if (data['_error'] == null) return data;
      final err = data['_error'].toString();
      if (err.contains('503') || err.contains('429') || err.contains('404') ||
          err.contains('UNAVAILABLE') || err.contains('RESOURCE_EXHAUSTED')) {
        lastError = data;
        continue;
      }
      return data;
    }
    return lastError;
  }

  Future<Map<String, dynamic>?> callOpenAiCompatible({
    required String url,
    required String key,
    required String model,
    required String text,
    String? systemText,
    List<Map<String, String>>? chatHistory,
  }) async {
    if (key.isEmpty) return null;
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      final msgs = <Map<String, dynamic>>[];
      if (systemText != null) msgs.add({'role': 'system', 'content': systemText});
      if (chatHistory != null) {
        for (final h in chatHistory) {
          msgs.add({'role': h['role'] == 'model' ? 'assistant' : 'user', 'content': h['text']});
        }
      }
      msgs.add({'role': 'user', 'content': text});
      request.add(utf8.encode(jsonEncode({'model': model, 'messages': msgs, 'max_tokens': 500, 'temperature': 0.7})));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      final decoded = jsonDecode(responseText) as Map<String, dynamic>;
      final choices = decoded['choices'] as List<dynamic>?;
      final content = choices?.first['message']?['content']?.toString() ?? '';
      if (content.isEmpty) return {'_error': 'EMPTY'};
      return {'candidates': [{'content': {'parts': [{'text': content}]}}]};
    } catch (e) {
      return {'_error': 'EXCEPTION: $e'};
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>?> callChatWithFallback({required String text, String? systemText}) async {
    final hist = history();
    final geminiData = await callGeminiWithFallback(
      models: const ['gemini-3.8-flash','gemini-3-flash','gemini-3-pro','gemini-2.5-pro','gemini-2.5-flash','gemini-2.5-flash-lite','gemini-2.0-flash','gemini-2.0-flash-lite','gemini-1.5-flash','gemini-1.5-pro'],
      systemText: systemText,
      parts: [{'text': text}],
      chatHistory: hist,
    );
    if (geminiData != null && geminiData['_error'] == null) return geminiData;
    Map<String, dynamic>? groqData;
    try {
      groqData = await callOpenAiCompatible(url: 'https://api.groq.com/openai/v1/chat/completions', key: groqApiKey, model: 'openai/gpt-oss-120b', text: text, systemText: systemText, chatHistory: hist).timeout(const Duration(seconds: 25));
    } catch (_) { groqData = {'_error': 'TIMEOUT'}; }
    if (groqData != null && groqData['_error'] == null) return groqData;
    Map<String, dynamic>? orData;
    try {
      orData = await callOpenAiCompatible(url: 'https://openrouter.ai/api/v1/chat/completions', key: openRouterApiKey, model: 'openai/gpt-oss-120b:free', text: text, systemText: systemText, chatHistory: hist).timeout(const Duration(seconds: 25));
    } catch (_) { orData = {'_error': 'TIMEOUT'}; }
    if (orData != null && orData['_error'] == null) return orData;
    return orData ?? groqData ?? geminiData;
  }

  String readText(Map<String, dynamic> data) {
    final candidates = data['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return '';
    final content = candidates.first['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null) return '';
    return parts.map((p) => p['text']?.toString() ?? '').join().trim();
  }

  Uint8List? readImage(Map<String, dynamic> data) {
    final candidates = data['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final content = candidates.first['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null) return null;
    for (final part in parts) {
      final inlineData = part['inlineData'] as Map<String, dynamic>?;
      final b64 = inlineData?['data']?.toString();
      if (b64 != null && b64.isNotEmpty) return base64Decode(b64);
    }
    return null;
  }

  Future<void> sendMessage({bool regenerate = false}) async {
    if (isLoading) return;
    final String text;
    final HsisaMode sendMode;
    Uint8List? userImageBytes;
    String? mime;
    if (regenerate) {
      if (lastText == null) return;
      text = lastText!;
      sendMode = lastMode;
      userImageBytes = lastImageBytes;
      mime = lastMime;
      if (messages.isNotEmpty && !messages.last.isUser) {
        setState(() => messages.removeLast());
      }
    } else {
      text = controller.text.trim();
      if (text.isEmpty) return;
      if (mode == HsisaMode.edit && selectedImage == null) return;
      sendMode = mode;
      controller.clear();
      final imageToSend = selectedImage;
      if (imageToSend != null) {
        userImageBytes = await imageToSend.readAsBytes();
        mime = mimeOf(imageToSend.path);
      }
      lastText = text;
      lastMode = sendMode;
      lastImageBytes = userImageBytes;
      lastMime = mime;
      setState(() {
        messages.add(ChatMessage(text, true, userImageBytes));
        selectedImage = null;
      });
    }
    setState(() => isLoading = true);
    scrollToBottom();
    try {
      if (sendMode == HsisaMode.chat) {
        final data = await callChatWithFallback(
          text: text,
          systemText: 'أنت Hsisa، مساعد ذكي ودود. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن واضحاً ومختصراً ومفيداً. جاوب في جوج سطور على الأكثر إلا طلب منك تفصيل.',
        );
        if (!mounted) return;
        setState(() {
          messages.add(ChatMessage(
            data == null ? 'المفتاح خاوي، ما وصلش للتطبيق.' : (data['_error'] != null ? 'السيرفر عامر دابا، عاود من بعد شوية.' : readText(data)),
            false,
          ));
        });
      } else {
        final parts = <Map<String, dynamic>>[{'text': text}];
        if (userImageBytes != null) {
          parts.add({'inlineData': {'mimeType': mime ?? 'image/jpeg', 'data': base64Encode(userImageBytes)}});
        }
        final data = await callGeminiWithFallback(models: const ['gemini-3-pro-image','gemini-2.5-flash-image'], isImage: true, parts: parts);
        if (!mounted) return;
        final imageBytes = data == null ? null : readImage(data);
        final answerText = data == null ? 'المفتاح خاوي، ما وصلش للتطبيق.' : (data['_error'] != null ? 'السيرفر عامر دابا، عاود من بعد شوية.' : (readText(data).isEmpty ? 'ها هي التصويرة اللي صاوبت ليك.' : readText(data)));
        setState(() {
          messages.add(ChatMessage(answerText, false, imageBytes));
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => messages.add(const ChatMessage('وقع شي خطأ، عاود جرب.', false)));
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
      scrollToBottom();
    }
  }

  Future<void> saveImage(Uint8List bytes) async {
    try {
      await Gal.putImageBytes(bytes, name: 'hsisa_${DateTime.now().millisecondsSinceEpoch}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تحفظات التصويرة في Gallery ✅')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ما قدرتش نحفظ التصويرة.')));
    }
  }

  void zoomImage(Uint8List bytes) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: Stack(children: [
          InteractiveViewer(minScale: 0.5, maxScale: 5, child: Center(child: Image.memory(bytes))),
          Positioned(
            top: 40,
            right: 16,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 30),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ]),
      ),
    );
  }

  Widget modeButton(String label, HsisaMode value, IconData icon) {
    final selected = mode == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => mode = value),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(color: selected ? const Color(0xFF7C3AED) : Colors.transparent, borderRadius: BorderRadius.circular(16)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label, style: const TextStyle(fontSize: 13))]),
        ),
      ),
    );
  }

  Widget smallBtn(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: Colors.white70),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF141422),
        actions: [
          IconButton(
            icon: const Icon(Icons.terminal, color: Color(0xFFA855F7)),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage())),
          ),
        ],
        title: const Row(children: [
          CircleAvatar(backgroundColor: Color(0xFF8B5CF6), child: Icon(Icons.auto_awesome, color: Colors.white)),
          SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Hsisa', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text('هضرة • تصاور • تعديل', style: TextStyle(fontSize: 13, color: Colors.white70)),
          ]),
        ]),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              modeButton('هضرة', HsisaMode.chat, Icons.chat),
              modeButton('صاوب تصويرة', HsisaMode.image, Icons.image),
              modeButton('بدل تصويرة', HsisaMode.edit, Icons.edit),
            ]),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: messages.length + (isLoading ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == messages.length) {
                return const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Row(mainAxisSize: MainAxisSize.min, children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 10), Text('Hsisa كيفكر...')])));
              }
              final message = messages[index];
              final isLastAi = !message.isUser && index == messages.length - 1;
              return Align(
                alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.all(12),
                  constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
                  decoration: BoxDecoration(color: message.isUser ? const Color(0xFF7C3AED) : const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(20)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (message.imageBytes != null)
                      InkWell(
                        onTap: () => zoomImage(message.imageBytes!),
                        child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(message.imageBytes!)),
                      ),
                    if (message.imageBytes != null) const SizedBox(height: 8),
                    SelectableText(message.text, style: const TextStyle(fontSize: 16, height: 1.5)),
                    if (!message.isUser)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(children: [
                          smallBtn(Icons.copy, 'Copy', () {
                            Clipboard.setData(ClipboardData(text: message.text));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تكوبا ✅')));
                          }),
                          if (message.imageBytes != null)
                            smallBtn(Icons.download, 'Save', () => saveImage(message.imageBytes!)),
                          if (isLastAi && lastText != null && !isLoading)
                            smallBtn(Icons.refresh, 'Regenerate', () => sendMessage(regenerate: true)),
                        ]),
                      ),
                  ]),
                ),
              );
            },
          ),
        ),
        if (selectedImage != null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.file(File(selectedImage!.path), width: 55, height: 55, fit: BoxFit.cover)),
              const SizedBox(width: 10),
              const Expanded(child: Text('التصويرة واجدة. كتب شنو بغيتي نبدل فيها.')),
              IconButton(onPressed: () => setState(() => selectedImage = null), icon: const Icon(Icons.close)),
            ]),
          ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(children: [
              IconButton.filled(onPressed: pickImage, icon: const Icon(Icons.add_photo_alternate), style: IconButton.styleFrom(backgroundColor: const Color(0xFF1E1E2E), foregroundColor: Colors.white, padding: const EdgeInsets.all(12))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: controller, minLines: 1, maxLines: 4, textInputAction: TextInputAction.send, onSubmitted: (_) => sendMessage(), decoration: InputDecoration(hintText: modeHint, filled: true, fillColor: const Color(0xFF1E1E2E), border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14)))),
              const SizedBox(width: 8),
              IconButton.filled(onPressed: isLoading ? null : () => sendMessage(), icon: const Icon(Icons.send), style: IconButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, padding: const EdgeInsets.all(14))),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ================= GHOST (purple) =================

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override
  State<GhostPage> createState() => _GhostPageState();
}

class _GhostPageState extends State<GhostPage> {
  static const Color purple = Color(0xFFA855F7);
  static const Color dim = Color(0xFF7C3AED);

  bool checkPassword(String text) {
    return sha256.convert(utf8.encode(text)).toString() ==
        sha256.convert(utf8.encode('_hsisa_')).toString();
  }

  bool locked = true;
  bool exitMode = false;
  bool busy = false;
  bool showIntro = false;
  int introPhase = 0;
  int autoIndex = 0;
  int matrixTick = 0;
  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  String lastGenerated = '';
  DateTime now = DateTime.now();
  Timer? clockTimer;
  Timer? sideTimer;
  Timer? matrixTimer;
  final ScrollController scroll = ScrollController();
  final ScrollController sideScroll = ScrollController();
  final ScrollController introScroll = ScrollController();
  List<dynamic> allApps = [];
  final List<String> introLines = [];
  final List<String> sideLines = [];

  static const List<String> autoPool = [
    'auto eth1', 'iface eth1 inet dhcp', 'interface {', '  eth0: {',
    '    ipv4: 192.168.1.42/24', '    ipv6: fe80::d3:1f0:52ac:fe22/64',
    '    gateway: 192.168.1.1', '    dns: 8.8.8.8', '  }', '}',
    'fs {', '  root: /dev/sda1', '  secret: /dev/sdb1',
    '  mount: /mnt/secret', '  type: crypto_fs', '}',
    'ssh-keygen -t rsa', 'secrets {', '  root: "**********"',
    '  backdoor: "letmein"', '}', 'dnsspoof -i eth0', 'proxy: 8080',
    'iface eth2 {', '  addr 172.16.0.69', '  mask 255.255.255.0', '}',
    'SocksPort 9050', 'users { hsisa, ghost }', 'ping 192.168.1.1 OK',
    'trace route ... OK', 'decrypt [████] 100%', 'sync core 3 :: 77%', '',
  ];

  final List<String> lines = [
    'Initializing quantum encryption...',
    'Access granted.',
    'Running decryption algorithm...',
    'Initializing completed.',
    'Ghost Console version 2.0-h',
    '',
    'users {',
    '  hsisa: {',
    '    uid: 1001',
    '    gid: 1001',
    '    home: /home/hsisa',
    '    shell: /bin/bash',
    '  }',
    '  ghost: {',
    '    uid: 1337',
    '    gid: 1337',
    '    home: /home/ghost',
    '    shell: /bin/bash',
    '  }',
    '}',
    '',
    'Type /play go + first & last letter, ex: /play go im',
    'Type /comment + description to generate code',
    '',
  ];
  final List<AudioPlayer> players = List.generate(4, (_) => AudioPlayer());
  int playerIndex = 0;
  Uint8List? clickBytes;

  Uint8List makeClick() {
    const sampleRate = 44100;
    const durationMs = 95;
    final samples = sampleRate * durationMs ~/ 1000;
    final data = ByteData(44 + samples * 2);
    void writeString(int offset, String s) {
      for (var i = 0; i < s.length; i++) data.setUint8(offset + i, s.codeUnitAt(i));
    }
    writeString(0, 'RIFF');
    data.setUint32(4, 36 + samples * 2, Endian.little);
    writeString(8, 'WAVEfmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, sampleRate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    writeString(36, 'data');
    data.setUint32(40, samples * 2, Endian.little);
    final rnd = Random(11);
    double noise = 0;
    for (var i = 0; i < samples; i++) {
      final t = i / sampleRate;
      final decay = exp(-t * 42);
      noise = noise * 0.72 + (rnd.nextDouble() * 2 - 1) * 0.28;
      final wave = sin(2 * pi * 165 * t) * 0.75 + sin(2 * pi * 330 * t) * 0.25 + noise * 0.55;
      final value = (wave * decay * 30000).clamp(-32767, 32767).toInt();
      data.setInt16(44 + i * 2, value, Endian.little);
    }
    return data.buffer.asUint8List();
  }

  void keySound() {
    HapticFeedback.lightImpact();
    clickBytes ??= makeClick();
    final player = players[playerIndex];
    playerIndex = (playerIndex + 1) % players.length;
    player.stop().then((_) => player.play(BytesSource(clickBytes!)));
  }

  @override
  void initState() {
    super.initState();
    clockTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
    sideTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || locked || showIntro) return;
      setState(() {
        sideLines.add(autoPool[autoIndex % autoPool.length]);
        autoIndex++;
        if (sideLines.length > 120) sideLines.removeRange(0, sideLines.length - 120);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sideScroll.hasClients) sideScroll.jumpTo(sideScroll.position.maxScrollExtent);
      });
    });
    matrixTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (mounted && !locked) setState(() => matrixTick++);
    });
  }

  @override
  void dispose() {
    clockTimer?.cancel();
    sideTimer?.cancel();
    matrixTimer?.cancel();
    scroll.dispose();
    sideScroll.dispose();
    introScroll.dispose();
    for (final p in players) p.dispose();
    super.dispose();
  }

  void add(String text) {
    setState(() {
      lines.add(text);
      if (lines.length > 900) lines.removeRange(0, lines.length - 900);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void addMany(List<String> newLines) {
    setState(() {
      lines.addAll(newLines);
      if (lines.length > 900) lines.removeRange(0, lines.length - 900);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void pressKey(String key) {
    if (busy || showIntro) return;
    keySound();
    if (key == '⌫') {
      if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1));
    } else if (key == '⏎') {
      submit();
    } else if (key == 'SPACE') {
      setState(() => input += ' ');
    } else if (key == '⇧' || key == '123' || key == '#+=') {
      return;
    } else {
      setState(() => input += key);
    }
  }

  Future<void> playIntro() async {
    setState(() {
      showIntro = true;
      introPhase = 0;
      introLines.clear();
    });
    final boot = <String>[
      '[    0.000000] GHOST-UI kernel 6.6.6-hsisa booting',
      '[    0.012431] CPU0: quantum core detected',
      '[    0.024118] Memory: 8192MB available',
      '[    0.031902] PCI: probing devices...',
      '[    0.045667] eth0: link up 1000Mbps full duplex',
      '[    0.058201] wlan0: associated, signal -42 dBm',
      '[    0.071334] EXT4-fs (sda1): mounted filesystem',
      '[    0.089112] crypto_fs: secret volume unlocked',
      '[    0.102540] Loading module ghost_console.ko',
      '[    0.118773] Loading module keyboard_hack.ko',
      '[    0.134209] Loading module app_launcher.ko',
      '[    0.149881] systemd[1]: Started Ghost Display Manager',
      '[    0.163402] systemd[1]: Reached target Graphical Interface',
      '[    0.178990] tor[1337]: Bootstrapped 100% (done)',
      '[    0.192341] ssh: listening on port 22',
      '[    0.207665] firewall: rules loaded, 0 dropped',
      '[    0.221018] matrix: rendering rain... OK',
      '[    0.236554] clock: synchronized',
      '[    0.251207] user hsisa authenticated',
      '[    0.268431] Starting GHOST-UI session...',
    ];
    for (var i = 0; i < boot.length; i += 2) {
      if (!mounted) return;
      setState(() {
        introLines.add(boot[i]);
        if (i + 1 < boot.length) introLines.add(boot[i + 1]);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (introScroll.hasClients) introScroll.jumpTo(introScroll.position.maxScrollExtent);
      });
      keySound();
      await Future.delayed(const Duration(milliseconds: 90));
    }
    await Future.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;
    setState(() => introPhase = 1);
    keySound();
    await Future.delayed(const Duration(milliseconds: 1300));
    if (!mounted) return;
    setState(() => introPhase = 2);
    await Future.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => showIntro = false);
  }

  Future<void> submit() async {
    final text = input.trim();
    setState(() => input = '');
    if (locked) {
      if (checkPassword(text)) {
        if (exitMode) {
          ghostArmed = false;
          try { await homeChannel.invokeMethod('openHomeSettings'); } catch (_) {}
          if (mounted) {
            Navigator.pushAndRemoveUntil(
              context,
              MaterialPageRoute(builder: (_) => const ChatPage()),
              (route) => false,
            );
          }
        } else {
          ghostArmed = true;
          setState(() {
            locked = false;
            lockMsg = 'ENTER PASSWORD';
            showIntro = true;
            introPhase = 0;
            introLines.clear();
          });
          try {
            allApps = await InstalledApps.getInstalledApps();
          } catch (_) {
            allApps = [];
          }
          try { await homeChannel.invokeMethod('requestHome'); } catch (_) {}
          await playIntro();
        }
      } else {
        HapticFeedback.heavyImpact();
        setState(() => lockMsg = exitMode ? 'ACCESS DENIED // WRONG EXIT CODE' : 'ACCESS DENIED // TRY AGAIN');
      }
      return;
    }
    await runCommand(text);
  }

  Future<String?> generateCode(String prompt) async {
    const systemText =
        'You are a code generator inside a terminal. The user describes code they want, possibly in Moroccan Darija. Reply with ONLY the code, complete and ready to copy-paste, no explanation before or after. If the language is not specified, use Dart/Flutter.';
    if (geminiApiKey.isNotEmpty) {
      for (final model in const ['gemini-3-flash','gemini-2.5-flash','gemini-2.5-pro','gemini-2.0-flash']) {
        final client = HttpClient();
        try {
          final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey');
          final request = await client.postUrl(uri);
          request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
          request.headers.set('x-goog-api-key', geminiApiKey);
          request.add(utf8.encode(jsonEncode({
            'systemInstruction': {'parts': [{'text': systemText}]},
            'contents': [
              {'role': 'user', 'parts': [{'text': prompt}]}
            ],
            'generationConfig': {'maxOutputTokens': 3000, 'temperature': 0.4},
          })));
          final response = await request.close().timeout(const Duration(seconds: 40));
          final responseText = await response.transform(utf8.decoder).join();
          if (response.statusCode == 200) {
            final decoded = jsonDecode(responseText) as Map<String, dynamic>;
            final candidates = decoded['candidates'] as List<dynamic>?;
            final parts = candidates?.first['content']?['parts'] as List<dynamic>?;
            final text = parts?.map((p) => p['text']?.toString() ?? '').join().trim() ?? '';
            if (text.isNotEmpty) return text;
          }
        } catch (_) {
        } finally {
          client.close();
        }
      }
    }
    if (groqApiKey.isNotEmpty) {
      final client = HttpClient();
      try {
        final request = await client.postUrl(Uri.parse('https://api.groq.com/openai/v1/chat/completions'));
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $groqApiKey');
        request.add(utf8.encode(jsonEncode({
          'model': 'openai/gpt-oss-120b',
          'messages': [
            {'role': 'system', 'content': systemText},
            {'role': 'user', 'content': prompt},
          ],
          'max_tokens': 3000,
          'temperature': 0.4,
        })));
        final response = await request.close().timeout(const Duration(seconds: 40));
        final responseText = await response.transform(utf8.decoder).join();
        if (response.statusCode == 200) {
          final decoded = jsonDecode(responseText) as Map<String, dynamic>;
          final choices = decoded['choices'] as List<dynamic>?;
          final text = choices?.first['message']?['content']?.toString().trim() ?? '';
          if (text.isNotEmpty) return text;
        }
      } catch (_) {
      } finally {
        client.close();
      }
    }
    return null;
  }

  Future<void> fakeHack(String appName) async {
    final rnd = Random();
    final templates = [
      'resolving package :: $appName',
      'handshake :: 192.168.${rnd.nextInt(255)}.${rnd.nextInt(255)} OK',
      'loading module /system/app/$appName.so',
      'bypass check ............ OK',
      'injecting intent :: android.intent.action.MAIN',
      'memory map 0x${rnd.nextInt(999999).toRadixString(16)} -> 0x${rnd.nextInt(999999).toRadixString(16)}',
      'decrypting token [██████████] 100%',
      'sync core ${rnd.nextInt(8)} :: ${40 + rnd.nextInt(60)}%',
      'quantum tunnel established :: port 9050',
      'verifying signature ............ OK',
      'ssh-keygen -t rsa -b 4096',
      'dnsspoof -i eth0 :: spoofing...',
      'opening $appName ...',
    ];
    add('----- LAUNCH SEQUENCE x7 :: $appName -----');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      if (!mounted) return;
      addMany(List.generate(7, (_) => templates[rnd.nextInt(templates.length)]));
      final target = (i + 1) * 100;
      final wait = target - watch.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
    }
    add('> LAUNCHING $appName');
  }

  Future<void> launchApp(dynamic app) async {
    if (busy) return;
    keySound();
    setState(() {
      busy = true;
      input = '';
    });
    try {
      await fakeHack(app.name);
      await InstalledApps.startApp(app.packageName);
    } catch (_) {
      add('ERROR: could not open ${app.name}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> runCommand(String raw) async {
    var text = raw.trim();
    var lower = text.toLowerCase();
    if (lower.startsWith('/')) {
      text = text.substring(1);
      lower = lower.substring(1);
    }
    if (text.isEmpty) return;
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') {
      add('help - apps - clear - exit - copy');
      add('/play go im  -> Instagram (first + last letter)');
      add('/comment <description>  -> generate code');
      add('/copy  -> copy generated code');
      return;
    }
    if (lower == 'clear') {
      setState(() => lines.clear());
      return;
    }
    if (lower == 'copy') {
      if (lastGenerated.isEmpty) {
        add('Nothing to copy. Use /comment first.');
      } else {
        await Clipboard.setData(ClipboardData(text: lastGenerated));
        add('COPIED ✅ (${lastGenerated.length} chars)');
      }
      return;
    }
    if (lower == 'exit' || lower == 'lock') {
      setState(() {
        locked = true;
        exitMode = true;
        lockMsg = 'ENTER EXIT CODE';
        input = '';
      });
      return;
    }
    if (lower.startsWith('comment ') || lower.startsWith('code ')) {
      final prompt = text.substring(text.indexOf(' ') + 1).trim();
      if (prompt.isEmpty) {
        add('Usage: /comment + description of the code');
        return;
      }
      setState(() => busy = true);
      add('GENERATING CODE :: $prompt');
      add('connecting to Hsisa AI ...');
      try {
        final result = await generateCode(prompt);
        if (result == null) {
          add('ERROR: server busy, try again.');
        } else {
          lastGenerated = result;
          add('----- GENERATED CODE -----');
          addMany(result.split('\n'));
          add('----- END -----');
          add('Type /copy to copy this code');
        }
      } catch (_) {
        add('ERROR: generation failed.');
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    setState(() => busy = true);
    try {
      if (allApps.isEmpty) allApps = await InstalledApps.getInstalledApps();
    } catch (_) {
      add('ERROR: no permission to read apps');
      setState(() => busy = false);
      return;
    }
    if (lower == 'apps') {
      addMany(allApps.map((a) => a.name.toString()).toList());
      setState(() => busy = false);
      return;
    }
    if (lower.startsWith('play go')) {
      final code = lower.substring('play go'.length).trim();
      if (code.length < 2) {
        add('Usage: /play go + first & last letter, ex: /play go im');
        setState(() => busy = false);
        return;
      }
      final first = code[0];
      final last = code[1];
      final found = allApps.where((app) {
        final name = app.name.toLowerCase().trim();
        return name.isNotEmpty && name[0] == first && name[name.length - 1] == last;
      }).toList();
      if (found.isEmpty) {
        add('No app starting with "$first" and ending with "$last"');
        setState(() => busy = false);
        return;
      }
      if (found.length > 1) {
        add('Found ${found.length}: ${found.map((a) => a.name).join(', ')}');
        add('Opening first: ${found.first.name}');
      }
      setState(() => busy = false);
      await launchApp(found.first);
      return;
    }
    final aliases = {'ig': 'instagram', 'wa': 'whatsapp'};
    final search = aliases[lower] ?? lower;
    final found = allApps.where((app) => app.name.toLowerCase().contains(search)).toList();
    if (found.isEmpty) {
      add('App not found: $lower');
      setState(() => busy = false);
      return;
    }
    setState(() => busy = false);
    await launchApp(found.first);
  }

  void chipTap(String label) {
    keySound();
    if (label == 'Apps') {
      runCommand('apps');
    } else if (label == 'config') {
      add('config { theme: ghost_purple, sound: on, password: **** }');
    } else if (label == 'themes') {
      add('themes: [ghost_purple] [aris_blue] [matrix]');
    } else if (label == 'QR Scan') {
      add('QR scanner module loading... camera permission required');
    } else if (label == 'New Folder') {
      add('mkdir /home/hsisa/new_folder ............ OK');
    } else if (label == 'Find out more') {
      add('searching system for "$input" ...');
    }
  }

  Widget resultChip(String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: purple.withOpacity(0.8)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 14)),
        ),
      ),
    );
  }

  Widget systemResult() {
    final query = input.trim().toLowerCase();
    final suggestions = (locked || query.isEmpty || query.startsWith('/'))
        ? <dynamic>[]
        : allApps.where((app) => app.name.toLowerCase().contains(query)).take(8).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Text('SYSTEM RESULT', style: TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 12, letterSpacing: 1)),
      ),
      SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            if (suggestions.isEmpty) ...[
              for (final label in ['Apps', 'config', 'themes', 'QR Scan', 'New Folder'])
                resultChip(label, () => chipTap(label)),
            ] else ...[
              for (final app in suggestions)
                resultChip(app.name, () => launchApp(app)),
              resultChip('Find out more', () => chipTap('Find out more')),
            ],
          ],
        ),
      ),
    ]);
  }

  Widget keyBtn(String label, {int flex = 1}) {
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: () => pressKey(label),
        child: Container(
          height: 52,
          alignment: Alignment.center,
          child: label == 'SPACE'
              ? Container(
                  height: 44,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(border: Border.all(color: purple), borderRadius: BorderRadius.circular(8)),
                )
              : Text(label, style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 21)),
        ),
      ),
    );
  }

  Widget keyboard() {
    final rows = [
      ['q','w','e','r','t','y','u','i','o','p'],
      ['a','s','d','f','g','h','j','k','l','_'],
      ['⇧','z','x','c','v','b','n','m','⌫'],
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Column(children: [
        for (final row in rows) Row(children: [for (final k in row) keyBtn(k)]),
        Row(children: [
          keyBtn('/', flex: 1),
          keyBtn('123', flex: 2),
          keyBtn('SPACE', flex: 5),
          keyBtn('#+=', flex: 2),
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
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock, color: purple, size: 52),
            const SizedBox(height: 16),
            Text(exitMode ? 'GHOST // EXIT LOCK' : 'GHOST // LOCKED',
                style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 15, letterSpacing: 2)),
            const SizedBox(height: 10),
            Text(lockMsg,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 13, letterSpacing: 1)),
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(border: Border.all(color: dim)),
              alignment: Alignment.center,
              child: Text(input.isEmpty ? '_ _ _ _ _ _ _' : '●' * input.length,
                  style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, letterSpacing: 4)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget introScreen() {
    if (introPhase == 0) {
      return Container(
        color: Colors.black,
        padding: const EdgeInsets.fromLTRB(18, 60, 18, 18),
        child: ListView.builder(
          controller: introScroll,
          itemCount: introLines.length,
          itemBuilder: (_, i) => Text(introLines[i],
              style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 11, height: 1.35)),
        ),
      );
    }
    if (introPhase == 1) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white, width: 1.6),
            boxShadow: [BoxShadow(color: purple.withOpacity(0.6), blurRadius: 24)],
          ),
          child: const Text('GHOST-UI',
              style: TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 30, fontWeight: FontWeight.bold, letterSpacing: 2)),
        ),
      );
    }
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 60, end: 280),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOut,
        builder: (_, height, child) => Container(
          width: double.infinity,
          height: height,
          decoration: BoxDecoration(border: Border.all(color: Colors.white70)),
          alignment: Alignment.center,
          child: child,
        ),
        child: const Text('Welcome back, hsisa',
            style: TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 16)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sec = now.second.toString().padLeft(2, '0');
    const days = ['MON','TUE','WED','THU','FRI','SAT','SUN'];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!locked && !showIntro) {
          setState(() {
            locked = true;
            exitMode = true;
            lockMsg = 'ENTER EXIT CODE';
            input = '';
          });
        } else if (locked && !exitMode) {
          setState(() => lockMsg = 'ACCESS DENIED // PASSWORD REQUIRED');
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Column(children: [
              if (locked) lockScreen(),
              if (!locked) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: 165,
                      height: 165,
                      child: Stack(alignment: Alignment.center, children: [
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
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        height: 165,
                        decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.6))),
                        child: ClipRect(
                          child: CustomPaint(
                            size: const Size(double.infinity, 165),
                            painter: MatrixPainter(matrixTick),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('⚒ console', style: TextStyle(color: purple, fontFamily: 'monospace', fontSize: 14)),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(
                        flex: 7,
                        child: Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                          child: ListView.builder(
                            controller: scroll,
                            itemCount: lines.length,
                            itemBuilder: (_, i) => Text(lines[i],
                                style: const TextStyle(color: purple, fontFamily: 'monospace', fontSize: 12.5, height: 1.35)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(border: Border.all(color: dim.withOpacity(0.7))),
                          child: ListView.builder(
                            controller: sideScroll,
                            itemCount: sideLines.length,
                            itemBuilder: (_, i) => Text(sideLines[i],
                                style: const TextStyle(color: dim, fontFamily: 'monospace', fontSize: 9.5, height: 1.3)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                systemResult(),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      input.isEmpty ? (locked ? 'Enter code' : '/comment ...') : (locked ? '●' * input.length : input),
                      style: TextStyle(
                        color: input.isEmpty ? dim : purple,
                        fontFamily: 'monospace',
                        fontSize: 19,
                        decoration: TextDecoration.underline,
                        decorationColor: purple,
                      ),
                    ),
                  ),
                  if (input.isNotEmpty)
                    InkWell(
                      onTap: () {
                        keySound();
                        setState(() => input = '');
                      },
                      child: const Text('✕', style: TextStyle(color: purple, fontSize: 24)),
                    ),
                  const SizedBox(width: 14),
                  InkWell(
                    onTap: () {
                      keySound();
                      submit();
                    },
                    child: const Text('⏎', style: TextStyle(color: purple, fontSize: 26)),
                  ),
                ]),
              ),
              keyboard(),
            ]),
            if (showIntro) Positioned.fill(child: introScreen()),
          ]),
        ),
      ),
    );
  }
}

class MatrixPainter extends CustomPainter {
  final int tick;
  MatrixPainter(this.tick);

  @override
  void paint(Canvas canvas, Size size) {
    const chars = 'アイウエオカキクケコサシスセソ0123456789ABCDEFXYZ';
    const colWidth = 11.0;
    const rowHeight = 11.0;
    final cols = (size.width / colWidth).floor();
    final rows = (size.height / rowHeight).floor();
    for (var c = 0; c < cols; c++) {
      final speed = 1 + (c * 7) % 3;
      final head = (tick * speed + c * 13) % (rows + 14);
      for (var r = 0; r < rows; r++) {
        final dist = head - r;
        if (dist < 0 || dist > 12) continue;
        final rnd = Random(c * 1000 + r * 37 + (tick ~/ 2));
        final ch = chars[rnd.nextInt(chars.length)];
        final opacity = dist == 0 ? 1.0 : (1 - dist / 13) * 0.85;
        final painter = TextPainter(
          text: TextSpan(
            text: ch,
            style: TextStyle(
              color: dist == 0
                  ? Colors.white.withOpacity(opacity)
                  : const Color(0xFFA855F7).withOpacity(opacity),
              fontFamily: 'monospace',
              fontSize: 9,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(canvas, Offset(c * colWidth, r * rowHeight));
      }
    }
  }

  @override
  bool shouldRepaint(MatrixPainter old) => old.tick != tick;
}

class ClockPainter extends CustomPainter {
  final DateTime now;
  ClockPainter(this.now);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    const purple = Color(0xFFA855F7);
    final ring = Paint()
      ..color = purple.withOpacity(0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(center, radius - 4, ring);
    canvas.drawCircle(center, radius - 18, ring..color = purple.withOpacity(0.35));
    for (var i = 0; i < 60; i++) {
      final angle = i * pi / 30;
      final long = i % 5 == 0;
      final r1 = radius - (long ? 16 : 10);
      final r2 = radius - 4;
      final p = Paint()
        ..color = i == 0 ? Colors.red : purple.withOpacity(long ? 0.95 : 0.45)
        ..strokeWidth = long ? 2.4 : 1;
      canvas.drawLine(
        center + Offset(cos(angle - pi / 2) * r1, sin(angle - pi / 2) * r1),
        center + Offset(cos(angle - pi / 2) * r2, sin(angle - pi / 2) * r2),
        p,
      );
    }
    void hand(double fraction, double length, double width, Color color) {
      final angle = fraction * 2 * pi - pi / 2;
      final p = Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(center, center + Offset(cos(angle) * length, sin(angle) * length), p);
    }
    final ms = now.millisecond / 1000;
    hand((now.second + ms) / 60, radius - 24, 1.6, Colors.red);
    hand((now.minute + now.second / 60) / 60, radius - 34, 3, purple);
    hand(((now.hour % 12) + now.minute / 60) / 12, radius - 52, 4.5, Colors.white);
    canvas.drawCircle(center, 4, Paint()..color = purple);
  }

  @override
  bool shouldRepaint(ClockPainter old) => old.now != now;
}
