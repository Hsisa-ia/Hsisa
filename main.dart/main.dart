import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');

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

class ChatMessage {
  final String text;
  final bool isUser;

  const ChatMessage(this.text, this.isUser);
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController controller = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final List<ChatMessage> messages = [
    const ChatMessage(
      'سلام! أنا Hsisa، المساعد الذكي ديالك. سولني على أي حاجة.',
      false,
    ),
  ];
  bool isLoading = false;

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

  Future<String> askGemini(String question) async {
    if (geminiApiKey.isEmpty) {
      return 'المفتاح ما وصلش للتطبيق. خاصنا نتأكدو من إعدادات GitHub.';
    }

    final client = HttpClient();

    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );

      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set('x-goog-api-key', geminiApiKey);

      final body = jsonEncode({
        'systemInstruction': {
          'parts': [
            {
              'text':
                  'أنت Hsisa، مساعد ذكي ودود. جاوب بالدارجة المغربية إلا هضر معاك المستخدم بلغة أخرى، فجاوب بنفس لغته. كن واضحاً ومختصراً ومفيداً.',
            },
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': question},
            ],
          },
        ],
      });

      request.write(body);
      final response = await request.close();
      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        return 'وقع مشكل في الاتصال بالذكاء الاصطناعي. رمز الخطأ: ${response.statusCode}';
      }

      final data = jsonDecode(responseText) as Map<String, dynamic>;
      final candidates = data['candidates'] as List<dynamic>?;

      if (candidates == null || candidates.isEmpty) {
        return 'ما وصلني حتى جواب. عاود المحاولة.';
      }

      final content = candidates.first['content'] as Map<String, dynamic>?;
      final parts = content?['parts'] as List<dynamic>?;

      if (parts == null || parts.isEmpty) {
        return 'وصل جواب خاوي. عاود المحاولة.';
      }

      return parts
          .map((part) => part['text']?.toString() ?? '')
          .join()
          .trim();
    } catch (_) {
      return 'ما قدرتش نتصل بالإنترنت. تأكد من الاتصال وعاود المحاولة.';
    } finally {
      client.close();
    }
  }

  Future<void> sendMessage() async {
    final text = controller.text.trim();
    if (text.isEmpty || isLoading) return;

    controller.clear();

    setState(() {
      messages.add(ChatMessage(text, true));
      isLoading = true;
    });
    scrollToBottom();

    final answer = await askGemini(text);

    if (!mounted) return;

    setState(() {
      messages.add(ChatMessage(answer, false));
      isLoading = false;
    });
    scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF141422),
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
                  'مساعدك الذكي',
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: scrollController,
              padding: const EdgeInsets.all(16),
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.82,
                    ),
                    decoration: BoxDecoration(
                      color: message.isUser
                          ? const Color(0xFF7C3AED)
                          : const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: SelectableText(
                      message.text,
                      style: const TextStyle(fontSize: 16, height: 1.5),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => sendMessage(),
                      decoration: InputDecoration(
                        hintText: 'كتب رسالتك هنا...',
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
