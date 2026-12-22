import 'package:flutter/material.dart';
import 'ghost.dart';
import 'main.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatState();
}

class _ChatState extends State<ChatPage> {
  final ctrl = TextEditingController();
  final msgs = <Map<String, String>>[
    {'role': 'ai', 'text': 'Salam, ana Hsisa 👻\nKtab /ghost bach tdkhol l Ghost Console'},
  ];
  bool busy = false;

  Future<void> send() async {
    final t = ctrl.text.trim();
    if (t.isEmpty || busy) return;
    ctrl.clear();
    setState(() {
      msgs.add({'role': 'me', 'text': t});
      busy = true;
    });
    if (t == '/ghost' || t == '/g' || t.toLowerCase() == 'ghost') {
      if (mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage()));
      }
      setState(() => busy = false);
      return;
    }
    final r = await aiText(t, system: 'Anti Hsisa, jwbi b Darija, 9sir w funny.');
    setState(() {
      msgs.add({'role': 'ai', 'text': r ?? 'Server busy, 3awd jreb'});
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('HSISA 👻', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            icon: const Icon(Icons.terminal, color: Colors.purple),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GhostPage())),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: msgs.length,
              itemBuilder: (c, i) {
                final m = msgs[i];
                final me = m['role'] == 'me';
                return Align(
                  alignment: me ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: me ? Colors.purple : const Color(0xFF1A1A2E),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(m['text']!, style: const TextStyle(color: Colors.white)),
                  ),
                );
              },
            ),
          ),
          if (busy) const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: ctrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Ktab... /ghost',
                      hintStyle: const TextStyle(color: Colors.grey),
                      filled: true,
                      fillColor: const Color(0xFF1A1A2E),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                    ),
                    onSubmitted: (_) => send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(onPressed: send, icon: const Icon(Icons.send, color: Colors.purple)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
