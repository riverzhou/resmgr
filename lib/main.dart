import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/metrics/metrics_service.dart';
import 'core/metrics/models.dart';

/// resmgr 入口。当前为采集层验证界面，正式 UI 见 lib/ui/。
void main() {
  runApp(const ResmgrApp());
}

class ResmgrApp extends StatelessWidget {
  const ResmgrApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'resmgr',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4FC3F7)),
        scaffoldBackgroundColor: const Color(0xFF0B0E14),
      ),
      home: const HomeView(),
    );
  }
}

class HomeView extends StatefulWidget {
  const HomeView({super.key});

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final MetricsService _service = MetricsService();
  StreamSubscription<Snapshot>? _sub;
  Snapshot? _snap;

  @override
  void initState() {
    super.initState();
    _sub = _service.stream.listen((s) {
      if (mounted) setState(() => _snap = s);
    });
    _service.start();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _snap;
    return Scaffold(
      appBar: AppBar(title: const Text('resmgr · 采集验证')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _kv(s.info),
                const Divider(),
                _kv(s.cpu),
                const Divider(),
                _kv(s.mem),
                const Divider(),
                for (final d in s.disks) _kv(d),
                const Divider(),
                for (final n in s.nets) _kv(n),
                const Divider(),
                for (final g in s.gpus) _kv(g),
                const Divider(),
                Text('进程数: ${s.procs.length}', style: Theme.of(context).textTheme.titleMedium),
                for (final p in (s.procs.toList()..sort((a, b) => b.cpuPct.compareTo(a.cpuPct))).take(12))
                  _kv(p),
              ],
            ),
    );
  }

  Widget _kv(Object? o) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        o?.toString() ?? 'null',
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      ),
    );
  }
}