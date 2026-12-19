import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:installed_apps/installed_apps.dart';

const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');
const String openRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');

void main() {
  runApp(const HsisaApp());
}

class HsisaApp extends StatelessWidget {
  const HsisaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Hsisa',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B12),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF8B5CF6),
          secondary: Color(0xFF22D3EE),
        ),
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

  Future<void> pickImage() async {
    final image = await picker.pickImage(source: ImageSource.gallery);
    if (image == null) return;
    setState(() {
      selectedImage = image;
      mode = HsisaMode.edit;
    });
  }

  Future<Map<String, dynamic>?> callGemini({
    required String model,
    required List<Map<String, dynamic>> parts,
    String? systemText,
    bool isImage = false,
  }) async {
    if (geminiApiKey.isEmpty) return null;
    final client = HttpClient();
    try {
      final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey');
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set('x-goog-api-key', geminiApiKey);
      final body = <String, dynamic>{
        'contents': [
          {'role': 'user', 'parts': parts}
        ],
      };
      if (systemText != null) {
        body['systemInstruction'] = {
          'parts': [
            {'text': systemText}
          ]
        };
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
  }) async {
    Map<String, dynamic>? lastError;
    for (final model in models) {
      Map<String, dynamic>? data;
      try {
        data = await callGemini(model: model, parts: parts, systemText: systemText, isImage: isImage)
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
  }) async {
    if (key.isEmpty) return null;
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      final msgs = <Map<String, dynamic>>[];
      if (systemText != null) msgs.add({'role': 'system', 'content': systemText});
      msgs.add({'role': 'user', 'content': text});
      request.add(utf8.encode(jsonEncode({'model': model, 'messages': msgs, 'max_tokens': 500, 'temperature': 0.7})));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      final decoded = jsonDecode(responseText) as Map<String, dynamic>;
      final choices = decoded['choices'] as List<dynamic>?;
      final content = choices?.first['message']?['content']?.toString() ?? '';
      if (content.isEmpty) return {'_error': 'EMPTY'};
      return {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': content}
              ]
            }
          }
        ]
      };
    } catch (e) {
      return {'_error': 'EXCEPTION: $e'};
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>?> callChatWithFallback({required String text, String? systemText}) async {
    final geminiData = await callGeminiWithFallback(
      models: const ['gemini-3.8-flash','gemini-3-flash','gemini-3-pro','gemini-2.5-pro','gemini-2.5-flash','gemini-2.5-flash-lite','gemini-2.0-flash','gemini-2.0-flash-lite','gemini-1.5-flash','gemini-1.5-pro'],
      systemText: systemText,
      parts: [{'text': text}],
    );
    if (geminiData != null && geminiData['_error'] == null) return geminiData;
    Map<String, dynamic>? groqData;
    try {
      groqData = await callOpenAiCompatible(url: 'https://api.groq.com/openai/v1/chat/completions', key: groqApiKey, model: 'openai/gpt-oss-120b', text: text, systemText: systemText).timeout(const Duration(seconds: 25));
    } catch (_) { groqData = {'_error': 'TIMEOUT'}; }
    if (groqData != null && groqData['_error'] == null) return groqData;
    Map<String, dynamic>? orData;
    try {
      orData = await callOpenAiCompatible(url: 'https://openrouter.ai/api/v1/chat/completions', key: openRouterApiKey, model: 'openai/gpt-oss-120b:free', text: text, systemText: systemText).timeout(const Duration(seconds: 25));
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

  Future<void> sendMessage() async {
    final text = controller.text.trim();
    if (text.isEmpty || isLoading) return;
    if (mode == HsisaMode.edit && selectedImage == null) return;
    controller.clear();
    final imageToSend = selectedImage;
    Uint8List? userImageBytes;
    if (imageToSend != null) userImageBytes = await imageToSend.readAsBytes();
    setState(() {
      messages.add(ChatMessage(text, true, userImageBytes));
      selectedImage = null;
      isLoading = true;
    });
    scrollToBottom();
    if (mode == HsisaMode.chat) {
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
        isLoading = false;
      });
    } else {
      final parts = <Map<String, dynamic>>[{'text': text}];
      if (userImageBytes != null) {
        parts.add({'inlineData': {'mimeType': 'image/jpeg', 'data': base64Encode(userImageBytes)}});
      }
      final data = await callGeminiWithFallback(models: const ['gemini-3-pro-image','gemini-2.5-flash-image'], isImage: true, parts: parts);
      if (!mounted) return;
      final imageBytes = data == null ? null : readImage(data);
      final answerText = data == null ? 'المفتاح خاوي، ما وصلش للتطبيق.' : (data['_error'] != null ? 'السيرفر عامر دابا، عاود من بعد شوية.' : (readText(data).isEmpty ? 'ها هي التصويرة اللي صاوبت ليك.' : readText(data)));
      setState(() {
        messages.add(ChatMessage(answerText, false, imageBytes));
        isLoading = false;
      });
    }
    scrollToBottom();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF141422),
        actions: [
          IconButton(
            icon: const Icon(Icons.terminal, color: Color(0xFF00FF41)),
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
              return Align(
                alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.all(12),
                  constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
                  decoration: BoxDecoration(color: message.isUser ? const Color(0xFF7C3AED) : const Color(0xFF1E1E2E), borderRadius: BorderRadius.circular(20)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (message.imageBytes != null) ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(message.imageBytes!)),
                    if (message.imageBytes != null) const SizedBox(height: 8),
                    SelectableText(message.text, style: const TextStyle(fontSize: 16, height: 1.5)),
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
              IconButton.filled(onPressed: isLoading ? null : sendMessage, icon: const Icon(Icons.send), style: IconButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, padding: const EdgeInsets.all(14))),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ================= GHOST =================

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override
  State<GhostPage> createState() => _GhostPageState();
}

class _GhostPageState extends State<GhostPage> {
  static const String password = '_hsisa_';
  static const Color green = Color(0xFF00FF41);
  static const Color bg = Colors.black;

  bool locked = true;
  bool exitMode = false;
  bool busy = false;
  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  DateTime now = DateTime.now();
  Timer? clockTimer;
  final ScrollController scroll = ScrollController();
  final List<String> lines = [
    'GHOST-OS // HSISA TERMINAL v2.0',
    'SECURE CHANNEL ESTABLISHED',
    'Type "help" to see commands',
    'Type "exit" to lock and leave',
    '',
  ];

  @override
  void initState() {
    super.initState();
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    clockTimer?.cancel();
    scroll.dispose();
    super.dispose();
  }

  void add(String text) {
    setState(() => lines.add(text));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void keySound() {
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.lightImpact();
  }

  void pressKey(String key) {
    if (busy) return;
    keySound();
    if (key == '⌫') {
      if (input.isNotEmpty) setState(() => input = input.substring(0, input.length - 1));
    } else if (key == '⏎') {
      submit();
    } else if (key == 'SPACE') {
      setState(() => input += ' ');
    } else {
      setState(() => input += key);
    }
  }

  Future<void> submit() async {
    final text = input.trim();
    setState(() => input = '');
    if (locked) {
      if (text == password) {
        keySound();
        if (exitMode) {
          if (mounted) Navigator.pop(context);
        } else {
          setState(() {
            locked = false;
            lockMsg = 'ENTER PASSWORD';
          });
          add('ACCESS GRANTED // WELCOME');
        }
      } else {
        HapticFeedback.heavyImpact();
        setState(() => lockMsg = 'ACCESS DENIED // TRY AGAIN');
      }
      return;
    }
    await runCommand(text);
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
      'opening $appName ...',
    ];
    for (var i = 0; i < 28; i++) {
      add(templates[rnd.nextInt(templates.length)]);
      await Future.delayed(const Duration(milliseconds: 45));
    }
    add('> LAUNCHING $appName');
    await Future.delayed(const Duration(milliseconds: 250));
  }

  Future<void> runCommand(String raw) async {
    var text = raw.toLowerCase();
    if (text.startsWith('/')) text = text.substring(1);
    if (text.isEmpty) return;
    add('ghost@hsisa:~\$ $text');
    if (text == 'help') {
      add('help - apps - clear - exit');
      add('Or type any app name: instagram, whatsapp, anime slayer');
      return;
    }
    if (text == 'clear') {
      setState(() => lines.clear());
      return;
    }
    if (text == 'exit' || text == 'lock') {
      setState(() {
        locked = true;
        exitMode = true;
        lockMsg = 'ENTER PASSWORD TO EXIT';
      });
      return;
    }
    setState(() => busy = true);
    final apps = await InstalledApps.getInstalledApps();
    if (text == 'apps') {
      for (final app in apps) add(app.name);
      setState(() => busy = false);
      return;
    }
    final aliases = {'ig': 'instagram', 'wa': 'whatsapp'};
    final search = aliases[text] ?? text;
    final found = apps.where((app) => app.name.toLowerCase().contains(search)).toList();
    if (found.isEmpty) {
      add('App not found: $text');
      setState(() => busy = false);
      return;
    }
    await fakeHack(found.first.name);
    await InstalledApps.startApp(found.first.packageName);
    if (mounted) setState(() => busy = false);
  }

  Widget hudPanel(String title, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: green.withOpacity(0.5)),
        color: green.withOpacity(0.05),
      ),
      child: Column(children: [
        Text(title, style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 10)),
        Text(value, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget keyBtn(String label, {int flex = 1}) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: InkWell(
          onTap: () => pressKey(label),
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF0A1A0A),
              border: Border.all(color: green.withOpacity(0.35)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(label == 'SPACE' ? '' : label,
                style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 15)),
          ),
        ),
      ),
    );
  }

  Widget keyboard() {
    final rows = [
      ['1','2','3','4','5','6','7','8','9','0'],
      ['q','w','e','r','t','y','u','i','o','p'],
      ['a','s','d','f','g','h','j','k','l','_'],
      ['z','x','c','v','b','n','m','/','.','⌫'],
    ];
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
      child: Column(children: [
        for (final row in rows) Row(children: [for (final k in row) keyBtn(k)]),
        Row(children: [keyBtn('SPACE', flex: 6), keyBtn('⏎', flex: 3)]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sec = now.second.toString().padLeft(2, '0');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!locked) {
          setState(() {
            locked = true;
            exitMode = true;
            lockMsg = 'ENTER PASSWORD TO EXIT';
            input = '';
          });
        } else if (!exitMode) {
          setState(() => lockMsg = 'ACCESS DENIED // PASSWORD REQUIRED');
        }
      },
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: Column(children: [
            const SizedBox(height: 10),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              hudPanel('BAT', '87%'),
              const SizedBox(width: 8),
              Container(
                width: 110,
                height: 110,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: green, width: 2),
                  boxShadow: [BoxShadow(color: green.withOpacity(0.4), blurRadius: 18)],
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(time, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 26, fontWeight: FontWeight.bold)),
                  Text(sec, style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 13)),
                ]),
              ),
              const SizedBox(width: 8),
              Column(children: [hudPanel('MEM', '42%'), const SizedBox(height: 6), hudPanel('WIFI', 'ON')]),
            ]),
            const SizedBox(height: 10),
            Text(locked ? '🔒 GHOST // LOCKED' : 'GHOST // HSISA CONSOLE',
                style: const TextStyle(color: green, fontFamily: 'monospace', letterSpacing: 2, fontSize: 13)),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  border: Border.all(color: green.withOpacity(0.5)),
                  color: Colors.black,
                ),
                child: locked
                    ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const Icon(Icons.lock, color: green, size: 48),
                        const SizedBox(height: 14),
                        Text(lockMsg, style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 15, letterSpacing: 1)),
                        const SizedBox(height: 16),
                        Text(input.isEmpty ? '_ _ _ _ _ _ _' : '●' * input.length,
                            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 24, letterSpacing: 4)),
                      ])
                    : ListView.builder(
                        controller: scroll,
                        itemCount: lines.length,
                        itemBuilder: (_, i) => Text(lines[i],
                            style: const TextStyle(color: green, fontFamily: 'monospace', fontSize: 13, height: 1.35)),
                      ),
              ),
            ),
            if (!locked)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(children: [
                  const Text('ghost@hsisa:~\$ ', style: TextStyle(color: green, fontFamily: 'monospace', fontSize: 15)),
                  Expanded(child: Text('$input▋', style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 15))),
                ]),
              ),
            keyboard(),
          ]),
        ),
      ),
    );
  }
}
