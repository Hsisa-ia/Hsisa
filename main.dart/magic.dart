import 'package:flutter/material.dart';

class MagicPage extends StatelessWidget {
  const MagicPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('MAGIC // VIDEO COD',
            style: TextStyle(color: Colors.white)),
      ),
      body: const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.auto_awesome, color: Colors.purple, size: 64),
            SizedBox(height: 16),
            Text('VIDEO COD jay hna',
                style: TextStyle(color: Colors.white, fontSize: 18)),
            SizedBox(height: 8),
            Text('7t lvideo dyalk, w Hsisa ghadi y9adha',
                style: TextStyle(color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
