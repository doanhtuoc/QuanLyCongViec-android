import 'package:flutter/material.dart';
import 'supabase_service.dart';
import 'notification_service.dart';
import 'screens/login_screen.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.init();
  runApp(const QuanLyCongViecApp());
}

class QuanLyCongViecApp extends StatefulWidget {
  const QuanLyCongViecApp({super.key});

  @override
  State<QuanLyCongViecApp> createState() => _QuanLyCongViecAppState();
}

class _QuanLyCongViecAppState extends State<QuanLyCongViecApp> {
  final SupabaseService _service = SupabaseService();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChange);
    _init();
  }

  Future<void> _init() async {
    await _service.loadSavedSession();
    if (mounted) {
      setState(() => _ready = true);
    }
  }

  void _onServiceChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lightScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1E3A8A),
      brightness: Brightness.light,
    );
    final darkScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3B82F6),
      brightness: Brightness.dark,
    );

    return MaterialApp(
      title: 'Quản Lý Công Việc',
      debugShowCheckedModeBanner: false,
      themeMode: _service.isDark ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: lightScheme,
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1E3A8A),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: darkScheme,
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      home: !_ready
          ? const Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 14),
                    Text('Đang khởi động Quản Lý Công Việc...'),
                  ],
                ),
              ),
            )
          : (_service.isAuthenticated
              ? HomeScreen(service: _service)
              : LoginScreen(service: _service)),
    );
  }
}
