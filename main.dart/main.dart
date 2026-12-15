import 'package:flutter/material.dart';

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
        scaffoldBackgroundColor: const Color(0xFF0B0620),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF8B5CF6),
          secondary: Color(0xFF38BDF8),
        ),
      ),
      home: const ChatPage(),
    );
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController controller = TextEditingController();
  final List<Map<String, String>> messages = [
    {
      'from': 'hsisa',
      'text': 'سلام، أنا حسيسة. سولني على أي حاجة وبغيت نعاونك.'
    },
  ];

  String answer(String question) {
    final q = question.toLowerCase();

    if (q.contains('سلام') || q.contains('salam')) {
      return 'وعليكم السلام، مرحبا بيك. شنو بغيتي نعاونك فيه اليوم؟';
    }
    if (q.contains('شكون') || q.contains('chkoun')) {
      return 'أنا حسيسة، مساعدة ذكية كتفهم الدارجة وكتجاوب على الأسئلة.';
    }
    if (q.contains('شكرا') || q.contains('choukran')) {
      return 'مرحبا بيك في أي وقت.';
    }

    return 'فهمت سؤالك: "$question". هادي غير النسخة الأولى، وقريب غادي نربطوني بالذكاء الاصطناعي باش نجاوب على كلشي.';
  }

  void send() {
    final text = controller.text.trim();
    if (text.isEmpty) return;

    setState(() {
      messages.add({'from': 'user', 'text': text});
      messages.add({'from': 'hsisa', 'text': answer(text)});
      controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hsisa'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
      ),
      body: Column(
        children: [
          const SizedBox(height: 16),
          Container(
            width: 110,
            height: 110,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [Color(0xFF8B5CF6), Color(0xFF38BDF8)],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF8B5CF6).withOpacity(0.6),
                  blurRadius: 35,
                ),
              ],
            ),
            child: const Icon(Icons.graphic_eq, size: 58),
          ),
          const SizedBox(height: 12),
          const Text(
            'حسيسة كتسمع ليك',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final message = messages[index];
                final isUser = message['from'] == 'user';

                return Align(
                  alignment:
                      isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    constraints: const BoxConstraints(maxWidth: 300),
                    decoration: BoxDecoration(
                      color: isUser
                          ? const Color(0xFF7C3AED)
                          : const Color(0xFF1E1B4B),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      message['text']!,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    decoration: InputDecoration(
                      hintText: 'كتب سؤالك هنا...',
                      filled: true,
                      fillColor: const Color(0xFF1E1B4B),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (_) => send(),
                  ),
                ),
                const SizedBox(width: 8),
                FloatingActionButton(
                  onPressed: send,
                  child: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
