import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'ghost.dart';
import 'chat.dart';

bool sessionUnlocked = false;
bool ghostArmed = false;

Future<String?> aiText(String prompt, {String system = ''}) async {
  const key = String.fromEnvironment('GEMINI_API_KEY');
  if (key.isEmpty) return null;
  try {
    final res = await http.post(
      Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=$key'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'contents': [{'parts': [{'text': '$system\n\n$prompt'}]}]}),
    );
    if (res.statusCode != 200) return null;
    final j = jsonDecode(res.body);
    return j['candidates'][0]['content']['parts'][0]['text'] as String?;
  } catch (_) {
    return null;
  }
}

void main() {
  runApp(const HsisaApp());
}

class HsisaApp extends StatelessWidget {
  const HsisaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: sessionUnlocked ? const GhostPage() : const ChatPage(),
    );
  }
}
