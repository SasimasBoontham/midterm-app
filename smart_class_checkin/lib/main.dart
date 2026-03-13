import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final Object? firebaseError = await FirebaseBootstrap.initialize();
  runApp(SmartClassApp(firebaseError: firebaseError));
}

class FirebaseBootstrap {
  static Future<Object?> initialize() async {
    try {
      final FirebaseOptions? envOptions = FirebaseEnvOptions.fromEnvironment();

      if (kIsWeb) {
        if (envOptions == null) {
          return StateError(
            'Firebase Web options are missing. Run flutterfire configure or pass --dart-define values.',
          );
        }
        await Firebase.initializeApp(options: envOptions);
      } else {
        try {
          await Firebase.initializeApp();
        } catch (_) {
          if (envOptions == null) {
            rethrow;
          }
          await Firebase.initializeApp(options: envOptions);
        }
      }
      return null;
    } catch (error) {
      return error;
    }
  }
}

class FirebaseEnvOptions {
  static FirebaseOptions? fromEnvironment() {
    const String apiKey = String.fromEnvironment('FIREBASE_API_KEY');
    const String appId = String.fromEnvironment('FIREBASE_APP_ID');
    const String messagingSenderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
    const String projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
    const String authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
    const String storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
    const String measurementId = String.fromEnvironment('FIREBASE_MEASUREMENT_ID');

    final bool missingRequired = [apiKey, appId, messagingSenderId, projectId].any((value) => value.isEmpty);
    if (missingRequired) {
      return null;
    }

    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: messagingSenderId,
      projectId: projectId,
      authDomain: authDomain.isEmpty ? null : authDomain,
      storageBucket: storageBucket.isEmpty ? null : storageBucket,
      measurementId: measurementId.isEmpty ? null : measurementId,
    );
  }
}

class MvpLocalStore {
  MvpLocalStore._();

  static final MvpLocalStore instance = MvpLocalStore._();
  static const String _prefsRecordsKey = 'mvp_records';

  Database? _database;

  Future<void> saveRecord({required String type, required Map<String, dynamic> payload}) async {
    final Map<String, dynamic> record = {
      'type': type,
      'payload': payload,
      'savedAt': DateTime.now().toIso8601String(),
    };

    if (kIsWeb) {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<String> records = prefs.getStringList(_prefsRecordsKey) ?? <String>[];
      records.add(jsonEncode(record));
      await prefs.setStringList(_prefsRecordsKey, records);
      return;
    }

    final Database db = await _getDatabase();
    await db.insert('records', {
      'type': type,
      'payload': jsonEncode(payload),
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<Database> _getDatabase() async {
    if (_database != null) {
      return _database!;
    }

    final String dbPath = p.join(await getDatabasesPath(), 'smart_class_mvp.db');
    _database = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (Database db, int version) async {
        await db.execute('''
          CREATE TABLE records (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');
      },
    );

    return _database!;
  }
}

class ClassroomGeoConfig {
  const ClassroomGeoConfig({
    required this.lat,
    required this.lng,
    required this.radiusMeters,
    this.pinnedAt,
  });

  static const double defaultLat = 13.736717;
  static const double defaultLng = 100.523186;
  static const double defaultRadiusMeters = 120;
  static const double fixedRadiusMeters = 120;

  static const String _latKey = 'classroom_lat';
  static const String _lngKey = 'classroom_lng';
  static const String _radiusKey = 'classroom_radius';
  static const String _pinnedAtKey = 'classroom_pinned_at';

  final double lat;
  final double lng;
  final double radiusMeters;
  final DateTime? pinnedAt;

  static Future<ClassroomGeoConfig> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return ClassroomGeoConfig(
      lat: prefs.getDouble(_latKey) ?? defaultLat,
      lng: prefs.getDouble(_lngKey) ?? defaultLng,
      radiusMeters: prefs.getDouble(_radiusKey) ?? defaultRadiusMeters,
      pinnedAt: DateTime.tryParse((prefs.getString(_pinnedAtKey) ?? '').trim()),
    );
  }

  Future<void> save() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_latKey, lat);
    await prefs.setDouble(_lngKey, lng);
    await prefs.setDouble(_radiusKey, radiusMeters);
    await prefs.setString(_pinnedAtKey, DateTime.now().toIso8601String());
  }
}

Future<Position> getCurrentDevicePosition() async {
  final bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
  if (!serviceEnabled) {
    throw StateError('กรุณาเปิด Location Services ก่อนดำเนินการ');
  }

  LocationPermission permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
    throw StateError('ยังไม่ได้รับสิทธิ์ตำแหน่งที่ตั้ง');
  }

  return Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(accuracy: LocationAccuracy.best),
  );
}

Future<ClassroomGeoConfig?> showClassroomPinDialog(
  BuildContext context, {
  required ClassroomGeoConfig currentConfig,
}) async {
  final TextEditingController latController = TextEditingController(
    text: currentConfig.lat.toStringAsFixed(6),
  );
  final TextEditingController lngController = TextEditingController(
    text: currentConfig.lng.toStringAsFixed(6),
  );

  String helperMessage = 'สามารถกรอก Lat/Lng เอง หรือดึงจาก GPS ปัจจุบัน';

  final ClassroomGeoConfig? result = await showDialog<ClassroomGeoConfig>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('ปักพิกัดห้องเรียน'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('รัศมีตรวจจับคงที่ ${ClassroomGeoConfig.fixedRadiusMeters.toInt()} เมตร'),
                  const SizedBox(height: 10),
                  TextField(
                    controller: latController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: const InputDecoration(
                      labelText: 'Latitude',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: lngController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: const InputDecoration(
                      labelText: 'Longitude',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        setDialogState(() {
                          helperMessage = 'กำลังดึงพิกัดจาก GPS ปัจจุบัน...';
                        });
                        try {
                          final Position pos = await getCurrentDevicePosition();
                          if (!context.mounted) return;
                          setDialogState(() {
                            latController.text = pos.latitude.toStringAsFixed(6);
                            lngController.text = pos.longitude.toStringAsFixed(6);
                            helperMessage = 'ดึงพิกัดสำเร็จ (accuracy ${pos.accuracy.toStringAsFixed(1)} เมตร)';
                          });
                        } catch (error) {
                          setDialogState(() {
                            helperMessage = 'ดึง GPS ไม่สำเร็จ: $error';
                          });
                        }
                      },
                      icon: const Icon(Icons.gps_fixed),
                      label: const Text('ใช้ตำแหน่งปัจจุบัน'),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(helperMessage, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('ยกเลิก'),
              ),
              FilledButton(
                onPressed: () {
                  final double? lat = double.tryParse(latController.text.trim());
                  final double? lng = double.tryParse(lngController.text.trim());
                  if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
                    setDialogState(() {
                      helperMessage = 'กรุณากรอก Latitude/Longitude ให้ถูกต้อง';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    ClassroomGeoConfig(
                      lat: lat,
                      lng: lng,
                      radiusMeters: ClassroomGeoConfig.fixedRadiusMeters,
                    ),
                  );
                },
                child: const Text('บันทึกพิกัด'),
              ),
            ],
          );
        },
      );
    },
  );

  latController.dispose();
  lngController.dispose();
  return result;
}

class SmartClassApp extends StatelessWidget {
  const SmartClassApp({super.key, required this.firebaseError});

  final Object? firebaseError;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart Class Check-in',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF005A9C)),
        useMaterial3: true,
      ),
      home: AuthGate(firebaseError: firebaseError),
    );
  }
}

class AuthSession {
  static const String allowedDomain = '@lamduan.mfu.ac.th';
  static const String _isLoggedInKey = 'auth_is_logged_in';
  static const String _emailKey = 'auth_email';

  static bool isAllowedEmail(String email) {
    final String normalized = email.trim().toLowerCase();
    return normalized.endsWith(allowedDomain) && normalized.length > allowedDomain.length;
  }

  static Future<void> signIn(String email) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isLoggedInKey, true);
    await prefs.setString(_emailKey, email.trim().toLowerCase());
  }

  static Future<void> signOut() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(_isLoggedInKey);
    await prefs.remove(_emailKey);
  }

  static Future<String?> readValidEmail() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool isLoggedIn = prefs.getBool(_isLoggedInKey) ?? false;
    final String email = (prefs.getString(_emailKey) ?? '').trim().toLowerCase();
    if (isLoggedIn && isAllowedEmail(email)) {
      return email;
    }
    await signOut();
    return null;
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.firebaseError});

  final Object? firebaseError;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _isLoading = true;
  String? _loggedInEmail;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final String? email = await AuthSession.readValidEmail();
    if (!mounted) return;
    setState(() {
      _loggedInEmail = email;
      _isLoading = false;
    });
  }

  void _onLoginSuccess(String email) {
    setState(() {
      _loggedInEmail = email;
    });
  }

  Future<void> _onLogout() async {
    await AuthSession.signOut();
    if (!mounted) return;
    setState(() {
      _loggedInEmail = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_loggedInEmail == null) {
      return LoginPage(onLoginSuccess: _onLoginSuccess);
    }

    return HomePage(
      firebaseError: widget.firebaseError,
      userEmail: _loggedInEmail!,
      onLogout: _onLogout,
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLoginSuccess});

  final ValueChanged<String> onLoginSuccess;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final String email = _emailController.text.trim().toLowerCase();
    final String password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _errorMessage = 'กรุณากรอกอีเมลและรหัสผ่าน';
      });
      return;
    }

    if (!AuthSession.isAllowedEmail(email)) {
      setState(() {
        _errorMessage = 'อนุญาตเฉพาะอีเมลหน่วยงาน ${AuthSession.allowedDomain}';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await AuthSession.signIn(email);
      if (!mounted) return;
      widget.onLoginSuccess(email);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'เข้าสู่ระบบไม่สำเร็จ: $error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.lock_outline, size: 56, color: Color(0xFF005A9C)),
                      const SizedBox(height: 10),
                      const Text(
                        'Login with MFU Email',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'ใช้อีเมลหน่วยงาน @lamduan.mfu.ac.th เท่านั้น',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black54),
                      ),
                      const SizedBox(height: 18),
                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'อีเมลหน่วยงาน',
                          hintText: 'example@lamduan.mfu.ac.th',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.alternate_email),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passwordController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'รหัสผ่าน',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.password),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: _isSubmitting ? null : _submit,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.login),
                          label: Text(_isSubmitting ? 'กำลังเข้าสู่ระบบ...' : 'เข้าสู่ระบบ'),
                        ),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 2,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4)),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey.shade400),
            ],
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.firebaseError,
    required this.userEmail,
    required this.onLogout,
  });

  final Object? firebaseError;
  final String userEmail;
  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Signed in: $userEmail',
                      style: const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await onLogout();
                    },
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Logout'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // ── Hero Banner ──
              Container(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [cs.primary, cs.secondary],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.school_rounded, size: 56, color: Colors.white),
                    SizedBox(height: 10),
                    Text(
                      'Smart Class Check-in',
                      style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                    ),
                    Text(
                      '& Learning Reflection App',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Mobile Application Development',
                      style: TextStyle(color: Colors.white60, fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (firebaseError != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    border: Border.all(color: Colors.orange.shade300),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.orange.shade700, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'ทำงานในโหมด Local (MVP) — ข้อมูลบันทึกในเครื่องด้วย SQLite',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              // ── Core Functions ──
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Core Functions Required', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _chip(Icons.location_on, 'GPS Location', Colors.blue),
                          _chip(Icons.qr_code_scanner, 'QR Code Scan', Colors.purple),
                          _chip(Icons.edit_note, 'Learning Form', Colors.teal),
                          _chip(Icons.save_alt, 'SQLite Save', Colors.green),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              // ── Check-in ──
              _ActionCard(
                title: 'เช็คชื่อเข้าเรียน',
                subtitle: 'Check-in ก่อนเริ่มคลาส\nGPS + Timestamp → สแกน QR + ฟอร์มก่อนเรียน',
                icon: Icons.login_rounded,
                color: Colors.blue.shade700,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => CheckInPage(firebaseError: firebaseError)),
                ),
              ),
              const SizedBox(height: 12),
              // ── Finish Class ──
              _ActionCard(
                title: 'เช็คชื่อออก (Finish Class)',
                subtitle: 'เช็คเอาท์หลังจบคาบเรียน\nสแกน QR → GPS + ฟอร์มหลังเรียน',
                icon: Icons.flag_rounded,
                color: Colors.orange.shade700,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => FinishClassPage(firebaseError: firebaseError)),
                ),
              ),
              const SizedBox(height: 12),
              // ── Reflection Engine ──
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ReflectionEnginePage()),
                ),
                icon: const Icon(Icons.auto_awesome),
                label: const Text('หน้า Reflection Engine'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label, Color color) {
    return Chip(
      avatar: Icon(icon, size: 14, color: color),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
    );
  }
}

class ReflectionEnginePage extends StatefulWidget {
  const ReflectionEnginePage({super.key});

  @override
  State<ReflectionEnginePage> createState() => _ReflectionEnginePageState();
}

class _ReflectionEnginePageState extends State<ReflectionEnginePage> {
  final TextEditingController _beforeExpectationController = TextEditingController();
  final TextEditingController _beforeGoalController = TextEditingController();
  final TextEditingController _afterLearnedController = TextEditingController();
  final TextEditingController _afterFeedbackController = TextEditingController();

  double _moodScore = 3;
  bool _isSaving = false;
  String? _statusMessage;

  @override
  void dispose() {
    _beforeExpectationController.dispose();
    _beforeGoalController.dispose();
    _afterLearnedController.dispose();
    _afterFeedbackController.dispose();
    super.dispose();
  }

  String _moodLabel(double value) {
    if (value <= 1) {
      return '1 = แย่มาก (Very negative)';
    }
    if (value <= 2) {
      return '2 = แย่ (Negative)';
    }
    if (value <= 3) {
      return '3 = เฉยๆ (Neutral)';
    }
    if (value <= 4) {
      return '4 = ดี (Positive)';
    }
    return '5 = ดีมาก (Very positive)';
  }

  Future<void> _saveReflection() async {
    FocusScope.of(context).unfocus();

    if (_beforeExpectationController.text.trim().isEmpty ||
        _beforeGoalController.text.trim().isEmpty ||
        _afterLearnedController.text.trim().isEmpty ||
        _afterFeedbackController.text.trim().isEmpty) {
      setState(() {
        _statusMessage = 'กรุณากรอกข้อมูลให้ครบทุกช่อง';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _statusMessage = null;
    });

    try {
      final Map<String, dynamic> payload = {
        'beforeClass': {
          'expectation': _beforeExpectationController.text.trim(),
          'goalToday': _beforeGoalController.text.trim(),
          'moodScore': _moodScore,
        },
        'afterClass': {
          'learnedToday': _afterLearnedController.text.trim(),
          'feedback': _afterFeedbackController.text.trim(),
        },
        'savedAt': DateTime.now().toIso8601String(),
      };

      await MvpLocalStore.instance.saveRecord(type: 'reflection_engine', payload: payload);
      if (mounted) {
        setState(() {
          _statusMessage = 'บันทึก Reflection สำเร็จ (MVP local storage)';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = 'บันทึกไม่สำเร็จ: $error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Learning Reflection Engine')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade300),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('ก่อนเริ่มเรียน (Before Class)', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              TextField(
                controller: _beforeExpectationController,
                decoration: const InputDecoration(
                  labelText: 'หัวข้อที่เรียนในคาบก่อนหน้านี้คืออะไร?',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _beforeGoalController,
                decoration: const InputDecoration(
                  labelText: 'หัวข้อที่คาดหวังว่าจะได้เรียนในวันนี้?',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Text('อารมณ์ของคุณก่อนเรียนเป็นอย่างไร?'),
              Slider(
                value: _moodScore,
                min: 1,
                max: 5,
                divisions: 4,
                label: _moodScore.toStringAsFixed(0),
                onChanged: (value) {
                  setState(() {
                    _moodScore = value;
                  });
                },
              ),
              Text(_moodLabel(_moodScore), style: TextStyle(color: Colors.grey.shade700)),
              const SizedBox(height: 14),
              Divider(color: Colors.grey.shade300),
              const SizedBox(height: 12),
              Text('หลังเลิกเรียน (After Class)', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              TextField(
                controller: _afterLearnedController,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'สิ่งที่ได้เรียนรู้ในวันนี้? (Short text)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _afterFeedbackController,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'ข้อเสนอแนะ (Feedback) ถึงวิชาหรือผู้สอน?',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isSaving ? null : _saveReflection,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save),
                  label: Text(_isSaving ? 'กำลังบันทึก...' : 'Save Reflection'),
                ),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _statusMessage!,
                  style: TextStyle(
                    color: _statusMessage!.contains('สำเร็จ') ? Colors.green.shade700 : Colors.red.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class LocationVerification {
  const LocationVerification({
    required this.position,
    required this.distanceMeters,
    required this.isVerified,
  });

  final Position position;
  final double distanceMeters;
  final bool isVerified;
}

Future<LocationVerification> verifyLocationWithClassroom({
  required double classroomLat,
  required double classroomLng,
  required double allowedRadiusMeters,
}) async {
  final Position current = await getCurrentDevicePosition();
  final double distance = Geolocator.distanceBetween(
    current.latitude,
    current.longitude,
    classroomLat,
    classroomLng,
  );

  return LocationVerification(
    position: current,
    distanceMeters: distance,
    isVerified: distance <= allowedRadiusMeters,
  );
}

Future<QrSessionPayload?> scanQrSession(BuildContext context) async {
  return Navigator.of(context).push<QrSessionPayload>(
    MaterialPageRoute(builder: (_) => const QrScannerPage()),
  );
}

class CheckInPage extends StatefulWidget {
  const CheckInPage({super.key, required this.firebaseError});

  final Object? firebaseError;

  @override
  State<CheckInPage> createState() => _CheckInPageState();
}

class _CheckInPageState extends State<CheckInPage> {
  static const String classroomName = 'SCI-402';

  double _classroomLat = ClassroomGeoConfig.defaultLat;
  double _classroomLng = ClassroomGeoConfig.defaultLng;
  double _allowedRadiusMeters = ClassroomGeoConfig.fixedRadiusMeters;
  DateTime? _classroomPinnedAt;
  bool _isConfigReady = false;

  final TextEditingController _studentIdController = TextEditingController();
  final TextEditingController _lastTopicController = TextEditingController();
  final TextEditingController _todayExpectationController = TextEditingController();

  Position? _position;
  double? _distanceMeters;
  bool _isLocationVerified = false;

  QrSessionPayload? _qrPayload;
  DateTime? _qrScannedAt;

  double _moodScore = 3;
  bool _isSubmitting = false;
  String? _statusMessage;
  DateTime? _checkInTimestamp;

  bool get _isQrFresh {
    if (_qrPayload?.issuedAt == null) {
      return false;
    }
    final Duration age = DateTime.now().difference(_qrPayload!.issuedAt!);
    return age.inMinutes <= 20;
  }

  bool get _isLastTopicValid => _lastTopicController.text.trim().isNotEmpty;

  bool get _isExpectationValid => _todayExpectationController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadClassroomConfig();
  }

  Future<void> _loadClassroomConfig() async {
    final ClassroomGeoConfig config = await ClassroomGeoConfig.load();
    if (!mounted) return;
    setState(() {
      _classroomLat = config.lat;
      _classroomLng = config.lng;
      _allowedRadiusMeters = ClassroomGeoConfig.fixedRadiusMeters;
      _classroomPinnedAt = config.pinnedAt;
      _isConfigReady = true;
    });
  }

  Future<void> _pinClassroomFromCurrentLocation() async {
    try {
      final ClassroomGeoConfig currentConfig = ClassroomGeoConfig(
        lat: _classroomLat,
        lng: _classroomLng,
        radiusMeters: _allowedRadiusMeters,
      );
      final ClassroomGeoConfig? config = await showClassroomPinDialog(context, currentConfig: currentConfig);
      if (config == null) return;

      await config.save();
      final ClassroomGeoConfig updated = await ClassroomGeoConfig.load();
      if (!mounted) return;
      setState(() {
        _classroomLat = updated.lat;
        _classroomLng = updated.lng;
        _classroomPinnedAt = updated.pinnedAt;
        _statusMessage = 'ปักพิกัดห้องเรียนแล้ว: (${updated.lat.toStringAsFixed(6)}, ${updated.lng.toStringAsFixed(6)})';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'ปักพิกัดไม่สำเร็จ: $error';
      });
    }
  }

  @override
  void dispose() {
    _studentIdController.dispose();
    _lastTopicController.dispose();
    _todayExpectationController.dispose();
    super.dispose();
  }

  Future<void> _runCheckInFlow() async {
    FocusScope.of(context).unfocus();

    if (_studentIdController.text.trim().isEmpty) {
      setState(() {
        _statusMessage = 'กรอกรหัสนักศึกษาก่อนส่งข้อมูล';
      });
      return;
    }
    if (!_isLastTopicValid) {
      setState(() {
        _statusMessage = 'กรอกหัวข้อที่เรียนในคาบที่แล้ว';
      });
      return;
    }
    if (!_isExpectationValid) {
      setState(() {
        _statusMessage = 'กรอกความคาดหวังว่าจะได้เรียนรู้อะไรวันนี้';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _statusMessage = 'กำลังบันทึกพิกัด GPS และเวลาเช็คอิน...';
    });

    try {
      final LocationVerification gpsResult = await verifyLocationWithClassroom(
        classroomLat: _classroomLat,
        classroomLng: _classroomLng,
        allowedRadiusMeters: _allowedRadiusMeters,
      );

      if (!mounted) return;
      final DateTime checkInTime = DateTime.now();
      if (!gpsResult.isVerified) {
        setState(() {
          _position = gpsResult.position;
          _distanceMeters = gpsResult.distanceMeters;
          _isLocationVerified = false;
          _checkInTimestamp = checkInTime;
          _statusMessage = 'ตำแหน่งยังไม่อยู่ในรัศมีห้องเรียน (${gpsResult.distanceMeters.toStringAsFixed(1)} เมตร)';
        });
        return;
      }

      setState(() {
        _position = gpsResult.position;
        _distanceMeters = gpsResult.distanceMeters;
        _isLocationVerified = true;
        _checkInTimestamp = checkInTime;
        _statusMessage = 'บันทึก GPS และเวลาแล้ว กำลังสแกน QR Code...';
      });

      final QrSessionPayload? payload = await scanQrSession(context);
      if (!mounted) return;
      if (payload == null) {
        setState(() {
          _statusMessage = 'ยกเลิกการสแกน QR Code';
        });
        return;
      }

      _qrPayload = payload;
      _qrScannedAt = DateTime.now();
      if (!_isQrFresh) {
        setState(() {
          _statusMessage = 'QR หมดอายุ กรุณาสแกนใหม่';
        });
        return;
      }

      final Map<String, dynamic> recordPayload = {
        'studentId': _studentIdController.text.trim(),
        'classroom': classroomName,
        'checkInType': 'before_class',
        'expectedClassroomGeo': {'lat': _classroomLat, 'lng': _classroomLng, 'radiusMeters': _allowedRadiusMeters},
        'location': {
          'lat': _position?.latitude,
          'lng': _position?.longitude,
          'distanceMeters': _distanceMeters,
          'verified': _isLocationVerified,
        },
        'qr': {
          'sessionId': _qrPayload!.sessionId,
          'room': _qrPayload!.room,
          'issuedAt': _qrPayload!.issuedAt?.toIso8601String(),
          'raw': _qrPayload!.raw,
          'scannedAt': _qrScannedAt?.toIso8601String(),
        },
        'preClassSurvey': {
          'lastClassTopic': _lastTopicController.text.trim(),
          'todayExpectation': _todayExpectationController.text.trim(),
          'moodScore': _moodScore,
          'moodScale': '1-5',
        },
        'checkInTimestamp': checkInTime.toIso8601String(),
      };

      await MvpLocalStore.instance.saveRecord(type: 'checkin', payload: recordPayload);

      if (mounted) {
        setState(() {
          _statusMessage = 'เช็คอินสำเร็จและบันทึกในเครื่องแล้ว (MVP)';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = 'ส่งข้อมูลไม่สำเร็จ: $error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  String _moodLabel(double value) {
    if (value <= 1) return '😡 แย่มาก (Very negative)';
    if (value <= 2) return '🙁 แย่ (Negative)';
    if (value <= 3) return '😐 เฉยๆ (Neutral)';
    if (value <= 4) return '🙂 ดี (Positive)';
    return '😄 ดีมาก (Very positive)';
  }

  Widget _stepBadge(String label, IconData icon, bool done, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: done ? color : Colors.grey.shade200,
            shape: BoxShape.circle,
          ),
          child: Icon(done ? Icons.check : icon, size: 18, color: done ? Colors.white : Colors.grey.shade500),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 10, color: done ? color : Colors.grey, fontWeight: FontWeight.w600)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final DateFormat dateFormat = DateFormat('dd/MM/yyyy HH:mm');
    final List<String> moodEmojis = ['😡', '🙁', '😐', '🙂', '😄'];
    final String moodEmoji = moodEmojis[_moodScore.round() - 1];
    final bool saveSuccess = _statusMessage?.contains('สำเร็จ') ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('เช็คชื่อเข้าเรียน'),
        backgroundColor: Colors.blue.shade700,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_isConfigReady) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
            ],
            // ── Step Progress: GPS → QR → Save ──
            Card(
              color: Colors.blue.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _stepBadge('GPS', Icons.location_on, _isLocationVerified, Colors.blue.shade700),
                    Expanded(child: Divider(color: _isLocationVerified ? Colors.blue.shade300 : Colors.grey.shade300)),
                    _stepBadge('QR Code', Icons.qr_code_scanner, _qrPayload != null && _isQrFresh, Colors.purple.shade700),
                    Expanded(child: Divider(color: saveSuccess ? Colors.green.shade300 : Colors.grey.shade300)),
                    _stepBadge('บันทึก', Icons.save_alt, saveSuccess, Colors.green.shade700),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            // ── Course Info ──
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                child: Row(
                  children: [
                    Icon(Icons.class_, color: Colors.blue.shade700),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Mobile Application Development', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        Text('ห้อง: $classroomName  |  รัศมี: ${_allowedRadiusMeters.toInt()} ม.', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        Text('Lat/Lng: ${_classroomLat.toStringAsFixed(6)}, ${_classroomLng.toStringAsFixed(6)}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        Text(
                          _classroomPinnedAt == null
                              ? 'ยังไม่เคยปักพิกัด'
                              : 'ปักล่าสุด: ${dateFormat.format(_classroomPinnedAt!)}',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _isSubmitting ? null : _pinClassroomFromCurrentLocation,
              icon: const Icon(Icons.gps_fixed),
              label: const Text('ตั้งค่าพิกัดห้องเรียน (GPS/กรอกเอง)'),
            ),
            const SizedBox(height: 12),
            // ── Student ID ──
            TextField(
              controller: _studentIdController,
              decoration: const InputDecoration(
                labelText: 'รหัสนักศึกษา (Student ID)',
                prefixIcon: Icon(Icons.badge),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            // ── GPS Status ──
            Container(
              decoration: BoxDecoration(
                color: _isLocationVerified ? Colors.green.shade50 : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _isLocationVerified ? Colors.green.shade300 : Colors.grey.shade300),
              ),
              child: ListTile(
                leading: Icon(
                  _isLocationVerified ? Icons.location_on : Icons.location_searching,
                  color: _isLocationVerified ? Colors.green.shade700 : Colors.grey,
                ),
                title: Text(_isLocationVerified ? '✓ GPS ยืนยันแล้ว' : 'รอบันทึก GPS'),
                subtitle: Text(
                  _distanceMeters == null
                      ? 'จะบันทึกพิกัดอัตโนมัติเมื่อกด Check-in'
                      : '${_distanceMeters!.toStringAsFixed(1)} เมตร จากห้องเรียน',
                ),
                trailing: _checkInTimestamp != null
                    ? Text(dateFormat.format(_checkInTimestamp!), style: const TextStyle(fontSize: 11))
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            // ── QR Status ──
            Container(
              decoration: BoxDecoration(
                color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade50 : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade300 : Colors.grey.shade300,
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.qr_code_scanner,
                  color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade700 : Colors.grey,
                ),
                title: Text(_qrPayload == null ? 'รอสแกน QR Code' : '✓ QR สแกนแล้ว: ${_qrPayload!.sessionId}'),
                subtitle: Text(
                  _qrPayload == null
                      ? 'ระบบจะเปิดสแกน QR อัตโนมัติหลังบันทึก GPS'
                      : 'Issued: ${_qrPayload!.issuedAt != null ? dateFormat.format(_qrPayload!.issuedAt!) : '-'}',
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            const Text('📝 ฟอร์มก่อนเรียน (Pre-class Form)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 12),
            // ── Last Topic ──
            TextField(
              controller: _lastTopicController,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'หัวข้อที่เรียนไปในคาบที่แล้วคืออะไร?',
                prefixIcon: const Icon(Icons.history_edu),
                border: const OutlineInputBorder(),
                helperText: 'สรุปสั้นๆ ว่าคาบที่แล้วเรียนเรื่องอะไร',
                errorText: _lastTopicController.text.isEmpty || _isLastTopicValid ? null : 'กรุณากรอกข้อมูล',
              ),
            ),
            const SizedBox(height: 12),
            // ── Today's Expectation ──
            TextField(
              controller: _todayExpectationController,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'คาดหวังว่าจะได้เรียนรู้อะไรในวันนี้?',
                prefixIcon: const Icon(Icons.lightbulb_outline),
                border: const OutlineInputBorder(),
                helperText: 'ระบุเป้าหมายการเรียนรู้ในคาบนี้',
                errorText: _todayExpectationController.text.isEmpty || _isExpectationValid ? null : 'กรุณากรอกข้อมูล',
              ),
            ),
            const SizedBox(height: 12),
            // ── Mood Slider ──
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('อารมณ์ก่อนเข้าเรียน (Mood)', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(moodEmoji, style: const TextStyle(fontSize: 32)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Slider(
                          value: _moodScore,
                          min: 1,
                          max: 5,
                          divisions: 4,
                          label: _moodScore.toStringAsFixed(0),
                          onChanged: (value) => setState(() => _moodScore = value),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text('😡', style: TextStyle(fontSize: 16)),
                        Text('🙁', style: TextStyle(fontSize: 16)),
                        Text('😐', style: TextStyle(fontSize: 16)),
                        Text('🙂', style: TextStyle(fontSize: 16)),
                        Text('😄', style: TextStyle(fontSize: 16)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(_moodLabel(_moodScore), style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // ── Submit ──
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.blue.shade700,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _isSubmitting ? null : _runCheckInFlow,
                icon: _isSubmitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_circle_outline),
                label: Text(_isSubmitting ? 'กำลังส่งข้อมูล...' : 'Submit Check-in  (GPS → QR → บันทึก)'),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: saveSuccess ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: saveSuccess ? Colors.green.shade300 : Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    Icon(
                      saveSuccess ? Icons.check_circle : Icons.info_outline,
                      color: saveSuccess ? Colors.green.shade700 : Colors.red.shade700,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          color: saveSuccess ? Colors.green.shade800 : Colors.red.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class FinishClassPage extends StatefulWidget {
  const FinishClassPage({super.key, required this.firebaseError});

  final Object? firebaseError;

  @override
  State<FinishClassPage> createState() => _FinishClassPageState();
}

class _FinishClassPageState extends State<FinishClassPage> {
  static const String classroomName = 'SCI-402';

  double _classroomLat = ClassroomGeoConfig.defaultLat;
  double _classroomLng = ClassroomGeoConfig.defaultLng;
  double _allowedRadiusMeters = ClassroomGeoConfig.fixedRadiusMeters;
  DateTime? _classroomPinnedAt;
  bool _isConfigReady = false;

  final TextEditingController _studentIdController = TextEditingController();
  final TextEditingController _learnedTodayController = TextEditingController();
  final TextEditingController _classFeedbackController = TextEditingController();

  Position? _position;
  double? _distanceMeters;
  bool _isLocationVerified = false;

  QrSessionPayload? _qrPayload;
  DateTime? _qrScannedAt;
  DateTime? _finishClassTimestamp;

  bool _isSubmitting = false;
  String? _statusMessage;

  bool get _isQrFresh {
    if (_qrPayload?.issuedAt == null) {
      return false;
    }
    final Duration age = DateTime.now().difference(_qrPayload!.issuedAt!);
    return age.inMinutes <= 20;
  }

  bool get _isLearnedTodayValid => _learnedTodayController.text.trim().isNotEmpty;

  bool get _isClassFeedbackValid => _classFeedbackController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadClassroomConfig();
  }

  Future<void> _loadClassroomConfig() async {
    final ClassroomGeoConfig config = await ClassroomGeoConfig.load();
    if (!mounted) return;
    setState(() {
      _classroomLat = config.lat;
      _classroomLng = config.lng;
      _allowedRadiusMeters = ClassroomGeoConfig.fixedRadiusMeters;
      _classroomPinnedAt = config.pinnedAt;
      _isConfigReady = true;
    });
  }

  Future<void> _pinClassroomFromCurrentLocation() async {
    try {
      final ClassroomGeoConfig currentConfig = ClassroomGeoConfig(
        lat: _classroomLat,
        lng: _classroomLng,
        radiusMeters: _allowedRadiusMeters,
      );
      final ClassroomGeoConfig? config = await showClassroomPinDialog(context, currentConfig: currentConfig);
      if (config == null) return;

      await config.save();
      final ClassroomGeoConfig updated = await ClassroomGeoConfig.load();
      if (!mounted) return;
      setState(() {
        _classroomLat = updated.lat;
        _classroomLng = updated.lng;
        _classroomPinnedAt = updated.pinnedAt;
        _statusMessage = 'ปักพิกัดห้องเรียนแล้ว: (${updated.lat.toStringAsFixed(6)}, ${updated.lng.toStringAsFixed(6)})';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'ปักพิกัดไม่สำเร็จ: $error';
      });
    }
  }

  @override
  void dispose() {
    _studentIdController.dispose();
    _learnedTodayController.dispose();
    _classFeedbackController.dispose();
    super.dispose();
  }

  Future<void> _runFinishClassFlow() async {
    FocusScope.of(context).unfocus();

    if (_studentIdController.text.trim().isEmpty) {
      setState(() {
        _statusMessage = 'กรอกรหัสนักศึกษาก่อนส่งข้อมูล';
      });
      return;
    }
    if (!_isLearnedTodayValid) {
      setState(() {
        _statusMessage = 'กรอกข้อมูลว่าวันนี้ได้เรียนรู้อะไรบ้าง';
      });
      return;
    }
    if (!_isClassFeedbackValid) {
      setState(() {
        _statusMessage = 'กรอกข้อเสนอแนะเกี่ยวกับคลาสหรือผู้สอน';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _statusMessage = 'กำลังสแกน QR Code สำหรับเช็คเอาท์...';
    });

    try {
      final QrSessionPayload? payload = await scanQrSession(context);
      if (!mounted) return;
      if (payload == null) {
        setState(() {
          _statusMessage = 'ยกเลิกการสแกน QR Code';
        });
        return;
      }
      _qrPayload = payload;
      _qrScannedAt = DateTime.now();
      if (!_isQrFresh) {
        setState(() {
          _statusMessage = 'QR สำหรับเช็คเอาท์หมดอายุ กรุณาสแกนใหม่';
        });
        return;
      }

      setState(() {
        _statusMessage = 'สแกน QR สำเร็จ กำลังบันทึกพิกัด GPS...';
      });

      final LocationVerification gpsResult = await verifyLocationWithClassroom(
        classroomLat: _classroomLat,
        classroomLng: _classroomLng,
        allowedRadiusMeters: _allowedRadiusMeters,
      );
      if (!mounted) return;
      final DateTime finishClassTime = DateTime.now();

      if (!gpsResult.isVerified) {
        setState(() {
          _position = gpsResult.position;
          _distanceMeters = gpsResult.distanceMeters;
          _isLocationVerified = false;
          _finishClassTimestamp = finishClassTime;
          _statusMessage = 'ตำแหน่งเช็คเอาท์ยังไม่อยู่ในรัศมีห้องเรียน (${gpsResult.distanceMeters.toStringAsFixed(1)} เมตร)';
        });
        return;
      }

      _position = gpsResult.position;
      _distanceMeters = gpsResult.distanceMeters;
      _isLocationVerified = true;
      _finishClassTimestamp = finishClassTime;

      final Map<String, dynamic> recordPayload = {
        'studentId': _studentIdController.text.trim(),
        'classroom': classroomName,
        'checkOutType': 'after_class',
        'expectedClassroomGeo': {'lat': _classroomLat, 'lng': _classroomLng, 'radiusMeters': _allowedRadiusMeters},
        'location': {
          'lat': _position?.latitude,
          'lng': _position?.longitude,
          'distanceMeters': _distanceMeters,
          'verified': _isLocationVerified,
        },
        'qr': {
          'sessionId': _qrPayload!.sessionId,
          'room': _qrPayload!.room,
          'issuedAt': _qrPayload!.issuedAt?.toIso8601String(),
          'raw': _qrPayload!.raw,
          'scannedAt': _qrScannedAt?.toIso8601String(),
        },
        'postClassSummary': {
          'learnedToday': _learnedTodayController.text.trim(),
          'feedback': _classFeedbackController.text.trim(),
        },
        'finishClassTimestamp': finishClassTime.toIso8601String(),
      };

      await MvpLocalStore.instance.saveRecord(type: 'checkout', payload: recordPayload);

      if (mounted) {
        setState(() {
          _statusMessage = 'Finish Class สำเร็จและบันทึกในเครื่องแล้ว (MVP)';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = 'ส่งข้อมูลไม่สำเร็จ: $error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Widget _stepBadge(String label, IconData icon, bool done, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: done ? color : Colors.grey.shade200,
            shape: BoxShape.circle,
          ),
          child: Icon(done ? Icons.check : icon, size: 18, color: done ? Colors.white : Colors.grey.shade500),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 10, color: done ? color : Colors.grey, fontWeight: FontWeight.w600)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final DateFormat dateFormat = DateFormat('dd/MM/yyyy HH:mm');
    final bool saveSuccess = _statusMessage?.contains('สำเร็จ') ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('เช็คชื่อออก (Finish Class)'),
        backgroundColor: Colors.orange.shade700,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_isConfigReady) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
            ],
            // ── Step Progress: QR → GPS → Save ──
            Card(
              color: Colors.orange.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _stepBadge('QR Code', Icons.qr_code_scanner, _qrPayload != null && _isQrFresh, Colors.purple.shade700),
                    Expanded(child: Divider(color: _isLocationVerified ? Colors.orange.shade300 : Colors.grey.shade300)),
                    _stepBadge('GPS', Icons.location_on, _isLocationVerified, Colors.orange.shade700),
                    Expanded(child: Divider(color: saveSuccess ? Colors.green.shade300 : Colors.grey.shade300)),
                    _stepBadge('บันทึก', Icons.save_alt, saveSuccess, Colors.green.shade700),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            // ── Course Info ──
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                child: Row(
                  children: [
                    Icon(Icons.class_, color: Colors.orange.shade700),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Mobile Application Development', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        Text('ห้อง: $classroomName  |  รัศมี: ${_allowedRadiusMeters.toInt()} ม.', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        Text('Lat/Lng: ${_classroomLat.toStringAsFixed(6)}, ${_classroomLng.toStringAsFixed(6)}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        Text(
                          _classroomPinnedAt == null
                              ? 'ยังไม่เคยปักพิกัด'
                              : 'ปักล่าสุด: ${dateFormat.format(_classroomPinnedAt!)}',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _isSubmitting ? null : _pinClassroomFromCurrentLocation,
              icon: const Icon(Icons.gps_fixed),
              label: const Text('ตั้งค่าพิกัดห้องเรียน (GPS/กรอกเอง)'),
            ),
            const SizedBox(height: 12),
            // ── Student ID ──
            TextField(
              controller: _studentIdController,
              decoration: const InputDecoration(
                labelText: 'รหัสนักศึกษา (Student ID)',
                prefixIcon: Icon(Icons.badge),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            // ── QR Status ──
            Container(
              decoration: BoxDecoration(
                color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade50 : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade300 : Colors.grey.shade300,
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.qr_code_2,
                  color: (_qrPayload != null && _isQrFresh) ? Colors.purple.shade700 : Colors.grey,
                ),
                title: Text(_qrPayload == null ? 'รอสแกน QR Code สำหรับเช็คเอาท์' : '✓ QR สแกนแล้ว: ${_qrPayload!.sessionId}'),
                subtitle: Text(
                  _qrPayload == null
                      ? 'ระบบจะเปิดสแกน QR อัตโนมัติเมื่อกด Finish Class'
                      : 'Issued: ${_qrPayload!.issuedAt != null ? dateFormat.format(_qrPayload!.issuedAt!) : '-'}',
                ),
              ),
            ),
            const SizedBox(height: 8),
            // ── GPS Status ──
            Container(
              decoration: BoxDecoration(
                color: _isLocationVerified ? Colors.orange.shade50 : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _isLocationVerified ? Colors.orange.shade300 : Colors.grey.shade300),
              ),
              child: ListTile(
                leading: Icon(
                  _isLocationVerified ? Icons.location_on : Icons.location_searching,
                  color: _isLocationVerified ? Colors.orange.shade700 : Colors.grey,
                ),
                title: Text(_isLocationVerified ? '✓ GPS เช็คเอาท์ยืนยันแล้ว' : 'รอบันทึก GPS'),
                subtitle: Text(
                  _distanceMeters == null
                      ? 'ระบบจะบันทึกพิกัดอัตโนมัติหลังสแกน QR'
                      : '${_distanceMeters!.toStringAsFixed(1)} เมตร จากห้องเรียน',
                ),
                trailing: _finishClassTimestamp != null
                    ? Text(dateFormat.format(_finishClassTimestamp!), style: const TextStyle(fontSize: 11))
                    : null,
              ),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            const Text('📝 ฟอร์มหลังเรียน (Post-class Form)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 12),
            // ── Learned Today ──
            TextField(
              controller: _learnedTodayController,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'วันนี้ได้เรียนรู้อะไรบ้าง?',
                prefixIcon: const Icon(Icons.psychology),
                border: const OutlineInputBorder(),
                helperText: 'สรุปสั้นๆ ว่าคุณได้เรียนรู้อะไรจากคาบนี้',
                errorText: _learnedTodayController.text.isEmpty || _isLearnedTodayValid ? null : 'กรุณากรอกข้อมูล',
              ),
            ),
            const SizedBox(height: 12),
            // ── Feedback ──
            TextField(
              controller: _classFeedbackController,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'ข้อเสนอแนะเกี่ยวกับคลาสหรือผู้สอน',
                prefixIcon: const Icon(Icons.feedback_outlined),
                border: const OutlineInputBorder(),
                helperText: 'ข้อเสนอแนะเพื่อปรับปรุงการเรียนการสอน',
                errorText: _classFeedbackController.text.isEmpty || _isClassFeedbackValid ? null : 'กรุณากรอกข้อมูล',
              ),
            ),
            const SizedBox(height: 16),
            // ── Submit ──
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.orange.shade700,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _isSubmitting ? null : _runFinishClassFlow,
                icon: _isSubmitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.flag_rounded),
                label: Text(_isSubmitting ? 'กำลังส่งข้อมูล...' : 'Finish Class  (QR → GPS → บันทึก)'),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: saveSuccess ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: saveSuccess ? Colors.green.shade300 : Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    Icon(
                      saveSuccess ? Icons.check_circle : Icons.info_outline,
                      color: saveSuccess ? Colors.green.shade700 : Colors.red.shade700,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          color: saveSuccess ? Colors.green.shade800 : Colors.red.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class QrSessionPayload {
  QrSessionPayload({
    required this.sessionId,
    required this.raw,
    this.room,
    this.issuedAt,
  });

  final String sessionId;
  final String raw;
  final String? room;
  final DateTime? issuedAt;

  static QrSessionPayload fromRaw(String rawValue) {
    final String raw = rawValue.trim();
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final String sessionId = (decoded['sessionId'] ?? '').toString().trim();
        if (sessionId.isEmpty) {
          throw const FormatException('sessionId not found');
        }
        final String? room = decoded['room']?.toString();
        final String? issuedAtRaw = decoded['issuedAt']?.toString();
        final DateTime issuedAt = issuedAtRaw == null
          ? DateTime.now()
          : (DateTime.tryParse(issuedAtRaw) ?? DateTime.now());

        return QrSessionPayload(
          sessionId: sessionId,
          room: room,
          issuedAt: issuedAt,
          raw: raw,
        );
      }
    } catch (_) {
      // Non-JSON QR payload falls back to a plain session id.
    }

    return QrSessionPayload(
      sessionId: raw,
      raw: raw,
      issuedAt: DateTime.now(),
    );
  }
}

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController();
  final TextEditingController _manualQrController = TextEditingController();
  bool _handled = false;

  void _handleDetection(BarcodeCapture capture) {
    if (_handled) {
      return;
    }
    final String? value = capture.barcodes.firstOrNull?.rawValue;
    if (value == null || value.trim().isEmpty) {
      return;
    }
    _handled = true;
    final QrSessionPayload payload = QrSessionPayload.fromRaw(value);
    Navigator.of(context).pop(payload);
  }

  Future<void> _submitManualQr() async {
    final String raw = _manualQrController.text.trim();
    if (raw.isEmpty) {
      return;
    }

    final bool? shouldUseCode = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('QR ที่สร้างจากโค้ดนี้'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(10),
                child: QrImageView(
                  data: raw,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'สามารถใช้มือถืออีกเครื่องสแกน QR นี้ได้\nหรือกดปุ่มด้านล่างเพื่อใช้โค้ดนี้ทันที',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('ปิด'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('ใช้โค้ดนี้เลย'),
            ),
          ],
        );
      },
    );

    if (shouldUseCode == true && mounted) {
      final QrSessionPayload payload = QrSessionPayload.fromRaw(raw);
      Navigator.of(context).pop(payload);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _manualQrController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan Classroom QR')),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _handleDetection,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.camera_alt_outlined, size: 56, color: Colors.black45),
                      const SizedBox(height: 8),
                      Text(
                        'ไม่สามารถเปิดกล้องได้: ${error.errorDetails?.message ?? 'unknown error'}',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      const Text('สามารถกรอก QR session เองด้านล่างได้'),
                    ],
                  ),
                ),
              );
            },
          ),
          Positioned(
            top: 16,
            right: 16,
            child: Row(
              children: [
                FloatingActionButton.small(
                  heroTag: 'torch',
                  onPressed: () async {
                    try {
                      await _controller.toggleTorch();
                    } catch (_) {}
                  },
                  child: const Icon(Icons.flashlight_on),
                ),
                const SizedBox(width: 8),
                FloatingActionButton.small(
                  heroTag: 'switch_camera',
                  onPressed: () async {
                    try {
                      await _controller.switchCamera();
                    } catch (_) {}
                  },
                  child: const Icon(Icons.cameraswitch),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'สแกน QR ที่อาจารย์แสดงในห้องเรียน',
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _manualQrController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'กรอก session/QR text กรณีสแกนไม่ได้',
                      hintStyle: TextStyle(color: Colors.grey.shade300),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _submitManualQr,
                    icon: const Icon(Icons.qr_code),
                    label: const Text('สร้าง QR จากโค้ดนี้'),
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
