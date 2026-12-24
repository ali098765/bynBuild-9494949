import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  runApp(const IptvCheckerApp());
}

class IptvCheckerApp extends StatelessWidget {
  const IptvCheckerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'فاحص روابط IPTV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: CheckerHomePage(),
      ),
    );
  }
}

enum LinkStatus { pending, active, expired, error }

class IptvEntry {
  final String rawUrl;
  final String host;
  final String username;
  final String password;
  LinkStatus status;
  String expiryDate;
  String connections;
  String message;

  IptvEntry({
    required this.rawUrl,
    required this.host,
    required this.username,
    required this.password,
    this.status = LinkStatus.pending,
    this.expiryDate = '-',
    this.connections = '-',
    this.message = 'بانتظار الفحص',
  });
}

class CheckerHomePage extends StatefulWidget {
  const CheckerHomePage({super.key});

  @override
  State<CheckerHomePage> createState() => _CheckerHomePageState();
}

class _CheckerHomePageState extends State<CheckerHomePage> {
  List<IptvEntry> _entries = [];
  bool _isChecking = false;
  bool _stopRequested = false;
  int _checkedCount = 0;
  int _activeCount = 0;
  int _expiredCount = 0;
  int _errorCount = 0;
  String _selectedUserAgent = 'IPTVSmartersPro';
  String _filter = 'all'; // all, active, expired, error
  String _fileName = 'لم يتم اختيار ملف';

  final List<String> _userAgents = [
    'IPTVSmartersPro',
    'VLC/3.0.18 LibVLC/3.0.18',
    'XCIPTV',
    'Mozilla/5.0',
  ];

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'm3u', 'm3u8'],
    );
    if (result == null || result.files.single.path == null) return;

    final file = File(result.files.single.path!);
    final content = await file.readAsString();
    final lines = const LineSplitter().convert(content);

    final List<IptvEntry> parsed = [];
    // لا نحذف المكرر بناءً على طلب المستخدم: نفحص كل رابط كما هو
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || !trimmed.startsWith('http')) continue;
      final uri = Uri.tryParse(trimmed);
      if (uri == null) continue;

      final username = uri.queryParameters['username'] ?? '';
      final password = uri.queryParameters['password'] ?? '';
      if (username.isEmpty || password.isEmpty) continue;

      final scheme = uri.scheme;
      final host = uri.host;
      final port = uri.hasPort ? ':${uri.port}' : '';
      final baseHost = '$scheme://$host$port';

      parsed.add(
        IptvEntry(
          rawUrl: trimmed,
          host: baseHost,
          username: username,
          password: password,
        ),
      );
    }

    setState(() {
      _entries = parsed;
      _fileName = result.files.single.name;
      _checkedCount = 0;
      _activeCount = 0;
      _expiredCount = 0;
      _errorCount = 0;
      _filter = 'all';
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم استخراج ${parsed.length} رابط (مع الاحتفاظ بالمكرر)'),
        ),
      );
    }
  }

  Future<void> _startChecking() async {
    if (_entries.isEmpty || _isChecking) return;

    setState(() {
      _isChecking = true;
      _stopRequested = false;
      _checkedCount = 0;
      _activeCount = 0;
      _expiredCount = 0;
      _errorCount = 0;
      for (final e in _entries) {
        e.status = LinkStatus.pending;
        e.expiryDate = '-';
        e.connections = '-';
        e.message = 'بانتظار الفحص';
      }
    });

    for (final entry in _entries) {
      if (_stopRequested) break;
      await _checkSingle(entry);
      if (!mounted) return;
      setState(() {
        _checkedCount++;
        if (entry.status == LinkStatus.active) _activeCount++;
        if (entry.status == LinkStatus.expired) _expiredCount++;
        if (entry.status == LinkStatus.error) _errorCount++;
      });
    }

    if (mounted) {
      setState(() {
        _isChecking = false;
      });
    }
  }

  void _stopChecking() {
    setState(() {
      _stopRequested = true;
    });
  }

  Future<void> _checkSingle(IptvEntry entry) async {
    final apiUrl =
        '${entry.host}/player_api.php?username=${Uri.encodeComponent(entry.username)}&password=${Uri.encodeComponent(entry.password)}';
    try {
      final response = await http
          .get(
            Uri.parse(apiUrl),
            headers: {'User-Agent': _selectedUserAgent},
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        entry.status = LinkStatus.error;
        entry.message = 'خطأ HTTP ${response.statusCode}';
        return;
      }

      final data = jsonDecode(response.body);
      if (data is! Map || data['user_info'] == null) {
        entry.status = LinkStatus.error;
        entry.message = 'رد غير صالح من السيرفر';
        return;
      }

      final userInfo = data['user_info'] as Map;
      final statusStr = (userInfo['status'] ?? '').toString().toLowerCase();
      final auth = userInfo['auth']?.toString() ?? '0';
      final expRaw = userInfo['exp_date'];
      final activeCons = userInfo['active_cons']?.toString() ?? '0';
      final maxCons = userInfo['max_connections']?.toString() ?? '-';

      entry.connections = '$activeCons / $maxCons';

      if (expRaw != null && expRaw.toString().isNotEmpty && expRaw.toString() != 'null') {
        final expInt = int.tryParse(expRaw.toString());
        if (expInt != null && expInt > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(expInt * 1000);
          entry.expiryDate =
              '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
        } else {
          entry.expiryDate = 'غير محدود';
        }
      } else {
        entry.expiryDate = 'غير محدود';
      }

      if (statusStr == 'active' && auth == '1') {
        entry.status = LinkStatus.active;
        entry.message = 'شغال';
      } else if (statusStr == 'expired') {
        entry.status = LinkStatus.expired;
        entry.message = 'منتهي الصلاحية';
      } else {
        entry.status = LinkStatus.error;
        entry.message = 'الحالة: ${userInfo['status'] ?? 'غير معروف'}';
      }
    } on TimeoutException {
      entry.status = LinkStatus.error;
      entry.message = 'انتهت مهلة الاتصال';
    } catch (e) {
      entry.status = LinkStatus.error;
      entry.message = 'فشل الاتصال';
    }
  }

  Future<void> _exportWorkingLinks() async {
    final activeEntries =
        _entries.where((e) => e.status == LinkStatus.active).toList();
    if (activeEntries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد روابط شغالة للتصدير')),
      );
      return;
    }

    final buffer = StringBuffer();
    for (final e in activeEntries) {
      buffer.writeln(
          '${e.rawUrl} | ينتهي: ${e.expiryDate} | اتصالات: ${e.connections}');
    }

    final dir = await getTemporaryDirectory();
    final outFile = File('${dir.path}/working_iptv_links.txt');
    await outFile.writeAsString(buffer.toString());

    await Share.shareXFiles(
      [XFile(outFile.path)],
      text: 'الروابط الشغالة (${activeEntries.length} رابط)',
    );
  }

  List<IptvEntry> get _filteredEntries {
    if (_filter == 'active') {
      return _entries.where((e) => e.status == LinkStatus.active).toList();
    }
    if (_filter == 'expired') {
      return _entries.where((e) => e.status == LinkStatus.expired).toList();
    }
    if (_filter == 'error') {
      return _entries.where((e) => e.status == LinkStatus.error).toList();
    }
    return _entries;
  }

  Color _statusColor(LinkStatus status) {
    switch (status) {
      case LinkStatus.active:
        return Colors.greenAccent;
      case LinkStatus.expired:
        return Colors.orangeAccent;
      case LinkStatus.error:
        return Colors.redAccent;
      case LinkStatus.pending:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _entries.length;
    final progress = total > 0 ? _checkedCount / total : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('فاحص روابط IPTV'),
        actions: [
          IconButton(
            tooltip: 'تصدير الروابط الشغالة',
            onPressed: _activeCount > 0 ? _exportWorkingLinks : null,
            icon: const Icon(Icons.share),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _fileName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: _isChecking ? null : _pickFile,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('اختيار ملف'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('User-Agent: '),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            value: _selectedUserAgent,
                            items: _userAgents
                                .map((ua) => DropdownMenuItem(
                                      value: ua,
                                      child: Text(ua),
                                    ))
                                .toList(),
                            onChanged: _isChecking
                                ? null
                                : (val) {
                                    if (val != null) {
                                      setState(() => _selectedUserAgent = val);
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: (!_isChecking && _entries.isNotEmpty)
                                ? _startChecking
                                : null,
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('بدء الفحص'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_isChecking)
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _stopChecking,
                            icon: const Icon(Icons.stop),
                            label: const Text('إيقاف'),
                          ),
                      ],
                    ),
                    if (total > 0) ...[
                      const SizedBox(height: 10),
                      LinearProgressIndicator(value: progress),
                      const SizedBox(height: 6),
                      Text(
                        'تم فحص: $_checkedCount / $total   |   شغال: $_activeCount   |   منتهي: $_expiredCount   |   خطأ: $_errorCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip('الكل ($total)', 'all'),
                  const SizedBox(width: 6),
                  _buildFilterChip('شغال ($_activeCount)', 'active'),
                  const SizedBox(width: 6),
                  _buildFilterChip('منتهي ($_expiredCount)', 'expired'),
                  const SizedBox(width: 6),
                  _buildFilterChip('خطأ ($_errorCount)', 'error'),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _filteredEntries.isEmpty
                  ? const Center(child: Text('لا توجد نتائج لعرضها'))
                  : ListView.builder(
                      itemCount: _filteredEntries.length,
                      itemBuilder: (context, index) {
                        final item = _filteredEntries[index];
                        return Card(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: ListTile(
                            leading: Icon(
                              Icons.circle,
                              color: _statusColor(item.status),
                              size: 14,
                            ),
                            title: Text(
                              '${item.host} (${item.username})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                            subtitle: Text(
                              'الحالة: ${item.message} | ينتهي: ${item.expiryDate} | اتصالات: ${item.connections}',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    );
  }
}
