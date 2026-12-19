import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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
    const ChatMessage(
      'سلام! أنا Hsisa. نقدر نهضرو، نصاوبو تصاور خيالية، ونبدلو تصاورك.',
      false,
    ),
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
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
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
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$geminiApiKey',
      );

      final request = await client.postUrl(uri);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set('x-goog-api-key', geminiApiKey);

      final body = <String, dynamic>{
        'contents': [
          {
            'role': 'user',
            'parts': parts,
          },
        ],
      };

      if (systemText != null) {
        body['systemInstruction'] = {
          'parts': [
            {'text': systemText},
          ],
        };
      }

      if (isImage) {
        body['generationConfig'] = {
          'responseModalities': ['TEXT', 'IMAGE'],
        };
      } else {
        body['generationConfig'] = {
          'maxOutputTokens': 500,
          'temperature': 0.7,
        };
      }

      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      }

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
        data = await callGemini(
          model: model,
          parts: parts,
          systemText: systemText,
          isImage: isImage,
        ).timeout(const Duration(seconds: 25));
      } catch (_) {
        lastError = {'_error': 'TIMEOUT'};
        continue;
      }
      if (data == null) return null;
      if (data['_error'] == null) return data;
      final err = data['_error'].toString();
      if (err.contains('503') ||
          err.contains('429') ||
          err.contains('404') ||
          err.contains('UNAVAILABLE') ||
          err.contains('RESOURCE_EXHAUSTED')) {
        lastError = data;
        continue;
      }
      return data;
    }
    return lastError;
  }

  Future<Map<String, dynamic>?> callGroq({
    required String text,
    String? systemText,
  }) async {
    if (groqApiKey.isEmpty) return null;
    final client = HttpClient();
    try {
      final uri = Uri.parse('https://api.groq.com/openai/v1/chat/completions');
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $groqApiKey');
      final msgs = <Map<String, dynamic>>[];
      if (systemText != null) msgs.add({'role': 'system', 'content': systemText});
      msgs.add({'role': 'user', 'content': text});
      request.add(utf8.encode(jsonEncode({
        'model': 'openai/gpt-oss-120b',
        'messages': msgs,
        'max_tokens': 500,
        'temperature': 0.7,
      })));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      }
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

  Future<Map<String, dynamic>?> callOpenRouter({
    required String text,
    String? systemText,
  }) async {
    if (openRouterApiKey.isEmpty) return null;
    final client = HttpClient();
    try {
      final uri = Uri.parse('https://openrouter.ai/api/v1/chat/completions');
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $openRouterApiKey');
      request.headers.set('HTTP-Referer', 'https://hsisa.app');
      request.headers.set('X-Title', 'Hsisa');
      final msgs = <Map<String, dynamic>>[];
      if (systemText != null) msgs.add({'role': 'system', 'content': systemText});
      msgs.add({'role': 'user', 'content': text});
      request.add(utf8.encode(jsonEncode({
        'model': 'openai/gpt-oss-120b:free',
        'messages': msgs,
        'max_tokens': 500,
        'temperature': 0.7,
      })));
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        return {'_error': 'STATUS ${response.statusCode}: $responseText'};
      }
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

  Future<Map<String, dynamic>?> callChatWithFallback({
    required String text,
    String? systemText,
  }) async {
    final geminiData = await callGeminiWithFallback(
      models: const [
        'gemini-3.8-flash',
        'gemini-3-flash',
        'gemini-3-pro',
        'gemini-2.5-pro',
        'gemini-2.5-flash',
        'gemini-2.5-flash-lite',
        'gemini-2.0-flash',
        'gemini-2.0-flash-lite',
        'gemini-1.5-flash',
        'gemini-1.5-pro',
      ],
      systemText: systemText,
      parts: [
        {'text': text},
      ],
    );
    if (geminiData != null && geminiData['_error'] == null) return geminiData;

    Map<String, dynamic>? groqData;
    try {
      groqData = await callGroq(text: text, systemText: systemText).timeout(const Duration(seconds: 25));
    } catch (_) {
      groqData = {'_error': 'TIMEOUT'};
    }
    if (groqData != null && groqData['_error'] == null) return groqData;

    Map<String, dynamic>? openRouterData;
    try {
      openRouterData = await callOpenRouter(text: text, systemText: systemText).timeout(const Duration(seconds: 25));
    } catch (_) {
      openRouterData = {'_error': 'TIMEOUT'};
    }
    if (openRouterData != null && openRouterData['_error'] == null) return openRouterData;

    return openRouterData ?? groqData ?? geminiData;
  }

  String readText(Map<String, dynamic> data) {
    final candidates = data['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return '';

    final content = candidates.first['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null) return '';

    return parts
        .map((part) => part['text']?.toString() ?? '')
        .join()
        .trim();
  }

  Uint8List? readImage(Map<String, dynamic> data) {
    final candidates = data['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;

    final content = candidates.first['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null) return null;

    for (final part in parts) {
      final inlineData = part['inlineData'] as Map<String, dynamic>?;
      final base64Data = inlineData?['data']?.toString();
      if (base64Data != null && base64Data.isNotEmpty) {
        return base64Decode(base64Data);
      }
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

    if (imageToSend != null) {
      userImageBytes = await imageToSend.readAsBytes();
    }

    setState(() {
      messages.add(ChatMessage(text, true, userImageBytes));
      selectedImage = null;
      isLoading = true;
    });
    scrollToBottom();

    if (mode == HsisaMode.chat) {
      final data = await callChatWithFallback(
        text: text,
        systemText:
            'أنت Hsisa، مساعد ذكي ودود. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بالدارجة، وإلا هضر بلغة أخرى جاوب بنفس لغته. كن واضحاً ومختصراً ومفيداً. جاوب في جوج سطور على الأكثر إلا طلب منك تفصيل.',
      );

      if (!mounted) return;

      setState(() {
        messages.add(
          ChatMessage(
            data == null
                ? 'المفتاح خاوي، ما وصلش للتطبيق.'
                : (data['_error'] != null
                      ? 'السيرفر عامر دابا، عاود من بعد شوية.'
                      : readText(data)),
            false,
          ),
        );
        isLoading = false;
      });
    } else {
      final parts = <Map<String, dynamic>>[
        {'text': text},
      ];

      if (userImageBytes != null) {
        parts.add({
          'inlineData': {
            'mimeType': 'image/jpeg',
            'data': base64Encode(userImageBytes),
          },
        });
      }

      final data = await callGeminiWithFallback(
        models: const [
          'gemini-3-pro-image',
          'gemini-2.5-flash-image',
        ],
        isImage: true,
        parts: parts,
      );

      if (!mounted) return;

      final imageBytes = data == null ? null : readImage(data);
      final answerText = data == null
          ? 'المفتاح خاوي، ما وصلش للتطبيق.'
          : (data['_error'] != null
                ? 'السيرفر عامر دابا، عاود من بعد شوية.'
                : (readText(data).isEmpty
                      ? 'ها هي التصويرة اللي صاوبت ليك.'
                      : readText(data)));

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
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF7C3AED) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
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
        actions: [
          IconButton(
            icon: const Icon(Icons.terminal, color: Color(0xFF00FF41)),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const GhostPage()),
              );
            },
          ),
        ],
        title: const Row(
          children: [
            CircleAvatar(
              backgroundColor: Color(0xFF8B5CF6),
              child: Icon(Icons.auto_awesome, color: Colors.white),
            ),
            SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hsisa',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                Text(
                  'هضرة • تصاور • تعديل',
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  modeButton('هضرة', HsisaMode.chat, Icons.chat),
                  modeButton('صاوب تصويرة', HsisaMode.image, Icons.image),
                  modeButton('بدل تصويرة', HsisaMode.edit, Icons.edit),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: messages.length + (isLoading ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == messages.length) {
                  return const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 10),
                          Text('Hsisa كيفكر...'),
                        ],
                      ),
                    ),
                  );
                }

                final message = messages[index];

                return Align(
                  alignment: message.isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.85,
                    ),
                    decoration: BoxDecoration(
                      color: message.isUser
                          ? const Color(0xFF7C3AED)
                          : const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (message.imageBytes != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.memory(message.imageBytes!),
                          ),
                        if (message.imageBytes != null)
                          const SizedBox(height: 8),
                        SelectableText(
                          message.text,
                          style: const TextStyle(fontSize: 16, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (selectedImage != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 12),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(selectedImage!.path),
                      width: 55,
                      height: 55,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('التصويرة واجدة. كتب شنو بغيتي نبدل فيها.'),
                  ),
                  IconButton(
                    onPressed: () => setState(() => selectedImage = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  IconButton.filled(
                    onPressed: pickImage,
                    icon: const Icon(Icons.add_photo_alternate),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF1E1E2E),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.all(12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => sendMessage(),
                      decoration: InputDecoration(
                        hintText: modeHint,
                        filled: true,
                        fillColor: const Color(0xFF1E1E2E),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: isLoading ? null : sendMessage,
                    icon: const Icon(Icons.send),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF8B5CF6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.all(14),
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
}

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});

  @override
  State<GhostPage> createState() => _GhostPageState();
}

class _GhostPageState extends State<GhostPage> {
  final TextEditingController cmd = TextEditingController();
  final ScrollController scroll = ScrollController();
  final List<String> lines = [
    'GHOST-UI v1.0',
    'Type "help" to see commands',
    '',
  ];

  @override
  void dispose() {
    cmd.dispose();
    scroll.dispose();
    super.dispose();
  }

  void add(String text) {
    setState(() => lines.add(text));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> run() async {
    var text = cmd.text.trim().toLowerCase();
    if (text.startsWith('/')) text = text.substring(1);
    if (text.isEmpty) return;
    cmd.clear();
    add('ghost@hsisa:~\$ $text');

    if (text == 'help') {
      add('help - apps - clear');
      add('Or type any app name: instagram, whatsapp, anime slayer');
      return;
    }
    if (text == 'clear') {
      setState(() => lines.clear());
      return;
    }

    final apps = await InstalledApps.getInstalledApps();

    if (text == 'apps') {
      for (final app in apps) {
        add(app.name);
      }
      return;
    }

    final aliases = {'ig': 'instagram', 'wa': 'whatsapp'};
    final search = aliases[text] ?? text;
    final found = apps.where(
      (app) => app.name.toLowerCase().contains(search),
    );

    if (found.isEmpty) {
      add('App not found: $text');
      return;
    }

    add('Opening ${found.first.name}...');
    await InstalledApps.startApp(found.first.packageName);
  }

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF00FF41);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: green),
        title: const Text(
          'GHOST-UI',
          style: TextStyle(color: green, fontFamily: 'monospace'),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(12),
              itemCount: lines.length,
              itemBuilder: (_, i) => Text(
                lines[i],
                style: const TextStyle(
                  color: green,
                  fontFamily: 'monospace',
                  fontSize: 15,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Text(
                    'ghost@hsisa:~\$ ',
                    style: TextStyle(color: green, fontFamily: 'monospace'),
                  ),
                  Expanded(
                    child: TextField(
                      controller: cmd,
                      autofocus: true,
                      style: const TextStyle(
                        color: green,
                        fontFamily: 'monospace',
                      ),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => run(),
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
}
