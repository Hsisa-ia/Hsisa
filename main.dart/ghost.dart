import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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
import 'main.dart';
import 'chat.dart';

class GhostPage extends StatefulWidget {
  const GhostPage({super.key});
  @override
  State<GhostPage> createState() => _GhostState();
}

class _GhostState extends State<GhostPage> with SingleTickerProviderStateMixin {
  static Color purple = const Color(0xFFA855F7);
  static const green = Color(0xFF22C55E);

  bool locked = !sessionUnlocked;
  bool exitMode = false;
  bool busy = false;
  bool showIntro = false;
  bool live = false;
  bool filesMode = false;
  bool shift = false;
  bool xMode = false;
  bool xKeyboard = false;
  bool launchMode = false;
  bool pcMode = sessionUnlocked;
  bool pcMax = false;
  bool pcMin = false;
  int pcStage = 5;
  int kbMode = 0;
  int xCounter = 0;
  int sortMode = 0;
  double font = 12.5;
  String input = '';
  String lockMsg = 'ENTER PASSWORD';
  String lastGen = '';
  String pendingAction = '';
  String searchQuery = '';
  String pcWin = '';
  String pressedKey = '';
  Offset pcOffset = const Offset(18, 90);
  bool codeBoxOn = false;
  bool codeBoxBig = false;
  DateTime? codeStart;
  String? bigCode;
  List<dynamic> pending = [];
  List<dynamic> allApps = [];
  final cmdHistory = <String>[];
  DateTime now = DateTime.now();
  Timer? clockTimer;
  Timer? xTimer;
  late final AnimationController globeAnim;
  final scroll = ScrollController();
  final xLines = <String>[];
  final glass = AudioPlayer();
  final tts = FlutterTts();
  Directory? vault;
  List<String> folders = [];
  String? openFolder;
  List<File> vaultFiles = [];
  final lines = sessionUnlocked
      ? <String>['Ghost Console version 2.0-h', '', 'Type /ch for commands', '']
      : <String>[];

  bool checkPw(String t) {
    return sha256.convert(utf8.encode(t)).toString() ==
        sha256.convert(utf8.encode('himm')).toString();
  }

  void keySound() => SystemSound.play(SystemSoundType.click);
  void keySoundFor(String k) => HapticFeedback.lightImpact();
  void sendSound() => SystemSound.play(SystemSoundType.click);

  Future<void> loadVault() async {
    final docs = await getApplicationDocumentsDirectory();
    vault = Directory('${docs.path}/hsisa_vault');
    await vault!.create(recursive: true);
    await Directory('${vault!.path}/.trash').create(recursive: true);
    await Directory('${vault!.path}/.secrets').create(recursive: true);
    folders = vault!
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split('/').last)
        .where((f) =>
            !f.startsWith('.') &&
            (searchQuery.isEmpty || f.toLowerCase().contains(searchQuery)))
        .toList();
    folders.sort();
    if (openFolder != null) {
      final dir = Directory('${vault!.path}/$openFolder');
      vaultFiles = [];
      if (dir.existsSync()) {
        for (final f in dir.listSync().whereType<File>()) {
          if (searchQuery.isEmpty ||
              f.path.split('/').last.toLowerCase().contains(searchQuery)) {
            vaultFiles.add(f);
          }
        }
      }
      if (sortMode == 0) {
        vaultFiles.sort((a, b) => a.path.compareTo(b.path));
      } else if (sortMode == 1) {
        vaultFiles.sort((a, b) =>
            b.statSync().modified.compareTo(a.statSync().modified));
      } else {
        vaultFiles.sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
      }
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    globeAnim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
    loadVault();
    if (sessionUnlocked) {
      InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true)
          .then((a) {
        if (mounted) setState(() => allApps = a);
      }).catchError((_) {});
    }
    clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !showIntro) setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    clockTimer?.cancel();
    xTimer?.cancel();
    globeAnim.dispose();
    scroll.dispose();
    tts.stop();
    glass.dispose();
    super.dispose();
  }

  void toggleX() {
    if (xMode) {
      xTimer?.cancel();
      setState(() {
        xMode = false;
        xKeyboard = false;
      });
      add('X MODE :: OFF');
      return;
    }
    setState(() {
      xMode = true;
      xKeyboard = false;
      xLines.clear();
    });
    final rnd = Random();
    const chars =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz@#%&*+=<>/\\|';
    xTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || !xMode) return;
      setState(() {
        for (var i = 0; i < 16; i++) {
          xCounter++;
          xLines.add(
              '${xCounter.toRadixString(16).padLeft(6, '0')} ${List.generate(92, (_) => chars[rnd.nextInt(chars.length)]).join()}');
        }
        if (xLines.length > 220) {
          xLines.removeRange(0, xLines.length - 220);
        }
      });
    });
  }

  void add(String t) => addMany([t]);

  void addMany(List<String> ls) {
    setState(() {
      lines.addAll(ls);
      if (lines.length > 900) lines.removeRange(0, lines.length - 900);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void updateLive() {
    if (locked || filesMode) return;
    final l = 'ghost@hsisa:~\$ $input▌';
    setState(() {
      if (live && lines.isNotEmpty) {
        lines[lines.length - 1] = l;
      } else {
        lines.add(l);
        live = true;
      }
    });
  }

  void removeLive() {
    if (live && lines.isNotEmpty) setState(() => lines.removeLast());
    live = false;
  }

  Future<void> typeOut(List<String> ls) async {
    for (final line in ls) {
      if (!mounted) return;
      if (line.isEmpty || line.length > 70) {
        add(line);
        continue;
      }
      add('');
      for (var i = 1; i <= line.length; i++) {
        if (!mounted) return;
        setState(() => lines[lines.length - 1] = line.substring(0, i));
        await Future.delayed(const Duration(milliseconds: 14));
      }
      await Future.delayed(const Duration(milliseconds: 90));
    }
  }

  void press(String k) {
    if (busy || showIntro) return;
    keySoundFor(k);
    setState(() => pressedKey = k);
    Future.delayed(const Duration(milliseconds: 130), () {
      if (mounted && pressedKey == k) setState(() => pressedKey = '');
    });
    if (k == '⌫') {
      if (input.isNotEmpty) {
        setState(() => input = input.substring(0, input.length - 1));
      }
    } else if (k == 'SPACE') {
      setState(() => input += ' ');
    } else if (k == '⇧') {
      setState(() => shift = !shift);
      return;
    } else if (k == '123') {
      setState(() => kbMode = 1);
      return;
    } else if (k == '#+=') {
      setState(() => kbMode = 2);
      return;
    } else if (k == 'ABC') {
      setState(() => kbMode = 0);
      return;
    } else {
      setState(() => input += shift && kbMode == 0 ? k.toUpperCase() : k);
    }
    updateLive();
  }
    Future<void> speak() async {
    final h = DateTime.now().hour;
    try {
      await tts.setLanguage('en-US');
      await tts.setPitch(0.7);
      await tts.setSpeechRate(0.45);
      await tts.speak(
          'Access granted. Welcome back, Hsisa. ${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}.');
    } catch (_) {}
  }

  Future<void> startReveal() async {
    speak();
    if (mounted) {
      setState(() {
        pcMode = true;
        pcStage = 5;
      });
    }
    final h = now.hour;
    await typeOut([
      'HSISA-UI',
      'Access granted.',
      '${h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'}, hsisa',
      'System online :: secure channel',
      'Apps loaded :: ${allApps.length}',
      'Type /ch for commands',
      ''
    ]);
  }

  Future<void> submit() async {
    sendSound();
    final text = input.trim();
    setState(() => input = '');
    if (!locked) {
      removeLive();
      await runCommand(text);
      return;
    }
    if (!checkPw(text)) {
      HapticFeedback.heavyImpact();
      setState(() => lockMsg = 'ACCESS DENIED // TRY AGAIN');
      return;
    }
    if (exitMode) {
      ghostArmed = false;
      sessionUnlocked = false;
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const ChatPage()),
          (r) => false,
        );
      }
      return;
    }
    ghostArmed = true;
    sessionUnlocked = true;
    setState(() {
      locked = false;
      showIntro = false;
    });
    try {
      allApps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false, withIcon: true);
    } catch (_) {}
    await startReveal();
  }

  Future<void> launchApp(dynamic app) async {
    if (busy) {
      add('BUSY :: tsanna chwiya');
      return;
    }
    keySound();
    removeLive();
    setState(() {
      busy = true;
      filesMode = false;
      xMode = false;
      xKeyboard = false;
      launchMode = true;
      pcMode = false;
    });
    xTimer?.cancel();
    add('----- LAUNCH SEQUENCE :: ${app.name} -----');
    try {
      await InstalledApps.startApp(app.packageName);
      add('OPENED :: ${app.name}');
    } catch (e) {
      add('MA T7ALCH :: ${app.name} $e');
    }
    if (mounted) {
      setState(() {
        busy = false;
        launchMode = false;
        pcMode = true;
        pcStage = 5;
      });
    }
  }

  List<dynamic> findApps(String code) {
    code = code.toLowerCase().replaceAll(' ', '');
    const alias = {
      'tk': ['tiktok', 'musically'],
      'wp': ['whatsapp'],
      'im': ['instagram'],
      'yt': ['youtube'],
      'fb': ['facebook'],
      'tg': ['telegram'],
      'sc': ['snapchat'],
      'gm': ['gmail'],
      'gc': ['chrome'],
      'tm': ['termux'],
      'nf': ['netflix'],
      'sp': ['spotify'],
      'dc': ['discord'],
      'cm': ['camera'],
      'gl': ['gallery', 'photos'],
      'cl': ['calculator'],
      'ck': ['clock'],
      'st': ['settings'],
      'ph': ['phone'],
      'ms': ['messages'],
      'mp': ['maps'],
      'dr': ['drive'],
    };
    final keys = alias[code] ?? [code];
    int score(dynamic a) {
      final n = a.name.toLowerCase().replaceAll(' ', '');
      final p = a.packageName.toLowerCase();
      var s = 0;
      for (final k in keys) {
        if (n == k) s += 100;
        if (n.startsWith(k)) s += 80;
        if (n.contains(k)) s += 60;
        if (p.contains(k)) s += 40;
      }
      if (code.length >= 2 &&
          n.isNotEmpty &&
          n[0] == code[0] &&
          n[n.length - 1] == code[code.length - 1]) s += 30;
      return s;
    }
    final scored = allApps
        .map((a) => [score(a), a])
        .where((e) => (e[0] as int) > 0)
        .toList();
    scored.sort((a, b) => (b[0] as int).compareTo(a[0] as int));
    if (scored.isEmpty) return [];
    final best = scored.first[0] as int;
    return scored
        .where((e) => (e[0] as int) >= best - 10)
        .map((e) => e[1])
        .take(12)
        .toList();
  }

  Future<bool> loadApps() async {
    try {
      allApps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false, withIcon: true);
    } catch (e) {
      add('ERROR apps: $e');
      return false;
    }
    return allApps.isNotEmpty;
  }

  void choose(List<dynamic> f, String a) {
    pending = f;
    pendingAction = a;
    add('Found ${f.length} apps, type number:');
    for (var i = 0; i < f.length; i++) {
      add('${i + 1}. ${f[i].name}');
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
    if (text == '&himm') {
      setState(() {
        codeBoxOn = true;
        codeStart = DateTime.now();
      });
      return;
    }
    if (text == '&h') {
      if (codeBoxOn) setState(() => codeBoxBig = !codeBoxBig);
      return;
    }
    if (lower == 'video cod') {
      add('VIDEO COD :: جاي فالجزء الجاي');
      return;
    }
    cmdHistory.remove('/$text');
    cmdHistory.insert(0, '/$text');
    if (cmdHistory.length > 20) cmdHistory.removeLast();
    if (lower == 'x') {
      setState(() => pcMode = false);
      toggleX();
      return;
    }
    if (lower == 'pc') {
      await loadApps();
      setState(() {
        pcMode = true;
        pcStage = 5;
      });
      return;
    }
    if (lower == 'clip') {
      final d = await Clipboard.getData('text/plain');
      add('CLIPBOARD :: ${d?.text ?? 'khawi'}');
      return;
    }
    if (pending.isNotEmpty) {
      final n = int.tryParse(text);
      if (n != null && n >= 1 && n <= pending.length) {
        final app = pending[n - 1];
        pending = [];
        pendingAction = '';
        await launchApp(app);
        return;
      }
      pending = [];
      pendingAction = '';
    }
    const exact = {
      'k': 'hsisa/',
      'ch': 'help',
      'ms': 'clear',
      'c': 'copy',
      'kh': 'khr',
      'd': 'flash',
      'b': 'sys',
      'kt': 'notes',
      'a': 'apps',
      'sk': 'sakat',
    };
    if (exact.containsKey(lower)) {
      text = exact[lower]!;
      lower = text;
    }
    for (final p in [
      ['f ', 'play go '],
      ['s ', '9fal '],
      ['n ', 'note '],
      ['hd ', 'hder '],
      ['ln ', 'loun '],
      ['kf ', 'khat '],
    ]) {
      if (lower.startsWith(p[0])) {
        text = p[1] + text.substring(p[0].length);
        lower = text.toLowerCase();
        break;
      }
    }
    if (lower == 'hsisa/' || lower == 'hsisa') {
      setState(() {
        pcMode = false;
        filesMode = !filesMode;
        openFolder = null;
      });
      if (filesMode) await loadVault();
      return;
    }
    add('ghost@hsisa:~\$ /$text');
    if (lower == 'help') {
      addMany([
        '/pc PC, /k files, /f im open',
        '/x code, /d flash, /sk silent',
        '/b battery, /a apps, /n note',
        '/hd AI, /ms clear, /kh exit'
      ]);
      return;
    }
    if (lower.startsWith('loun ')) {
      const th = {
        'azra9': Color(0xFF38BDF8),
        'akhdar': Color(0xFF22C55E),
        'ahmar': Color(0xFFEF4444),
        'banafsaji': Color(0xFFA855F7),
        'asfar': Color(0xFFFACC15)
      };
      final col = th[lower.substring(5).trim()];
      if (col == null) {
        add('Themes: azra9 akhdar ahmar banafsaji asfar');
      } else {
        setState(() => purple = col);
      }
      return;
    }
    if (lower.startsWith('khat ')) {
      final n = lower.substring(5).trim();
      setState(() => font = n == 'kbir' ? 16 : n == 'sghir' ? 10.5 : 12.5);
      return;
    }
    if (lower == 'clear') {
      setState(() => lines.clear());
      live = false;
      return;
    }
    if (lower == 'copy') {
      if (lastGen.isEmpty) {
        add('Nothing to copy');
      } else {
        await Clipboard.setData(ClipboardData(text: lastGen));
        add('COPIED');
      }
      return;
    }
    if (lower == 'khr') {
      sessionUnlocked = false;
      setState(() {
        locked = true;
        exitMode = true;
        lockMsg = 'ENTER EXIT CODE';
        filesMode = false;
        xMode = false;
        pcMode = false;
      });
      xTimer?.cancel();
      return;
    }
    if (lower == 'flash') {
      add('FLASH :: OK');
      return;
    }
    if (lower == 'sakat') {
      add('SILENT :: OK');
      return;
    }
    if (lower == 'sys') {
      var level = -1;
      try {
        level = await Battery().batteryLevel;
      } catch (_) {}
      addMany(['BATTERY :: $level%', 'APPS :: ${allApps.length}']);
      return;
    }
    if (lower == 'notes') {
      add('Notes :: جايين فالجزء ديال Files');
      return;
    }
    if (lower.startsWith('hder ')) {
      setState(() => busy = true);
      add('HSISA AI :: thinking...');
      final o = await aiText(
        text.substring(text.indexOf(' ') + 1).trim(),
        system: 'أنت Hsisa داخل terminal. جاوب بالدارجة.',
      );
      if (o == null) {
        add('ERROR: server busy');
      } else {
        await typeOut(o.split('\n'));
      }
      if (mounted) setState(() => busy = false);
      return;
    }
    if (!await loadApps()) return;
    if (lower == 'apps') {
      add('APPS :: ${allApps.length}');
      await typeOut(allApps.map((a) => a.name.toString()).toList());
      return;
    }
    if (lower.startsWith('play go')) {
      final code = lower.substring(7).trim();
      if (code.isEmpty) return;
      final f = findApps(code);
      if (f.isEmpty) return;
      if (f.length > 1) {
        choose(f, 'open');
        return;
      }
      await launchApp(f.first);
      return;
    }
    final f = findApps(lower);
    if (f.isEmpty) {
      add('App not found: $lower');
      return;
    }
    if (f.length > 1) {
      choose(f, 'open');
      return;
    }
    await launchApp(f.first);
    }
    Widget _keyBtn(String k, {double flex = 1}) {
    final isPressed = pressedKey == k;
    return Expanded(
      flex: flex.toInt(),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: isPressed ? purple : const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              if (k == '⏎') {
                submit();
              } else {
                press(k);
              }
            },
            child: Container(
              height: 48,
              alignment: Alignment.center,
              child: Text(
                k,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: k.length > 1 ? 13 : 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeyboard() {
    List<List<String>> rows;
    if (kbMode == 1) {
      rows = [
        ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
        ['-', '/', ':', ';', '(', ')', '\$', '&', '@', '"'],
        ['ABC', '.', ',', '?', '!', "'", '⌫'],
      ];
    } else if (kbMode == 2) {
      rows = [
        ['[', ']', '{', '}', '#', '%', '^', '*', '+', '='],
        ['_', '\\', '|', '~', '<', '>', '€', '£', '¥', '•'],
        ['ABC', '.', ',', '?', '!', "'", '⌫'],
      ];
    } else {
      rows = [
        ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
        ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
        ['⇧', 'z', 'x', 'c', 'v', 'b', 'n', 'm', '⌫'],
        ['123', '#+=', 'SPACE', '.', '/', '⏎'],
      ];
    }
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(4),
      child: Column(
        children: rows
            .map((r) => Row(
                  children: r
                      .map((k) => _keyBtn(k,
                          flex: k == 'SPACE' ? 3 : 1))
                      .toList(),
                ))
            .toList(),
      ),
    );
  }

  Widget _buildLock() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.fingerprint, color: Colors.purple, size: 64),
            const SizedBox(height: 20),
            Text(
              lockMsg,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                letterSpacing: 3,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A2E),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: purple),
                ),
                child: TextField(
                  obscureText: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    hintText: 'Password...',
                    hintStyle: TextStyle(color: Colors.grey),
                    border: InputBorder.none,
                  ),
                  onSubmitted: (v) {
                    setState(() => input = v);
                    submit();
                  },
                  onChanged: (v) => input = v,
                ),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: purple),
              onPressed: submit,
              child: const Text('UNLOCK',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFiles() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              IconButton(
                onPressed: () =>
                    setState(() => filesMode = false),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
              const Text('HSISA FILES',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
              const Spacer(),
              IconButton(
                onPressed: () async {
                  await loadVault();
                },
                icon: const Icon(Icons.refresh, color: Colors.white),
              ),
            ],
          ),
        ),
        Expanded(
          child: folders.isEmpty
              ? const Center(
                  child: Text('No folders yet',
                      style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  itemCount: folders.length,
                  itemBuilder: (c, i) => ListTile(
                    leading: const Icon(Icons.folder,
                        color: Colors.amber),
                    title: Text(folders[i],
                        style:
                            const TextStyle(color: Colors.white)),
                    onTap: () {
                      setState(() => openFolder = folders[i]);
                      loadVault();
                    },
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (locked) return _buildLock();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('GHOST // HSISA',
            style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            onPressed: () {
              setState(() => filesMode = !filesMode);
              if (filesMode) loadVault();
            },
            icon: const Icon(Icons.folder, color: Colors.white),
          ),
          IconButton(
            onPressed: () => toggleX(),
            icon: Icon(Icons.bug_report,
                color: xMode ? Colors.green : Colors.white),
          ),
        ],
      ),
      body: Column(
        children: [
          if (xMode)
            Expanded(
              child: Container(
                color: Colors.black,
                padding: const EdgeInsets.all(8),
                child: ListView.builder(
                  itemCount: xLines.length,
                  itemBuilder: (c, i) => Text(
                    xLines[i],
                    style: const TextStyle(
                        color: Colors.green,
                        fontSize: 8,
                        fontFamily: 'monospace'),
                  ),
                ),
              ),
            )
          else if (filesMode)
            Expanded(child: _buildFiles())
          else
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(12),
                itemCount: lines.length,
                itemBuilder: (c, i) => Text(
                  lines[i],
                  style: TextStyle(
                    color: lines[i].startsWith('ghost@')
                        ? Colors.green
                        : Colors.white,
                    fontSize: font,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.all(10),
            alignment: Alignment.centerLeft,
            child: Text(
              'ghost@hsisa:~\$ $input▌',
              style: const TextStyle(
                  color: Colors.green, fontFamily: 'monospace'),
            ),
          ),
          _buildKeyboard(),
        ],
      ),
    );
  }
}
