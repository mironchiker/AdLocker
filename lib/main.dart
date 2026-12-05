import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update.dart';

// ─── Палитра ────────────────────────────────────────────────
const Color kBg = Color(0xFF06020C);
const Color kSurface = Color(0xFF0F0619);
const Color kCard = Color(0xFF181029);
const Color kCardBorder = Color(0x1AFFFFFF);
const Color kPrimary = Color(0xFF9D4EDD);
const Color kAccent = Color(0xFFC77DFF);
const Color kGreen = Color(0xFF3DFFA0);
const Color kCyan = Color(0xFF38E8FF);
const Color kRed = Color(0xFFFF5C7A);
const Color kMuted = Color(0xFF7D7691);

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const AdLockerApp());
  }, (error, stack) {
    debugPrint('AdLocker Error: $error');
  });
}

class AdLockerApp extends StatelessWidget {
  const AdLockerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    );

    return MaterialApp(
      title: 'AdLocker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBg,
        primaryColor: kPrimary,
        dividerColor: Colors.white10,
        colorScheme: const ColorScheme.dark(
          primary: kPrimary,
          secondary: kAccent,
          surface: kSurface,
          error: kRed,
        ),
        cardColor: kCard,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: Colors.white,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: kSurface,
          hintStyle: const TextStyle(color: kMuted, fontSize: 13),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: base,
          enabledBorder: base,
          focusedBorder: base.copyWith(
            borderSide: const BorderSide(color: kPrimary, width: 1.2),
          ),
        ),
      ),
      home: const MainNavigationScreen(),
    );
  }
}

class DnsLogEntry {
  final String domain;
  final bool blocked;
  final DateTime time;

  const DnsLogEntry({
    required this.domain,
    required this.blocked,
    required this.time,
  });
}

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdate());
  }

  Future<void> _checkForUpdate() async {
    final info = await fetchUpdate();
    if (info != null && mounted) {
      showUpdateSheet(context, info);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          DashboardView(),
          WhitelistView(),
          SettingsView(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: kCardBorder)),
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          backgroundColor: kSurface,
          selectedItemColor: kAccent,
          unselectedItemColor: kMuted,
          selectedFontSize: 11,
          unselectedFontSize: 11,
          type: BottomNavigationBarType.fixed,
          elevation: 0,
          onTap: (index) => setState(() => _currentIndex = index),
          items: const [
            BottomNavigationBarItem(icon: Icon(Icons.shield_rounded), label: 'ЩИТ'),
            BottomNavigationBarItem(icon: Icon(Icons.playlist_add_check_rounded), label: 'БЕЛЫЙ СПИСОК'),
            BottomNavigationBarItem(icon: Icon(Icons.tune_rounded), label: 'НАСТРОЙКИ'),
          ],
        ),
      ),
    );
  }
}

class DashboardView extends StatefulWidget {
  const DashboardView({super.key});

  @override
  State<DashboardView> createState() => _DashboardViewState();
}

class _DashboardViewState extends State<DashboardView> with WidgetsBindingObserver {
  static const _platform = MethodChannel('com.adlocker.app/vpn');
  static const _eventChannel = EventChannel('com.adlocker.app/dns_stream');

  static const String _serverRulesUrl =
      'https://raw.githubusercontent.com/mironchiker/AdLocker/main/rules.txt';

  bool _isActive = false;
  bool _isLoading = false;
  int _blockedCount = 0;
  int _totalQueries = 0;
  int _rulesCount = 0;
  bool _isForeground = true;

  StreamSubscription? _dnsSubscription;
  final List<DnsLogEntry> _logs = [];
  String _searchFilter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSavedStateAndRules();
    _startNativeStreamListener();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _isForeground;
    _isForeground = (state == AppLifecycleState.resumed);

    if (!wasForeground && _isForeground && mounted) {
      setState(() {});
    }

    if (state == AppLifecycleState.paused) {
      _saveStateToDisk();
    }
  }

  @override
  void dispose() {
    _saveStateToDisk();
    _dnsSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadSavedStateAndRules() async {
    final prefs = await SharedPreferences.getInstance();

    final savedTotal = prefs.getInt('saved_total_queries') ?? 0;
    final savedBlocked = prefs.getInt('saved_blocked_count') ?? 0;
    final savedLogsJson = prefs.getStringList('saved_dns_logs') ?? [];

    final restoredLogs = <DnsLogEntry>[];
    for (final raw in savedLogsJson) {
      try {
        final Map<String, dynamic> data = jsonDecode(raw);
        restoredLogs.add(DnsLogEntry(
          domain: data['d'] ?? '',
          blocked: data['b'] == true,
          time: DateTime.fromMillisecondsSinceEpoch(data['t'] ?? 0),
        ));
      } catch (_) {}
    }

    final file = await _getRulesFile();
    int count = 0;
    if (await file.exists()) {
      try {
        count = await _countLinesInFile(file);
      } catch (_) {}
    }

    bool running = false;
    try {
      running = await _platform.invokeMethod('isVpnActive') ?? false;
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isActive = running;
        _rulesCount = count;
        _totalQueries = savedTotal;
        _blockedCount = savedBlocked;
        _logs.addAll(restoredLogs);
      });
    }
  }

  Future<void> _saveStateToDisk() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('saved_total_queries', _totalQueries);
    await prefs.setInt('saved_blocked_count', _blockedCount);

    final rawList = _logs.take(50).map((e) => jsonEncode({
      'd': e.domain,
      'b': e.blocked,
      't': e.time.millisecondsSinceEpoch,
    })).toList();

    await prefs.setStringList('saved_dns_logs', rawList);
  }

  void _startNativeStreamListener() {
    _dnsSubscription = _eventChannel.receiveBroadcastStream().listen((dynamic event) {
      if (event is Map) {
        final domain = event['domain']?.toString().trim() ?? '';
        final blocked = event['blocked'] == true;
        final timeMs = (event['time'] as int?) ?? DateTime.now().millisecondsSinceEpoch;

        if (domain.isNotEmpty) {
          final isDuplicate = _logs.isNotEmpty && _logs.first.domain == domain;

          if (!isDuplicate) {
            _totalQueries++;
            if (blocked) _blockedCount++;

            _logs.insert(
              0,
              DnsLogEntry(
                domain: domain,
                blocked: blocked,
                time: DateTime.fromMillisecondsSinceEpoch(timeMs),
              ),
            );
            if (_logs.length > 50) _logs.removeLast();

            if (_isForeground && mounted) {
              setState(() {});
            }
          }
        }
      }
    });
  }

  Future<File> _getRulesFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/adblock_hosts_rules.txt');
  }

  Future<int> _countLinesInFile(File file) async {
    int lines = 0;
    await file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((_) => lines++);
    return lines;
  }

  Future<void> _toggleProtection() async {
    if (_isLoading) return;

    if (_isActive) {
      try {
        await _platform.invokeMethod('stopVpn');
      } catch (_) {}

      setState(() {
        _isActive = false;
        _logs.clear();
        _blockedCount = 0;
        _totalQueries = 0;
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('saved_total_queries');
      await prefs.remove('saved_blocked_count');
      await prefs.remove('saved_dns_logs');

      _showToast('Защита выключена. Логи очищены');
      return;
    }

    setState(() => _isLoading = true);

    final file = await _getRulesFile();
    if (!await file.exists() || _rulesCount == 0) {
      _showToast('Загрузка базы правил...');
      await _syncRules(file);
    }

    try {
      final bool? started = await _platform.invokeMethod<bool>('startVpn');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isActive = started ?? false;
        });
      }
      if (_isActive) _showToast('Синхоул активен');
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        _showToast('Ошибка запуска: $e', isError: true);
      }
    }
  }

  Future<void> _syncRules(File file) async {
    bool success = false;

    try {
      final res = await http.get(Uri.parse(_serverRulesUrl)).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && res.body.trim().isNotEmpty) {
        await file.writeAsString(res.body);
        success = true;
      }
    } catch (_) {}

    if (!success) {
      try {
        final res = await http
            .get(Uri.parse('https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts'))
            .timeout(const Duration(seconds: 15));

        if (res.statusCode == 200 && res.body.isNotEmpty) {
          final lines = const LineSplitter().convert(res.body);
          final sink = file.openWrite();
          for (var l in lines) {
            l = l.trim().toLowerCase();
            if (l.isEmpty || l.startsWith('#')) continue;
            final commentIdx = l.indexOf('#');
            if (commentIdx != -1) l = l.substring(0, commentIdx).trim();

            if (l.startsWith('0.0.0.0 ') || l.startsWith('127.0.0.1 ')) {
              final parts = l.split(RegExp(r'\s+'));
              if (parts.length >= 2) {
                final d = parts[1].trim();
                if (d != '0.0.0.0' && d != 'localhost' && d.contains('.')) {
                  sink.writeln(d);
                }
              }
            }
          }
          await sink.close();
          success = true;
        }
      } catch (_) {}
    }

    if (!success && (!await file.exists() || (await file.length()) == 0)) {
      final sink = file.openWrite();
      final emergency = [
        'googleads.g.doubleclick.net',
        'pagead2.googlesyndication.com',
        'adservice.google.com',
        'an.yandex.ru',
        'mc.yandex.ru',
        'ads.admob.com',
        'applovin.com',
        'unityads.unity3d.com',
        'ads.tiktok.com',
        'adcolony.com',
      ];
      for (final e in emergency) {
        sink.writeln(e);
      }
      await sink.close();
    }

    if (await file.exists()) {
      final count = await _countLinesInFile(file);
      if (mounted) setState(() => _rulesCount = count);
    }
  }

  void _clearLogsOnly() async {
    setState(() {
      _logs.clear();
      _blockedCount = 0;
      _totalQueries = 0;
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('saved_total_queries');
    await prefs.remove('saved_blocked_count');
    await prefs.remove('saved_dns_logs');

    _showToast('Логи и счётчики очищены');
  }

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        backgroundColor: isError ? kRed : kPrimary,
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(14),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _logs
        .where((e) => e.domain.toLowerCase().contains(_searchFilter.toLowerCase()))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            _StatusDot(active: _isActive),
            const SizedBox(width: 10),
            const Text('ADLOCKER ENGINE'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Синхронизировать правила',
            icon: const Icon(Icons.cloud_download_rounded),
            onPressed: () async {
              _showToast('Обновление базы...');
              final file = await _getRulesFile();
              await _syncRules(file);
              _showToast('Правил в базе: $_rulesCount');
            },
          ),
          IconButton(
            tooltip: 'Очистить логи',
            icon: const Icon(Icons.delete_sweep_rounded),
            onPressed: _clearLogsOnly,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          const SizedBox(height: 6),
          _buildHero(),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _buildStatCard(Icons.block_rounded, 'БЛОК 0.0.0.0', '$_blockedCount', kRed),
                const SizedBox(width: 10),
                _buildStatCard(Icons.swap_vert_rounded, 'ВСЕГО DNS', '$_totalQueries', kCyan),
                const SizedBox(width: 10),
                _buildStatCard(Icons.rule_rounded, 'ПРАВИЛ', '$_rulesCount', kAccent),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (v) => setState(() => _searchFilter = v),
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                hintText: 'Поиск по доменам...',
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: kMuted),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      _logs.isEmpty
                          ? (_isActive ? 'Трафик фильтруется без задержек...' : 'Включите защиту')
                          : 'Ничего не найдено',
                      style: const TextStyle(color: kMuted, fontSize: 12),
                    ),
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, idx) {
                      final item = filtered[idx];
                      final accent = item.blocked ? kRed : kGreen;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: kCard,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: item.blocked ? kRed.withAlpha(60) : kCardBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: accent.withAlpha(28),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                item.blocked ? Icons.block_rounded : Icons.check_rounded,
                                size: 15,
                                color: accent,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                item.domain,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              item.blocked ? '0.0.0.0' : 'PASS',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    final color = _isActive ? kGreen : kMuted;
    final label = _isLoading
        ? 'ЗАГРУЗКА...'
        : (_isActive ? 'СИНХОУЛ 0.0.0.0 АКТИВЕН' : 'ЗАЩИТА ВЫКЛЮЧЕНА');

    return Column(
      children: [
        GestureDetector(
          onTap: _toggleProtection,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeOutCubic,
            width: 150,
            height: 150,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: _isActive ? [kPrimary.withAlpha(90), kCard] : [kCard, kSurface],
              ),
              border: Border.all(color: color.withAlpha(_isActive ? 200 : 80), width: 2),
              boxShadow: _isActive
                  ? [BoxShadow(color: kGreen.withAlpha(55), blurRadius: 32, spreadRadius: 2)]
                  : const <BoxShadow>[],
            ),
            child: Center(
              child: _isLoading
                  ? const SizedBox(
                      width: 44,
                      height: 44,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : Icon(
                      _isActive ? Icons.verified_user_rounded : Icons.shield_outlined,
                      size: 64,
                      color: color,
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: color.withAlpha(28),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard(IconData icon, String label, String value, Color accent) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withAlpha(45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: accent),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                fontSize: 9,
                letterSpacing: 0.6,
                color: kMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final bool active;

  const _StatusDot({required this.active});

  @override
  Widget build(BuildContext context) {
    final color = active ? kGreen : kMuted;
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: active ? [BoxShadow(color: kGreen.withAlpha(150), blurRadius: 8)] : null,
      ),
    );
  }
}

class WhitelistView extends StatefulWidget {
  const WhitelistView({super.key});

  @override
  State<WhitelistView> createState() => _WhitelistViewState();
}

class _WhitelistViewState extends State<WhitelistView> {
  final List<String> _items = [];
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<File> _getWlFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/whitelist.txt');
  }

  Future<void> _load() async {
    final f = await _getWlFile();
    if (await f.exists()) {
      final l = await f.readAsLines();
      if (mounted) setState(() => _items.addAll(l));
    }
  }

  Future<void> _add(String domain) async {
    final clean = domain.trim().toLowerCase();
    if (clean.isEmpty || _items.contains(clean)) return;
    setState(() => _items.add(clean));
    final f = await _getWlFile();
    await f.writeAsString(_items.join('\n'));
    _controller.clear();
  }

  Future<void> _remove(String domain) async {
    setState(() => _items.remove(domain));
    final f = await _getWlFile();
    await f.writeAsString(_items.join('\n'));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('БЕЛЫЙ СПИСОК')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    style: const TextStyle(fontSize: 13),
                    onSubmitted: _add,
                    decoration: const InputDecoration(hintText: 'Разрешить домен...'),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [kPrimary, kAccent]),
                    boxShadow: [BoxShadow(color: Color(0x559D4EDD), blurRadius: 14)],
                  ),
                  child: IconButton(
                    icon: const Icon(Icons.add_rounded, color: Colors.white),
                    onPressed: () => _add(_controller.text),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(Icons.playlist_add_rounded, size: 44, color: kMuted),
                        SizedBox(height: 10),
                        Text('Список пуст', style: TextStyle(color: kMuted, fontSize: 12)),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: _items.length,
                    itemBuilder: (ctx, idx) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      color: kCard,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: kCardBorder),
                      ),
                      child: ListTile(
                        leading: const Icon(Icons.language_rounded, color: kAccent, size: 20),
                        title: Text(
                          _items[idx],
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: kRed, size: 20),
                          onPressed: () => _remove(_items[idx]),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  bool _blockTrackers = true;
  bool _blockSdk = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _blockTrackers = prefs.getBool('block_trackers') ?? true;
        _blockSdk = prefs.getBool('block_sdk') ?? true;
      });
    }
  }

  Future<void> _setTrackers(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('block_trackers', val);
    setState(() => _blockTrackers = val);
  }

  Future<void> _setSdk(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('block_sdk', val);
    setState(() => _blockSdk = val);
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 0, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
          color: kMuted,
        ),
      ),
    );
  }

  Widget _group(List<Widget> children) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(const Divider(height: 1, indent: 16, endIndent: 16, color: Colors.white10));
      }
      items.add(children[i]);
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kCardBorder),
      ),
      child: Column(children: items),
    );
  }

  Widget _buildSocialLink(IconData icon, String label, String url, Color color) {
    return Expanded(
      child: Material(
        color: kCard,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => openExternalUrl(url),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withAlpha(90)),
            ),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: color.withAlpha(45),
                  child: Icon(icon, color: color, size: 20),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('НАСТРОЙКИ ДВИЖКА')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          _sectionTitle('ФИЛЬТРАЦИЯ'),
          _group([
            SwitchListTile(
              title: const Text('Фильтрация трекеров', style: TextStyle(fontSize: 13)),
              subtitle: const Text(
                'Блокировка сбора телеметрии и аналитики',
                style: TextStyle(color: kMuted, fontSize: 11),
              ),
              value: _blockTrackers,
              activeColor: kAccent,
              onChanged: _setTrackers,
            ),
            SwitchListTile(
              title: const Text('Блокировка мобильных сетей', style: TextStyle(fontSize: 13)),
              subtitle: const Text(
                'AdMob, AppLovin, UnityAds, Яндекс Директ',
                style: TextStyle(color: kMuted, fontSize: 11),
              ),
              value: _blockSdk,
              activeColor: kAccent,
              onChanged: _setSdk,
            ),
          ]),
          _sectionTitle('DNS'),
          _group([
            const ListTile(
              title: Text('Основной Upstream DNS', style: TextStyle(fontSize: 13)),
              subtitle: Text('xbox-dns.ru (111.88.96.50)', style: TextStyle(color: kMuted, fontSize: 11)),
              trailing: Icon(Icons.dns_rounded, color: kCyan),
            ),
            const ListTile(
              title: Text('Fallback DNS', style: TextStyle(fontSize: 13)),
              subtitle: Text('AdGuard (94.140.14.14)', style: TextStyle(color: kMuted, fontSize: 11)),
              trailing: Icon(Icons.shield_moon_rounded, color: kAccent),
            ),
          ]),
          _sectionTitle('СВЯЗЬ'),
          Row(
            children: [
              _buildSocialLink(Icons.send_rounded, 'Telegram', 'https://t.me/kinww', const Color(0xFF2AABEE)),
              const SizedBox(width: 10),
              _buildSocialLink(Icons.code_rounded, 'GitHub', 'https://github.com/mironchiker/AdLocker', kPrimary),
            ],
          ),
        ],
      ),
    );
  }
}
