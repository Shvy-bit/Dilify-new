// ============================================================================
// lib/main.dart - DILIFY (SIN DATOS PRECARGADOS Y VINCULADO POR CUENTA)
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, HttpClient, SocketException;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:camera/camera.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hand_landmarker/hand_landmarker.dart' show HandLandmarkerPlugin;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  try {
    await Firebase.initializeApp();
  } catch (_) {}

  await AppStateStore.instance.init();
  runApp(const DilifyApp());
}

// ============================================================================
// PALETA DE COLORES DE LA APLICACIÓN
// ============================================================================
class AppColors {
  static const Color electricBlue = Color(0xFF0057FF);
  static const Color electricBlueDark = Color(0xFF003ECC);
  static const Color electricBlueSoft = Color(0xFFEAF1FF);
  static const Color cyanAccent = Color(0xFF00B4D8);
  static const Color background = Color(0xFFF6F8FC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color border = Color(0xFFE2E8F0);
  static const Color success = Color(0xFF10B981);
  static const Color successSoft = Color(0xFFD1FAE5);
  static const Color danger = Color(0xFFEF4444);
  static const Color dangerSoft = Color(0xFFFEE2E2);
}

// ============================================================================
// MODELOS ESTRICTAMENTE TIPADOS
// ============================================================================
class DilifyUserAccount {
  final String uid;
  final String displayName;
  final String email;
  final String? photoUrl;
  final bool isGoogleLinked;

  const DilifyUserAccount({
    required this.uid,
    required this.displayName,
    required this.email,
    this.photoUrl,
    this.isGoogleLinked = false,
  });

  String get firstName {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return 'Usuario';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  DilifyUserAccount copyWith({
    String? uid,
    String? displayName,
    String? email,
    String? photoUrl,
    bool? isGoogleLinked,
  }) {
    return DilifyUserAccount(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      photoUrl: photoUrl ?? this.photoUrl,
      isGoogleLinked: isGoogleLinked ?? this.isGoogleLinked,
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'displayName': displayName,
        'email': email,
        'photoUrl': photoUrl,
        'isGoogleLinked': isGoogleLinked,
      };

  factory DilifyUserAccount.fromJson(Map<String, dynamic> json) {
    return DilifyUserAccount(
      uid: (json['uid'] as String?) ?? 'local_user',
      displayName: (json['displayName'] as String?) ?? 'Usuario',
      email: (json['email'] as String?) ?? '',
      photoUrl: json['photoUrl'] as String?,
      isGoogleLinked: (json['isGoogleLinked'] as bool?) ?? false,
    );
  }
}

class DeviceButtonTarget {
  final String id;
  final String label;
  final String functionDescription;
  final Offset normalizedCenter;

  const DeviceButtonTarget({
    required this.id,
    required this.label,
    required this.functionDescription,
    required this.normalizedCenter,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'functionDescription': functionDescription,
        'dx': normalizedCenter.dx,
        'dy': normalizedCenter.dy,
      };

  factory DeviceButtonTarget.fromJson(Map<String, dynamic> json) {
    return DeviceButtonTarget(
      id: (json['id'] as String?) ?? 'btn_1',
      label: (json['label'] as String?) ?? 'INICIO',
      functionDescription:
          (json['functionDescription'] as String?) ?? 'Activar función',
      normalizedCenter: Offset(
        ((json['dx'] as num?) ?? 0.62).toDouble(),
        ((json['dy'] as num?) ?? 0.22).toDouble(),
      ),
    );
  }
}

class DeviceTaskOption {
  final String id;
  final String title;
  final String subtitle;
  final String estimatedDuration;
  final List<DeviceButtonTarget> requiredButtons;
  final List<String> stepInstructions;

  const DeviceTaskOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.estimatedDuration,
    required this.requiredButtons,
    required this.stepInstructions,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'estimatedDuration': estimatedDuration,
        'requiredButtons': requiredButtons.map((b) => b.toJson()).toList(),
        'stepInstructions': stepInstructions,
      };

  factory DeviceTaskOption.fromJson(Map<String, dynamic> json) {
    final rawButtons = (json['requiredButtons'] as List<dynamic>?) ?? const [];
    final rawSteps = (json['stepInstructions'] as List<dynamic>?) ?? const [];
    return DeviceTaskOption(
      id: (json['id'] as String?) ?? 'task_1',
      title: (json['title'] as String?) ?? 'Operación estándar',
      subtitle: (json['subtitle'] as String?) ?? '',
      estimatedDuration: (json['estimatedDuration'] as String?) ?? '2 min',
      requiredButtons: rawButtons
          .map((e) => DeviceButtonTarget.fromJson(e as Map<String, dynamic>))
          .toList(),
      stepInstructions: rawSteps.map((e) => e.toString()).toList(),
    );
  }
}

class RecognizedElectricalDevice {
  final String id;
  final String name;
  final String category;
  final double confidence;
  final Rect normalizedBounds;
  final List<DeviceTaskOption> suggestedTasks;

  const RecognizedElectricalDevice({
    required this.id,
    required this.name,
    required this.category,
    required this.confidence,
    required this.normalizedBounds,
    required this.suggestedTasks,
  });
}

class SavedOfflineGuide {
  final String id;
  final String ownerUid;
  final String deviceName;
  final String category;
  final int iconCodePoint;
  final DeviceTaskOption task;
  final DateTime savedAt;
  final int usageCount;

  const SavedOfflineGuide({
    required this.id,
    required this.ownerUid,
    required this.deviceName,
    required this.category,
    required this.iconCodePoint,
    required this.task,
    required this.savedAt,
    this.usageCount = 1,
  });

  IconData get iconData {
    switch (category) {
      case 'Cocina':
        return Icons.microwave_rounded;
      case 'Limpieza':
        return Icons.local_laundry_service_rounded;
      case 'Tecnología':
        return Icons.print_rounded;
      case 'Hogar':
        return Icons.thermostat_rounded;
      default:
        return Icons.electrical_services_rounded;
    }
  }

  SavedOfflineGuide copyWith({
    DateTime? savedAt,
    int? usageCount,
  }) {
    return SavedOfflineGuide(
      id: id,
      ownerUid: ownerUid,
      deviceName: deviceName,
      category: category,
      iconCodePoint: iconCodePoint,
      task: task,
      savedAt: savedAt ?? this.savedAt,
      usageCount: usageCount ?? this.usageCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'ownerUid': ownerUid,
        'deviceName': deviceName,
        'category': category,
        'iconCodePoint': iconCodePoint,
        'task': task.toJson(),
        'savedAt': savedAt.toIso8601String(),
        'usageCount': usageCount,
      };

  factory SavedOfflineGuide.fromJson(Map<String, dynamic> json) {
    return SavedOfflineGuide(
      id: (json['id'] as String?) ?? DateTime.now().toIso8601String(),
      ownerUid: (json['ownerUid'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Dispositivo eléctrico',
      category: (json['category'] as String?) ?? 'Hogar',
      iconCodePoint: (json['iconCodePoint'] as int?) ??
          Icons.electrical_services_rounded.codePoint,
      task: DeviceTaskOption.fromJson(json['task'] as Map<String, dynamic>),
      savedAt: DateTime.tryParse((json['savedAt'] as String?) ?? '') ??
          DateTime.now(),
      usageCount: (json['usageCount'] as int?) ?? 1,
    );
  }
}

enum FingerProximityState {
  neutral,
  nearCorrect,
  movingAway,
}

// ============================================================================
// STORE GLOBAL DE SESIÓN Y GUÍAS OFFLINE VINCULADAS A LA CUENTA
// ============================================================================
class AppStateStore extends ChangeNotifier {
  AppStateStore._();
  static final AppStateStore instance = AppStateStore._();

  static const String _userKey = 'dilify_current_user_v1';
  static const String _guidesPrefix = 'dilify_saved_offline_guides_v2_';

  SharedPreferences? _prefs;
  DilifyUserAccount? _currentUser;
  List<SavedOfflineGuide> _savedGuides = [];
  bool _isLoadingGuides = false;

  DilifyUserAccount? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;
  bool get isLoadingGuides => _isLoadingGuides;

  /// Identificador único de la cuenta activa (Firebase Auth UID o UID local).
  String? get _activeAccountUid {
    if (Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null) {
      return FirebaseAuth.instance.currentUser!.uid;
    }
    return _currentUser?.uid;
  }

  String _storageKeyForUid(String uid) => '$_guidesPrefix$uid';

  /// Devuelve las guías guardadas de la cuenta actual ordenadas por uso reciente.
  /// Si la cuenta aún no tiene registros, devuelve una lista vacía (sin precargados).
  List<SavedOfflineGuide> get orderedOfflineGuides {
    final copy = List<SavedOfflineGuide>.from(_savedGuides);
    copy.sort((a, b) {
      final dateCmp = b.savedAt.compareTo(a.savedAt);
      if (dateCmp != 0) return dateCmp;
      return a.deviceName.compareTo(b.deviceName);
    });
    return List.unmodifiable(copy);
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final rawUser = _prefs?.getString(_userKey);
    if (rawUser != null && rawUser.isNotEmpty) {
      try {
        _currentUser = DilifyUserAccount.fromJson(
          jsonDecode(rawUser) as Map<String, dynamic>,
        );
      } catch (_) {}
    }

    await _loadGuidesForCurrentUser();
  }

  /// Consulta la base de datos local vinculada exclusivamente a la cuenta activa.
  Future<void> _loadGuidesForCurrentUser() async {
    final uid = _activeAccountUid;
    if (uid == null || uid.isEmpty) {
      _savedGuides = [];
      notifyListeners();
      return;
    }

    _isLoadingGuides = true;
    notifyListeners();

    try {
      final rawGuides = _prefs?.getString(_storageKeyForUid(uid));
      if (rawGuides != null && rawGuides.isNotEmpty) {
        final decoded = jsonDecode(rawGuides) as List<dynamic>;
        _savedGuides = decoded
            .map((e) => SavedOfflineGuide.fromJson(e as Map<String, dynamic>))
            .where((g) => g.ownerUid.isEmpty || g.ownerUid == uid)
            .toList();
      } else {
        // Sin datos precargados: si la cuenta no tiene registros, queda vacía.
        _savedGuides = [];
      }
    } catch (_) {
      _savedGuides = [];
    } finally {
      _isLoadingGuides = false;
      notifyListeners();
    }
  }

  Future<void> setUser(DilifyUserAccount user) async {
    final previousUid = _currentUser?.uid;
    _currentUser = user;
    await _prefs?.setString(_userKey, jsonEncode(user.toJson()));

    // Si se vinculó una cuenta existente manteniendo la sesión, migramos sus guías
    if (previousUid != null &&
        previousUid != user.uid &&
        _savedGuides.isNotEmpty) {
      _savedGuides = _savedGuides
          .map(
            (g) => SavedOfflineGuide(
              id: g.id,
              ownerUid: user.uid,
              deviceName: g.deviceName,
              category: g.category,
              iconCodePoint: g.iconCodePoint,
              task: g.task,
              savedAt: g.savedAt,
              usageCount: g.usageCount,
            ),
          )
          .toList();
      await _persistGuides();
    } else {
      await _loadGuidesForCurrentUser();
    }
    notifyListeners();
  }

  Future<void> linkGoogleAccount() async {
    if (_currentUser == null) return;
    final linked = await GoogleAuthService.instance.linkWithExistingAccount(
      _currentUser!,
    );
    await setUser(linked);
  }

  Future<void> signOut() async {
    await GoogleAuthService.instance.signOut();
    _currentUser = null;
    _savedGuides = [];
    await _prefs?.remove(_userKey);
    notifyListeners();
  }

  Future<void> saveCompletedTaskGuide({
    required RecognizedElectricalDevice device,
    required DeviceTaskOption task,
  }) async {
    final uid = _activeAccountUid;
    if (uid == null || uid.isEmpty) return;

    final existingIdx = _savedGuides.indexWhere(
      (g) => g.deviceName == device.name && g.task.id == task.id,
    );

    if (existingIdx >= 0) {
      final current = _savedGuides[existingIdx];
      _savedGuides[existingIdx] = current.copyWith(
        savedAt: DateTime.now(),
        usageCount: current.usageCount + 1,
      );
    } else {
      _savedGuides.insert(
        0,
        SavedOfflineGuide(
          id: '${device.id}_${task.id}_${DateTime.now().millisecondsSinceEpoch}',
          ownerUid: uid,
          deviceName: device.name,
          category: device.category,
          iconCodePoint: _iconForCategory(device.category).codePoint,
          task: task,
          savedAt: DateTime.now(),
        ),
      );
    }

    await _persistGuides();
    notifyListeners();
  }

  Future<void> touchGuideUsage(String guideId) async {
    final idx = _savedGuides.indexWhere((g) => g.id == guideId);
    if (idx < 0) return;
    final current = _savedGuides[idx];
    _savedGuides[idx] = current.copyWith(
      savedAt: DateTime.now(),
      usageCount: current.usageCount + 1,
    );
    await _persistGuides();
    notifyListeners();
  }

  IconData _iconForCategory(String category) {
    switch (category) {
      case 'Cocina':
        return Icons.microwave_rounded;
      case 'Limpieza':
        return Icons.local_laundry_service_rounded;
      case 'Tecnología':
        return Icons.print_rounded;
      case 'Hogar':
        return Icons.thermostat_rounded;
      default:
        return Icons.electrical_services_rounded;
    }
  }

  Future<void> _persistGuides() async {
    final uid = _activeAccountUid;
    if (uid == null || uid.isEmpty) return;
    final encoded = jsonEncode(_savedGuides.map((g) => g.toJson()).toList());
    await _prefs?.setString(_storageKeyForUid(uid), encoded);
  }
}

// ============================================================================
// SERVICIO DE AUTENTICACIÓN Y VINCULACIÓN CON GOOGLE
// ============================================================================
class GoogleAuthService {
  GoogleAuthService._();
  static final GoogleAuthService instance = GoogleAuthService._();

  static const String _serverClientId =
      String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID', defaultValue: '');

  bool _initialized = false;

  Future<GoogleSignIn> _signIn() async {
    final signIn = GoogleSignIn.instance;
    if (!_initialized) {
      await signIn.initialize(
        serverClientId: _serverClientId.isEmpty ? null : _serverClientId,
      );
      _initialized = true;
    }
    return signIn;
  }

  Future<GoogleSignInAccount> _authenticate() async {
    final signIn = await _signIn();
    try {
      return await signIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw Exception('Inicio de sesión con Google cancelado.');
      }
      rethrow;
    }
  }

  Future<DilifyUserAccount> signInWithGoogle() async {
    final googleUser = await _authenticate();

    if (Firebase.apps.isNotEmpty) {
      final credential = GoogleAuthProvider.credential(
        idToken: googleUser.authentication.idToken,
      );
      final userCred =
          await FirebaseAuth.instance.signInWithCredential(credential);
      final fbUser = userCred.user;
      if (fbUser != null) {
        return DilifyUserAccount(
          uid: fbUser.uid,
          displayName: fbUser.displayName ??
              googleUser.displayName ??
              'Usuario Google',
          email: fbUser.email ?? googleUser.email,
          photoUrl: fbUser.photoURL ?? googleUser.photoUrl,
          isGoogleLinked: true,
        );
      }
    }
    return DilifyUserAccount(
      uid: googleUser.id,
      displayName: googleUser.displayName ?? 'Usuario Google',
      email: googleUser.email,
      photoUrl: googleUser.photoUrl,
      isGoogleLinked: true,
    );
  }

  Future<DilifyUserAccount> signInWithLocalAccount({
    required String fullName,
    required String email,
  }) async {
    return DilifyUserAccount(
      uid: 'local_${email.trim().toLowerCase()}',
      displayName: fullName.trim(),
      email: email.trim(),
      isGoogleLinked: false,
    );
  }

  Future<DilifyUserAccount> linkWithExistingAccount(
    DilifyUserAccount existing,
  ) async {
    try {
      final googleUser = await _authenticate();
      if (Firebase.apps.isNotEmpty &&
          FirebaseAuth.instance.currentUser != null) {
        final credential = GoogleAuthProvider.credential(
          idToken: googleUser.authentication.idToken,
        );
        await FirebaseAuth.instance.currentUser!.linkWithCredential(credential);
      }
      return existing.copyWith(
        uid: Firebase.apps.isNotEmpty &&
                FirebaseAuth.instance.currentUser != null
            ? FirebaseAuth.instance.currentUser!.uid
            : googleUser.id,
        displayName: (googleUser.displayName?.trim().isNotEmpty ?? false)
            ? googleUser.displayName!.trim()
            : existing.displayName,
        email: googleUser.email.isNotEmpty ? googleUser.email : existing.email,
        photoUrl: googleUser.photoUrl ?? existing.photoUrl,
        isGoogleLinked: true,
      );
    } catch (_) {}
    return existing.copyWith(isGoogleLinked: true);
  }

  Future<void> signOut() async {
    try {
      final signIn = await _signIn();
      await signIn.signOut();
      if (Firebase.apps.isNotEmpty) {
        await FirebaseAuth.instance.signOut();
      }
    } catch (_) {}
  }
}

// ============================================================================
// MOTOR DE IA: GEMINI + MEDIAPIPE HAND LANDMARKER
// ============================================================================
const String kGeminiApiKey =
    String.fromEnvironment('GEMINI_API_KEY', defaultValue: '');

const String kGeminiModel = 'gemini-3.8-flash';

const List<String> kGeminiFallbackModels = [
  'gemini-3.6-flash',
  'gemini-3.5-flash-lite',
  'gemini-3.1-flash-lite',
];

const int kHandRotationOverride = -1;

class DeviceAnalysisException implements Exception {
  final String message;
  const DeviceAnalysisException(this.message);

  @override
  String toString() => message;
}

class ElectricalDeviceAIService {
  static const int fingertipLandmarkIndex = 8;
  static String? _workingModel;

  HandLandmarkerPlugin? _handPlugin;
  StreamSubscription<dynamic>? _handSubscription;

  void Function(List<Offset>? points)? onHandResult;

  bool get hasApiKey => kGeminiApiKey.trim().isNotEmpty;
  bool get handTrackingAvailable => _handPlugin != null;

  void initialize() {
    try {
      final plugin = HandLandmarkerPlugin.create(numHands: 1);
      _handPlugin = plugin;
      _handSubscription = plugin.landmarkStream.listen((hands) {
        List<Offset>? points;
        if (hands.isNotEmpty && hands.first.landmarks.length >= 21) {
          points = hands.first.landmarks
              .map((l) => Offset(l.x.toDouble(), l.y.toDouble()))
              .toList();
        }
        onHandResult?.call(points);
      });
    } catch (_) {
      _handPlugin = null;
    }
  }

  void processHandFrame(CameraImage image, int sensorOrientation) {
    try {
      _handPlugin?.processFrame(image, sensorOrientation);
    } catch (_) {}
  }

  static const String _prompt = '''
Eres un asistente que ayuda a personas a usar aparatos eléctricos del hogar u oficina.
Analiza la foto y responde SOLO con un JSON válido (sin texto extra) con esta forma:
{
  "is_electrical_device": true o false,
  "name": "nombre corto del dispositivo, por ejemplo Microondas Digital",
  "category": "Cocina" | "Limpieza" | "Tecnología" | "Hogar" | "Otro",
  "confidence": número entre 0 y 1,
  "bounds": {"left": 0-1, "top": 0-1, "width": 0-1, "height": 0-1},
  "tasks": [
    {
      "title": "tarea que se puede hacer con este dispositivo",
      "subtitle": "detalle breve",
      "estimatedDuration": "por ejemplo 2 min",
      "requiredButtons": [
        {"label": "texto del botón tal como se ve", "functionDescription": "qué hace", "dx": 0-1, "dy": 0-1}
      ],
      "stepInstructions": ["paso 1", "paso 2"]
    }
  ]
}
Reglas:
- Si la imagen no muestra un dispositivo eléctrico o electrónico, pon is_electrical_device en false y tasks vacío.
- Propón entre 2 y 4 tareas realistas para ESE dispositivo concreto.
- Cada tarea lleva entre 1 y 4 botones o controles que se VEAN en la foto, en el orden en que se deben pulsar.
- dx y dy son el centro del botón en coordenadas normalizadas: (0,0) es la esquina superior izquierda de la imagen y (1,1) la inferior derecha. Usa la imagen con la escena derecha (parte superior arriba).
- No inventes botones que no se vean. Si no se ve el panel de control, devuelve tasks vacío.
- stepInstructions: una instrucción corta por botón, en el mismo orden.
- Responde en español.
''';

  Future<RecognizedElectricalDevice> analyzeDeviceImage(
    Uint8List jpegBytes, {
    required Offset Function(Offset) mapPoint,
  }) async {
    if (!hasApiKey) {
      throw const DeviceAnalysisException(
        'Falta la API key gratuita de Gemini. Ejecuta la app con '
        '--dart-define=GEMINI_API_KEY=tu_clave.',
      );
    }

    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': _prompt},
            {
              'inline_data': {
                'mime_type': 'image/jpeg',
                'data': base64Encode(jpegBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.2,
        'responseMimeType': 'application/json',
      },
    });

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final cached = _workingModel;
      final models = <String>{
        if (cached != null) cached,
        kGeminiModel,
        ...kGeminiFallbackModels,
      }.toList();

      String? raw;
      var sawOverload = false;

      // 500/502/503/504 son fallos TEMPORALES de los servidores de Google
      // (modelo saturado), no un problema de tu clave. Se prueba el siguiente
      // modelo y, si todos están saturados, se reintenta tras una pausa.
      for (var attempt = 0; attempt < 3 && raw == null; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(Duration(seconds: 2 * attempt));
        }
        sawOverload = false;

        for (final model in models) {
          final uri = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/'
            '$model:generateContent',
          );
          final request = await client.postUrl(uri);
          request.headers.set('Content-Type', 'application/json');
          request.headers.set('x-goog-api-key', kGeminiApiKey.trim());
          request.add(utf8.encode(body));
          final response = await request.close().timeout(
            const Duration(seconds: 30),
          );
          final responseText = await response.transform(utf8.decoder).join();
          final code = response.statusCode;

          // 404 = modelo retirado: se prueba el siguiente de la lista.
          if (code == 404) continue;

          // Saturación temporal: siguiente modelo / reintento.
          if (code == 500 || code == 502 || code == 503 || code == 504) {
            sawOverload = true;
            continue;
          }

          switch (code) {
            case 200:
              _workingModel = model;
              raw = responseText;
              break;
            case 429:
              throw const DeviceAnalysisException(
                'Se alcanzó el límite gratuito de Gemini. Espera un minuto e '
                'inténtalo de nuevo.',
              );
            case 401:
            case 403:
              throw const DeviceAnalysisException(
                'La API key de Gemini no es válida o no tiene acceso.',
              );
            default:
              throw DeviceAnalysisException(
                'Gemini rechazó la solicitud ($code). '
                'Revisa la API key y el modelo.',
              );
          }
          break;
        }

        // Si no hubo saturación, reintentar no sirve de nada.
        if (!sawOverload) break;
      }

      if (raw == null) {
        if (sawOverload) {
          throw const DeviceAnalysisException(
            'Los servidores de Gemini están saturados ahora mismo (error 503). '
            'No es un problema de tu clave: espera unos segundos y pulsa '
            '"Analizar" de nuevo.',
          );
        }
        throw const DeviceAnalysisException(
          'Ningún modelo de Gemini de la lista está disponible. Actualiza '
          'kGeminiModel con uno vigente de ai.google.dev/gemini-api/docs/models.',
        );
      }

      return _parseDevice(_extractJson(raw), mapPoint);
    } on DeviceAnalysisException {
      rethrow;
    } on TimeoutException {
      throw const DeviceAnalysisException(
        'La IA tardó demasiado en responder. Inténtalo de nuevo.',
      );
    } on SocketException {
      throw const DeviceAnalysisException(
        'Sin conexión a internet para consultar la IA.',
      );
    } on FormatException {
      throw const DeviceAnalysisException(
        'La IA devolvió una respuesta no válida. Inténtalo de nuevo.',
      );
    } finally {
      client.close();
    }
  }

  Map<String, dynamic> _extractJson(String rawResponse) {
    final decoded = jsonDecode(rawResponse) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) {
      throw const DeviceAnalysisException(
        'La IA no devolvió resultados para esta imagen. Inténtalo de nuevo.',
      );
    }
    final content = (candidates.first as Map<String, dynamic>)['content']
        as Map<String, dynamic>?;
    final parts = (content?['parts'] as List<dynamic>?) ?? const [];
    var text = parts
        .map((p) => (p as Map<String, dynamic>)['text']?.toString() ?? '')
        .join()
        .trim();
    if (text.startsWith('```')) {
      text = text.replaceAll(RegExp(r'^```(?:json)?\s*|\s*```$'), '').trim();
    }
    return jsonDecode(text) as Map<String, dynamic>;
  }

  static double _unit(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

  static String _slug(String name) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return slug.isEmpty ? 'dispositivo' : slug;
  }

  RecognizedElectricalDevice _parseDevice(
    Map<String, dynamic> json,
    Offset Function(Offset) mapPoint,
  ) {
    if (json['is_electrical_device'] != true) {
      throw const DeviceAnalysisException(
        'No reconozco un dispositivo eléctrico en la imagen. Acércate e '
        'inténtalo de nuevo.',
      );
    }

    final name = ((json['name'] as String?) ?? '').trim();
    final slug = _slug(name);
    final rawTasks = (json['tasks'] as List<dynamic>?) ?? const [];
    final tasks = <DeviceTaskOption>[];

    for (var i = 0; i < rawTasks.length && tasks.length < 4; i++) {
      final raw = rawTasks[i];
      if (raw is! Map<String, dynamic>) continue;

      final rawButtons = (raw['requiredButtons'] as List<dynamic>?) ?? const [];
      final buttons = <DeviceButtonTarget>[];
      for (var j = 0; j < rawButtons.length && buttons.length < 4; j++) {
        final b = rawButtons[j];
        if (b is! Map<String, dynamic>) continue;
        final dx = (b['dx'] as num?)?.toDouble();
        final dy = (b['dy'] as num?)?.toDouble();
        if (dx == null || dy == null) continue;
        final p = mapPoint(Offset(_unit(dx), _unit(dy)));
        buttons.add(
          DeviceButtonTarget(
            id: 'ai_${slug}_t${i}_b$j',
            label: ((b['label'] as String?) ?? 'BOTÓN ${j + 1}').trim(),
            functionDescription:
                ((b['functionDescription'] as String?) ?? 'Pulsar').trim(),
            normalizedCenter: Offset(
              p.dx.clamp(0.03, 0.97).toDouble(),
              p.dy.clamp(0.08, 0.90).toDouble(),
            ),
          ),
        );
      }
      if (buttons.isEmpty) continue;

      final steps = ((raw['stepInstructions'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList();

      tasks.add(
        DeviceTaskOption(
          id: 'ai_${slug}_t$i',
          title: ((raw['title'] as String?) ?? 'Operación estándar').trim(),
          subtitle: ((raw['subtitle'] as String?) ?? '').trim(),
          estimatedDuration:
              ((raw['estimatedDuration'] as String?) ?? '2 min').trim(),
          requiredButtons: buttons,
          stepInstructions: steps,
        ),
      );
    }

    if (tasks.isEmpty) {
      throw const DeviceAnalysisException(
        'Veo el dispositivo pero no su panel de control. Acerca la cámara a '
        'los botones e inténtalo de nuevo.',
      );
    }

    var bounds = const Rect.fromLTWH(0.16, 0.14, 0.68, 0.56);
    final rb = json['bounds'];
    if (rb is Map<String, dynamic>) {
      double v(String k) => ((rb[k] as num?) ?? 0).toDouble();
      final tl = mapPoint(Offset(_unit(v('left')), _unit(v('top'))));
      final br = mapPoint(
        Offset(_unit(v('left') + v('width')), _unit(v('top') + v('height'))),
      );
      final candidate = Rect.fromLTRB(
        _unit(tl.dx),
        _unit(tl.dy),
        _unit(br.dx),
        _unit(br.dy),
      );
      if (candidate.width >= 0.1 && candidate.height >= 0.1) {
        bounds = candidate;
      }
    }

    const allowed = {'Cocina', 'Limpieza', 'Tecnología', 'Hogar'};
    final rawCategory = json['category'];
    final category =
        allowed.contains(rawCategory) ? rawCategory as String : 'Otro';
    final confidence = ((json['confidence'] as num?)?.toDouble() ?? 0.9)
        .clamp(0.0, 1.0)
        .toDouble();

    return RecognizedElectricalDevice(
      id: 'dev_ai_$slug',
      name: name.isEmpty ? 'Dispositivo eléctrico' : name,
      category: category,
      confidence: confidence,
      normalizedBounds: bounds,
      suggestedTasks: tasks,
    );
  }

  Future<void> dispose() async {
    onHandResult = null;
    try {
      await _handSubscription?.cancel();
    } catch (_) {}
    try {
      _handPlugin?.dispose();
    } catch (_) {}
  }
}

// ============================================================================
// APLICACIÓN PRINCIPAL
// ============================================================================
class DilifyApp extends StatelessWidget {
  const DilifyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Dilify',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.electricBlue,
          primary: AppColors.electricBlue,
          surface: AppColors.surface,
        ),
        fontFamily: 'Roboto',
      ),
      home: const SplashScreen(),
    );
  }
}

// ============================================================================
// COMPONENTE DE IDENTIDAD: LOGOTIPO DILIFY
// ============================================================================
class DilifyLogo extends StatelessWidget {
  final double size;

  const DilifyLogo({
    super.key,
    this.size = 76,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.electricBlue, AppColors.cyanAccent],
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
            color: AppColors.electricBlue.withValues(alpha: 0.30),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size * 0.62, size * 0.62),
            painter: _ScanCornerPainter(),
          ),
          Icon(
            Icons.auto_awesome_rounded,
            color: Colors.white,
            size: size * 0.34,
          ),
        ],
      ),
    );
  }
}

class _ScanCornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const r = 7.0;
    const len = 11.0;

    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, r)
        ..quadraticBezierTo(0, 0, r, 0)
        ..lineTo(len, 0),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width - len, 0)
        ..lineTo(size.width - r, 0)
        ..quadraticBezierTo(size.width, 0, size.width, r)
        ..lineTo(size.width, len),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height - len)
        ..lineTo(0, size.height - r)
        ..quadraticBezierTo(0, size.height, r, size.height)
        ..lineTo(len, size.height),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width - len, size.height)
        ..lineTo(size.width - r, size.height)
        ..quadraticBezierTo(
            size.width, size.height, size.width, size.height - r)
        ..lineTo(size.width, size.height - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ============================================================================
// PANTALLA 1: SPLASH SCREEN
// ============================================================================
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<double> _scaleAnimation;
  late final Animation<Offset> _slideAnimation;
  Timer? _navTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );
    _scaleAnimation = Tween<double>(begin: 0.84, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _controller.forward();
    _navTimer = Timer(const Duration(milliseconds: 2200), _goNext);
  }

  void _goNext() {
    if (!mounted) return;
    _navTimer?.cancel();
    final destination = AppStateStore.instance.isLoggedIn
        ? const HomeScreen()
        : const LoginScreen();

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, __, ___) => destination,
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  void dispose() {
    _navTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: InkWell(
        onTap: _goNext,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: SafeArea(
          child: Center(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: SlideTransition(
                position: _slideAnimation,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ScaleTransition(
                      scale: _scaleAnimation,
                      child: const DilifyLogo(size: 92),
                    ),
                    const SizedBox(height: 26),
                    const Text(
                      'Dilify',
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                        letterSpacing: -1.0,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.electricBlueSoft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Understand. Learn. Do.',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.electricBlue,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// PANTALLA 1.5: INICIO DE SESIÓN VINCULABLE A GOOGLE
// ============================================================================
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  bool _linkWithGoogle = true;
  bool _isLoading = false;

  Future<void> _handleGoogleDirectSignIn() async {
    setState(() => _isLoading = true);
    try {
      final account = await GoogleAuthService.instance.signInWithGoogle();
      await AppStateStore.instance.setUser(account);
      if (!mounted) return;
      _navigateAfterLogin();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.textPrimary,
          content: Text(
            'No se pudo completar Google Sign-In nativo ($e). Puedes ingresar tu nombre abajo para continuar.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleAccountSubmit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _isLoading = true);
    try {
      var account = await GoogleAuthService.instance.signInWithLocalAccount(
        fullName: _nameController.text,
        email: _emailController.text,
      );
      if (_linkWithGoogle) {
        account =
            await GoogleAuthService.instance.linkWithExistingAccount(account);
      }
      await AppStateStore.instance.setUser(account);
      if (!mounted) return;
      _navigateAfterLogin();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _navigateAfterLogin() {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, __, ___) => const OnboardingScreen(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    DilifyLogo(size: 42),
                    SizedBox(width: 12),
                    Text(
                      'Dilify',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                const Text(
                  'Inicia sesión en tu cuenta',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.7,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sincroniza tu perfil y guarda tus guías interactivas vinculando tu cuenta de Google.',
                  style: TextStyle(
                    fontSize: 15,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _handleGoogleDirectSignIn,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      side: const BorderSide(color: AppColors.border, width: 1.4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: const Icon(
                      Icons.g_mobiledata_rounded,
                      size: 32,
                      color: AppColors.electricBlue,
                    ),
                    label: const Text(
                      'Continuar con Google',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                const Row(
                  children: [
                    Expanded(child: Divider(color: AppColors.border)),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'o crea / vincula tu cuenta',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: AppColors.border)),
                  ],
                ),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Nombre de la cuenta',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          hintText: 'Ej. María Gómez',
                          prefixIcon: const Icon(Icons.person_outline_rounded),
                          filled: true,
                          fillColor: AppColors.background,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Ingresa el nombre para tu cuenta';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Correo electrónico',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: InputDecoration(
                          hintText: 'usuario@gmail.com',
                          prefixIcon: const Icon(Icons.mail_outline_rounded),
                          filled: true,
                          fillColor: AppColors.background,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        validator: (val) {
                          if (val == null || !val.contains('@')) {
                            return 'Ingresa un correo válido';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        activeColor: AppColors.electricBlue,
                        value: _linkWithGoogle,
                        onChanged: (v) => setState(() => _linkWithGoogle = v),
                        title: const Text(
                          'Vincular con cuenta de Google',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        subtitle: const Text(
                          'Permite respaldar tus guías offline en tu cuenta',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    onPressed: _isLoading ? null : _handleAccountSubmit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.electricBlue,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Ingresar a Dilify',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// PANTALLA 2: ONBOARDING
// ============================================================================
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  final List<_OnboardingStepData> _steps = const [
    _OnboardingStepData(
      stepNumber: '01',
      badge: 'ESCANEA',
      title: 'Apunta a cualquier dispositivo',
      description:
          'Usa la cámara en vivo frente a una lavadora, microondas o impresora para detectarlo al instante.',
      icon: Icons.qr_code_scanner_rounded,
      accent: AppColors.electricBlue,
    ),
    _OnboardingStepData(
      stepNumber: '02',
      badge: 'RECONOCE',
      title: 'Identifica tareas y botones',
      description:
          'Elige la tarea que deseas realizar y guía tu dedo hasta el botón exacto con alertas visuales.',
      icon: Icons.center_focus_strong_rounded,
      accent: Color(0xFF0284C7),
    ),
    _OnboardingStepData(
      stepNumber: '03',
      badge: 'GUARDA',
      title: 'Consulta tus guías sin internet',
      description:
          'Al completar una tarea puedes guardarla para repetirla directamente cuando quieras.',
      icon: Icons.check_circle_outline_rounded,
      accent: AppColors.success,
    ),
  ];

  void _goToHome() {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.05, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      DilifyLogo(size: 36),
                      SizedBox(width: 10),
                      Text(
                        'Dilify',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _goToHome,
                    child: const Text(
                      'Saltar',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              const Text(
                'Bienvenido a Dilify',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  letterSpacing: -0.7,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Aprende a usar cualquier máquina en tres simples pasos.',
                style: TextStyle(
                  fontSize: 15,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _steps.length,
                  onPageChanged: (index) => setState(() => _currentPage = index),
                  itemBuilder: (context, index) {
                    final item = _steps[index];
                    return Container(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(26),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: AppColors.border),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              color: item.accent.withValues(alpha: 0.10),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              item.icon,
                              size: 46,
                              color: item.accent,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: item.accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'PASO ${item.stepNumber} • ${item.badge}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: item.accent,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            item.title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            item.description,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              color: AppColors.textSecondary,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_steps.length, (i) {
                  final active = i == _currentPage;
                  return GestureDetector(
                    onTap: () => _pageController.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      height: 8,
                      width: active ? 28 : 8,
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.electricBlue
                            : AppColors.textMuted.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _goToHome,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.electricBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    elevation: 0,
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Comenzar',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 8),
                      Icon(Icons.arrow_forward_rounded, size: 20),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OnboardingStepData {
  final String stepNumber;
  final String badge;
  final String title;
  final String description;
  final IconData icon;
  final Color accent;

  const _OnboardingStepData({
    required this.stepNumber,
    required this.badge,
    required this.title,
    required this.description,
    required this.icon,
    required this.accent,
  });
}

class _CategoryItem {
  final String name;
  final IconData icon;

  const _CategoryItem({required this.name, required this.icon});
}

// ============================================================================
// PANTALLA 3: HOME (DINÁMICO POR CUENTA + ESTADOS VACÍOS)
// ============================================================================
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _navIndex = 0;
  String _selectedCategory = 'Todos';

  final List<_CategoryItem> _categories = const [
    _CategoryItem(name: 'Cocina', icon: Icons.microwave_rounded),
    _CategoryItem(name: 'Limpieza', icon: Icons.local_laundry_service_rounded),
    _CategoryItem(name: 'Tecnología', icon: Icons.print_rounded),
    _CategoryItem(name: 'Hogar', icon: Icons.thermostat_rounded),
  ];

  void _openLiveScanner({
    RecognizedElectricalDevice? preselectedDevice,
    DeviceTaskOption? directTask,
    String? guideId,
  }) {
    if (guideId != null) {
      AppStateStore.instance.touchGuideUsage(guideId);
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ScannerLiveScreen(
          preselectedDevice: preselectedDevice,
          directTask: directTask,
        ),
      ),
    );
  }

  void _openDirectSavedGuide(SavedOfflineGuide guide) {
    final device = RecognizedElectricalDevice(
      id: 'saved_${guide.id}',
      name: guide.deviceName,
      category: guide.category,
      confidence: 0.99,
      normalizedBounds: const Rect.fromLTWH(0.16, 0.14, 0.68, 0.56),
      suggestedTasks: [guide.task],
    );
    _openLiveScanner(
      preselectedDevice: device,
      directTask: guide.task,
      guideId: guide.id,
    );
  }

  void _showOfflineGuidesSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => AnimatedBuilder(
        animation: AppStateStore.instance,
        builder: (_, __) {
          final orderedGuides = AppStateStore.instance.orderedOfflineGuides;
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.successSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.offline_pin_rounded,
                        color: AppColors.success,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Guías guardadas sin internet',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            orderedGuides.isEmpty
                                ? 'No hay guías guardadas en esta cuenta'
                                : '${orderedGuides.length} guías ordenadas por uso reciente • Acceso directo',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (orderedGuides.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.folder_off_outlined,
                          size: 42,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Aún no tienes guías guardadas offline',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Escanea un dispositivo, completa una tarea y presiona "Guardar instrucciones sin internet" para verla aquí.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _openLiveScanner();
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.electricBlue,
                          ),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text('Escanear dispositivo'),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: orderedGuides.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final guide = orderedGuides[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: AppColors.border),
                          ),
                          leading: CircleAvatar(
                            backgroundColor: AppColors.electricBlueSoft,
                            child: Icon(
                              guide.iconData,
                              color: AppColors.electricBlue,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            '#${index + 1} • ${guide.deviceName}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            'Tarea: ${guide.task.title} • ${guide.category}',
                            style:
                                const TextStyle(color: AppColors.textSecondary),
                          ),
                          trailing: const Icon(
                            Icons.play_circle_fill_rounded,
                            color: AppColors.electricBlue,
                            size: 28,
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _openDirectSavedGuide(guide);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showProfileSheet() {
    final user = AppStateStore.instance.currentUser;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              user?.displayName ?? 'Cuenta Dilify',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              user?.email.isNotEmpty == true
                  ? user!.email
                  : 'Cuenta local activa',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  user?.isGoogleLinked == true
                      ? Icons.verified_rounded
                      : Icons.link_off_rounded,
                  size: 18,
                  color: user?.isGoogleLinked == true
                      ? AppColors.success
                      : AppColors.textMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  user?.isGoogleLinked == true
                      ? 'Vinculada a cuenta de Google'
                      : 'Sin vincular a Google',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (user?.isGoogleLinked != true)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await AppStateStore.instance.linkGoogleAccount();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
                  label: const Text('Vincular ahora con Google'),
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.danger,
                ),
                onPressed: () async {
                  await AppStateStore.instance.signOut();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                    (_) => false,
                  );
                },
                child: const Text('Cerrar sesión'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onBottomNavTap(int index) {
    setState(() => _navIndex = index);
    if (index == 1) {
      _openLiveScanner();
      setState(() => _navIndex = 0);
    } else if (index == 2) {
      _showOfflineGuidesSheet();
      setState(() => _navIndex = 0);
    } else if (index == 3) {
      _showProfileSheet();
      setState(() => _navIndex = 0);
    }
  }

  Widget _buildEmptyRecentAndOfflineState() {
    final isFiltered = _selectedCategory != 'Todos';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: AppColors.electricBlueSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.devices_other_rounded,
              color: AppColors.electricBlue,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            isFiltered
                ? 'Sin dispositivos en "$_selectedCategory"'
                : 'No hay dispositivos recientes ni guías offline',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Aún no has guardado guías offline en esta categoría para tu cuenta. Prueba viendo todas las categorías o escanea un equipo nuevo.'
                : 'Tu cuenta aún no tiene dispositivos recientes ni guías guardadas sin internet. Escanea un aparato eléctrico y guarda su guía al terminar.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppColors.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          if (isFiltered)
            OutlinedButton(
              onPressed: () => setState(() => _selectedCategory = 'Todos'),
              child: const Text('Mostrar todas las categorías'),
            )
          else
            FilledButton.icon(
              onPressed: () => _openLiveScanner(),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.electricBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
              label: const Text(
                'Escanear primer dispositivo',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppStateStore.instance,
      builder: (context, _) {
        final user = AppStateStore.instance.currentUser;
        final greetingName = user?.firstName ?? 'Usuario';
        final orderedGuides = AppStateStore.instance.orderedOfflineGuides;
        final isLoading = AppStateStore.instance.isLoadingGuides;

        final filteredGuides = _selectedCategory == 'Todos'
            ? orderedGuides
            : orderedGuides
                .where((g) => g.category == _selectedCategory)
                .toList();

        return Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          DilifyLogo(size: 38),
                          SizedBox(width: 10),
                          Text(
                            'Dilify',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: orderedGuides.isEmpty
                              ? AppColors.electricBlueSoft
                              : AppColors.successSoft,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              orderedGuides.isEmpty
                                  ? Icons.cloud_sync_rounded
                                  : Icons.offline_bolt_rounded,
                              size: 16,
                              color: orderedGuides.isEmpty
                                  ? AppColors.electricBlue
                                  : AppColors.success,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              orderedGuides.isEmpty
                                  ? '0 guías offline'
                                  : 'Offline listo',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: orderedGuides.isEmpty
                                    ? AppColors.electricBlue
                                    : AppColors.success,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Hola, $greetingName 👋',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '¿Qué dispositivo necesitas utilizar?',
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.7,
                      height: 1.18,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _openLiveScanner(),
                      borderRadius: BorderRadius.circular(26),
                      child: Ink(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppColors.electricBlue,
                              AppColors.electricBlueDark,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(26),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppColors.electricBlue.withValues(alpha: 0.32),
                              blurRadius: 22,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: const Icon(
                                Icons.qr_code_scanner_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 16),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Escanear dispositivo',
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Cámara en vivo con IA para detectar dispositivos eléctricos',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.white70,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.arrow_forward_rounded,
                                color: AppColors.electricBlue,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Categorías',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (_selectedCategory != 'Todos')
                        GestureDetector(
                          onTap: () =>
                              setState(() => _selectedCategory = 'Todos'),
                          child: const Text(
                            'Ver todas',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.electricBlue,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: _categories.map((cat) {
                      final isSelected = _selectedCategory == cat.name;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedCategory =
                                    isSelected ? 'Todos' : cat.name;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.electricBlue
                                    : AppColors.surface,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.electricBlue
                                      : AppColors.border,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    cat.icon,
                                    color: isSelected
                                        ? Colors.white
                                        : AppColors.electricBlue,
                                    size: 24,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    cat.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 26),
                  InkWell(
                    onTap: _showOfflineGuidesSheet,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.electricBlueSoft,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppColors.electricBlue.withValues(alpha: 0.18),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.menu_book_rounded,
                              color: AppColors.electricBlue,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Guías guardadas sin internet',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  orderedGuides.isEmpty
                                      ? 'Sin guías guardadas todavía en tu cuenta'
                                      : '${orderedGuides.length} manuales interactivos guardados en tu cuenta',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.electricBlue,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  const Text(
                    'Dispositivos recientes y guías offline',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (isLoading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(
                          color: AppColors.electricBlue,
                        ),
                      ),
                    )
                  else if (filteredGuides.isEmpty)
                    _buildEmptyRecentAndOfflineState()
                  else
                    ...filteredGuides.asMap().entries.map((entry) {
                      final rank = entry.key + 1;
                      final guide = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          onTap: () => _openDirectSavedGuide(guide),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: AppColors.background,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    guide.iconData,
                                    color: AppColors.electricBlue,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '#$rank • ${guide.deviceName}',
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${guide.task.title} • ${guide.category}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.electricBlueSoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text(
                                    'Directo',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.electricBlue,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _navIndex,
            onDestinationSelected: _onBottomNavTap,
            backgroundColor: AppColors.surface,
            indicatorColor: AppColors.electricBlueSoft,
            elevation: 3,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon:
                    Icon(Icons.home_rounded, color: AppColors.electricBlue),
                label: 'Inicio',
              ),
              NavigationDestination(
                icon: Icon(Icons.qr_code_scanner_outlined),
                selectedIcon: Icon(
                  Icons.qr_code_scanner_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Escáner',
              ),
              NavigationDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(
                  Icons.menu_book_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Guías',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(
                  Icons.person_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Perfil',
              ),
            ],
          ),
        );
      },
    );
  }
}

// ============================================================================
// PANTALLA 4: CÁMARA EN VIVO + IA + TAREAS SUPERPUESTAS + MANO/PROXIMIDAD
// ============================================================================
enum _LiveMode {
  detectingDevice,
  taskOverlayReady,
  handTrackingActive,
}

class ScannerLiveScreen extends StatefulWidget {
  final RecognizedElectricalDevice? preselectedDevice;
  final DeviceTaskOption? directTask;

  const ScannerLiveScreen({
    super.key,
    this.preselectedDevice,
    this.directTask,
  });

  @override
  State<ScannerLiveScreen> createState() => _ScannerLiveScreenState();
}

class _ScannerLiveScreenState extends State<ScannerLiveScreen>
    with SingleTickerProviderStateMixin {
  static const Duration _dwellDuration = Duration(milliseconds: 800);
  static const Duration _autoScanDelay = Duration(milliseconds: 2500);
  static const Duration _handFrameInterval = Duration(milliseconds: 66);

  final ElectricalDeviceAIService _aiService = ElectricalDeviceAIService();

  CameraController? _cameraController;
  bool _isCameraInitialized = false;
  Size? _viewSize;

  _LiveMode _mode = _LiveMode.detectingDevice;
  RecognizedElectricalDevice? _detectedDevice;
  DeviceTaskOption? _selectedTask;
  int _currentButtonIndex = 0;

  bool _isAnalyzing = false;
  Timer? _autoScanTimer;
  DateTime _lastHandFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _statusMessage;

  List<Offset>? _handPoints;
  bool _handVisible = false;
  DateTime _lastHandSeen = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _dwellStart;
  double _dwellProgress = 0;
  Offset? _fingerNormalizedPos;
  double? _previousDistanceToTarget;
  FingerProximityState _proximityState = FingerProximityState.neutral;
  bool _taskCompleted = false;

  DateTime _lastFrameAt = DateTime.now();
  Timer? _watchdogTimer;
  Timer? _completionTimer;

  @override
  void initState() {
    super.initState();
    _aiService.initialize();
    _aiService.onHandResult = _onHandResult;

    if (!_aiService.hasApiKey && widget.preselectedDevice == null) {
      _statusMessage =
          'Falta la API key gratuita de Gemini (--dart-define=GEMINI_API_KEY=...).';
    }

    if (widget.preselectedDevice != null && widget.directTask != null) {
      _detectedDevice = widget.preselectedDevice;
      _selectedTask = widget.directTask;
      _mode = _LiveMode.handTrackingActive;
    } else if (widget.preselectedDevice != null) {
      _detectedDevice = widget.preselectedDevice;
      _mode = _LiveMode.taskOverlayReady;
    }

    _watchdogTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkStreamAlive(),
    );
    _initLiveCamera();
  }

  Future<void> _initLiveCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _setCameraError();
        return;
      }

      final backCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCam,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _isCameraInitialized = true;
      });

      _lastFrameAt = DateTime.now();
      await controller.startImageStream(_onCameraFrame);
      if (_mode == _LiveMode.detectingDevice) _scheduleAutoScan();
    } catch (_) {
      _setCameraError();
    }
  }

  void _setCameraError() {
    if (!mounted) return;
    setState(() {
      _statusMessage =
          'No se pudo abrir la cámara. Revisa el permiso de cámara.';
    });
  }

  void _scheduleAutoScan() {
    _autoScanTimer?.cancel();
    if (!_aiService.hasApiKey) return;
    _autoScanTimer = Timer(_autoScanDelay, () {
      if (mounted && _mode == _LiveMode.detectingDevice) {
        _analyzeCurrentScene();
      }
    });
  }

  Future<void> _restartImageStream() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    try {
      await controller.startImageStream(_onCameraFrame);
    } catch (_) {}
  }

  void _checkStreamAlive() {
    if (!mounted ||
        _taskCompleted ||
        _isAnalyzing ||
        _mode != _LiveMode.handTrackingActive) {
      return;
    }
    if (DateTime.now().difference(_lastFrameAt) > const Duration(seconds: 3)) {
      _lastFrameAt = DateTime.now();
      _restartImageStream();
    }
  }

  Offset _sensorToUpright(Offset n) {
    final camera = _cameraController?.description;
    final degrees = kHandRotationOverride >= 0
        ? kHandRotationOverride
        : (camera?.sensorOrientation ?? 90);
    final x = n.dx;
    var y = n.dy;
    if (camera?.lensDirection == CameraLensDirection.front) y = 1 - y;
    switch (degrees % 360) {
      case 90:
        return Offset(1 - y, x);
      case 180:
        return Offset(1 - x, 1 - y);
      case 270:
        return Offset(y, 1 - x);
      default:
        return Offset(x, y);
    }
  }

  Offset _cameraToScreen(Offset n) {
    final view = _viewSize;
    final preview = _cameraController?.value.previewSize;
    if (view == null || preview == null || view.isEmpty) return n;

    final pw = preview.height;
    final ph = preview.width;
    final scale = math.max(view.width / pw, view.height / ph);
    final x = n.dx * pw * scale - (pw * scale - view.width) / 2;
    final y = n.dy * ph * scale - (ph * scale - view.height) / 2;
    return Offset(x / view.width, y / view.height);
  }

  Widget _buildCoverPreview() {
    final controller = _cameraController!;
    final preview = controller.value.previewSize;
    if (preview == null) return CameraPreview(controller);
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: preview.height,
          height: preview.width,
          child: CameraPreview(controller),
        ),
      ),
    );
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (!mounted || _taskCompleted) return;
    _lastFrameAt = DateTime.now();

    if (_mode != _LiveMode.handTrackingActive || _selectedTask == null) return;

    final now = DateTime.now();
    if (now.difference(_lastHandFrameAt) >= _handFrameInterval) {
      _lastHandFrameAt = now;
      final sensor = _cameraController?.description.sensorOrientation ?? 90;
      _aiService.processHandFrame(image, sensor);
    }

    if (_handVisible &&
        now.difference(_lastHandSeen) > const Duration(milliseconds: 600)) {
      _onHandResult(null);
    }
  }

  Future<Uint8List> _captureJpeg(CameraController controller) async {
    if (controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
    try {
      final shot = await controller.takePicture();
      final bytes = await shot.readAsBytes();
      try {
        await File(shot.path).delete();
      } catch (_) {}
      return bytes;
    } finally {
      if (mounted && !_taskCompleted) {
        try {
          await controller.startImageStream(_onCameraFrame);
        } catch (_) {}
      }
    }
  }

  Future<void> _analyzeCurrentScene() async {
    final controller = _cameraController;
    if (_isAnalyzing ||
        controller == null ||
        !controller.value.isInitialized ||
        _mode != _LiveMode.detectingDevice) {
      return;
    }
    if (!_aiService.hasApiKey) {
      setState(() {
        _statusMessage =
            'Falta la API key gratuita de Gemini (--dart-define=GEMINI_API_KEY=...).';
      });
      return;
    }

    _autoScanTimer?.cancel();
    setState(() {
      _isAnalyzing = true;
      _statusMessage = null;
    });
    HapticFeedback.selectionClick();

    try {
      final bytes = await _captureJpeg(controller);
      final device = await _aiService.analyzeDeviceImage(
        bytes,
        mapPoint: _cameraToScreen,
      );
      if (!mounted) return;
      setState(() {
        _detectedDevice = device;
        _mode = _LiveMode.taskOverlayReady;
      });
      HapticFeedback.mediumImpact();
    } on DeviceAnalysisException catch (e) {
      if (mounted) setState(() => _statusMessage = e.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusMessage = 'No se pudo analizar la imagen. Inténtalo de nuevo.';
        });
      }
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  void _resetHandTracking() {
    _previousDistanceToTarget = null;
    _proximityState = FingerProximityState.neutral;
    _dwellStart = null;
    _dwellProgress = 0;
    _handPoints = null;
    _handVisible = false;
    _fingerNormalizedPos = null;
  }

  void _selectTask(DeviceTaskOption task) {
    HapticFeedback.selectionClick();
    _lastFrameAt = DateTime.now();
    setState(() {
      _selectedTask = task;
      _currentButtonIndex = 0;
      _resetHandTracking();
      _mode = _LiveMode.handTrackingActive;
    });
  }

  void _backToTaskList() {
    setState(() {
      _selectedTask = null;
      _currentButtonIndex = 0;
      _resetHandTracking();
      _mode = _LiveMode.taskOverlayReady;
    });
  }

  void _resetToScanning() {
    setState(() {
      _detectedDevice = null;
      _selectedTask = null;
      _currentButtonIndex = 0;
      _statusMessage = null;
      _resetHandTracking();
      _mode = _LiveMode.detectingDevice;
    });
    _scheduleAutoScan();
  }

  void _onHandResult(List<Offset>? cameraPoints) {
    if (!mounted || _taskCompleted) return;

    if (cameraPoints == null) {
      final lost = DateTime.now().difference(_lastHandSeen) >
          const Duration(milliseconds: 600);
      if (lost && _handVisible) {
        setState(() {
          _handVisible = false;
          _handPoints = null;
          _dwellStart = null;
          _dwellProgress = 0;
          _proximityState = FingerProximityState.neutral;
        });
      }
      return;
    }

    _lastHandSeen = DateTime.now();
    final screenPoints =
        cameraPoints.map((p) => _cameraToScreen(_sensorToUpright(p))).toList();
    _handVisible = true;
    _handPoints = screenPoints;
    _updateFingerProximity(
      screenPoints[ElectricalDeviceAIService.fingertipLandmarkIndex],
    );
  }

  DeviceButtonTarget? _currentTargetButton() {
    final buttons = _selectedTask?.requiredButtons ?? const [];
    if (buttons.isEmpty) return null;
    if (_currentButtonIndex >= buttons.length) return buttons.last;
    return buttons[_currentButtonIndex];
  }

  void _updateFingerProximity(Offset fingerPos) {
    final target = _currentTargetButton();
    if (target == null || _taskCompleted) return;

    final dx = fingerPos.dx - target.normalizedCenter.dx;
    final dy = fingerPos.dy - target.normalizedCenter.dy;
    final distance = math.sqrt(dx * dx + dy * dy);

    FingerProximityState nextState;
    if (distance <= 0.11) {
      nextState = FingerProximityState.nearCorrect;
    } else if (_previousDistanceToTarget != null &&
        distance > _previousDistanceToTarget! + 0.015) {
      nextState = FingerProximityState.movingAway;
    } else {
      nextState = FingerProximityState.neutral;
    }
    _previousDistanceToTarget = distance;

    var reached = false;
    if (nextState == FingerProximityState.nearCorrect) {
      _dwellStart ??= DateTime.now();
      final elapsed = DateTime.now().difference(_dwellStart!);
      _dwellProgress =
          (elapsed.inMilliseconds / _dwellDuration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();
      reached = elapsed >= _dwellDuration;
    } else {
      _dwellStart = null;
      _dwellProgress = 0;
    }

    setState(() {
      _fingerNormalizedPos = fingerPos;
      _proximityState = nextState;
    });

    if (reached) _onTargetButtonReached();
  }

  void _onTargetButtonReached() {
    if (_taskCompleted) return;
    final buttons = _selectedTask?.requiredButtons ?? const [];
    _dwellStart = null;
    _dwellProgress = 0;
    if (_currentButtonIndex + 1 < buttons.length) {
      HapticFeedback.mediumImpact();
      setState(() {
        _currentButtonIndex++;
        _previousDistanceToTarget = null;
        _proximityState = FingerProximityState.neutral;
      });
    } else {
      _completeCurrentTask();
    }
  }

  void _completeCurrentTask() {
    final device = _detectedDevice;
    final task = _selectedTask;
    if (device == null || task == null || _taskCompleted) return;

    _taskCompleted = true;
    _watchdogTimer?.cancel();
    _completionTimer?.cancel();

    HapticFeedback.heavyImpact();
    _completionTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => TaskCompletedScreen(
            device: device,
            task: task,
          ),
        ),
      );
    });
  }

  Color _colorForProximity(FingerProximityState state) {
    switch (state) {
      case FingerProximityState.nearCorrect:
        return AppColors.success;
      case FingerProximityState.movingAway:
        return AppColors.danger;
      case FingerProximityState.neutral:
        return AppColors.electricBlue;
    }
  }

  String _handStatusText() {
    final label = _currentTargetButton()?.label ?? '';
    if (!_aiService.handTrackingAvailable) {
      return 'Detector de mano no disponible: toca $label en pantalla.';
    }
    if (!_handVisible) return 'Muestra tu mano frente a la cámara.';
    switch (_proximityState) {
      case FingerProximityState.nearCorrect:
        return 'Mantén el dedo sobre $label…';
      case FingerProximityState.movingAway:
        return 'Te alejas de $label. Acércate.';
      case FingerProximityState.neutral:
        return 'Guía tu dedo hacia $label.';
    }
  }

  Widget _buildDetectPanel() {
    final isError = !_isAnalyzing && _statusMessage != null;
    final message = _isAnalyzing
        ? 'Analizando el dispositivo con IA…'
        : (_statusMessage ??
            'Apunta la cámara al dispositivo y mantenlo quieto.');

    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A).withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isError ? AppColors.danger : AppColors.cyanAccent,
            width: 1.4,
          ),
        ),
        child: Row(
          children: [
            if (_isAnalyzing)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: AppColors.cyanAccent,
                ),
              )
            else
              Icon(
                isError
                    ? Icons.info_outline_rounded
                    : Icons.center_focus_strong_rounded,
                color: isError ? AppColors.danger : AppColors.cyanAccent,
                size: 20,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: (_isAnalyzing || !_isCameraInitialized)
                  ? null
                  : _analyzeCurrentScene,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.electricBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'Analizar',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHandPanel(DeviceTaskOption task) {
    final total = task.requiredButtons.length;
    final step = total == 0 ? 1 : (_currentButtonIndex + 1).clamp(1, total);
    final color = _colorForProximity(_proximityState);
    final instruction = task.stepInstructions.isNotEmpty
        ? task.stepInstructions[
            _currentButtonIndex.clamp(0, task.stepInstructions.length - 1)]
        : null;

    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A).withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: color, width: 1.5),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    task.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  'Paso $step de $total',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (instruction != null) ...[
              const SizedBox(height: 3),
              Text(
                instruction,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              _handStatusText(),
              style: TextStyle(
                color: color,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _dwellProgress,
                minHeight: 6,
                backgroundColor: Colors.white12,
                color: AppColors.success,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _backToTaskList,
                child: const Text('Cambiar tarea'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _autoScanTimer?.cancel();
    _watchdogTimer?.cancel();
    _completionTimer?.cancel();
    _cameraController?.dispose();
    _aiService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final device = _detectedDevice;
    final task = _selectedTask;

    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
            _viewSize = viewSize;
            return GestureDetector(
              onTapDown: (details) {
                if (_mode == _LiveMode.handTrackingActive &&
                    !_aiService.handTrackingAvailable) {
                  final norm = Offset(
                    (details.localPosition.dx / viewSize.width).clamp(0.0, 1.0),
                    (details.localPosition.dy / viewSize.height)
                        .clamp(0.0, 1.0),
                  );
                  _updateFingerProximity(norm);
                  final target = _currentTargetButton();
                  if (target != null) {
                    final dist = (norm - target.normalizedCenter).distance;
                    if (dist <= 0.14) {
                      _onTargetButtonReached();
                    }
                  }
                }
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _isCameraInitialized && _cameraController != null
                        ? _buildCoverPreview()
                        : Container(
                            decoration: const BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(0, -0.15),
                                radius: 1.15,
                                colors: [
                                  Color(0xFF17223B),
                                  Color(0xFF090D16),
                                ],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                device?.category == 'Cocina'
                                    ? Icons.microwave_rounded
                                    : device?.category == 'Tecnología'
                                        ? Icons.print_rounded
                                        : device?.category == 'Limpieza'
                                            ? Icons
                                                .local_laundry_service_rounded
                                            : Icons.electrical_services_rounded,
                                size: 200,
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                            ),
                          ),
                  ),
                  if (device != null && _mode != _LiveMode.handTrackingActive)
                    Positioned(
                      left: device.normalizedBounds.left * viewSize.width,
                      top: device.normalizedBounds.top * viewSize.height,
                      width: device.normalizedBounds.width * viewSize.width,
                      height: device.normalizedBounds.height * viewSize.height,
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: AppColors.electricBlue,
                              width: 3.5,
                            ),
                            color:
                                AppColors.electricBlue.withValues(alpha: 0.08),
                          ),
                          alignment: Alignment.topLeft,
                          padding: const EdgeInsets.all(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.electricBlue,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${device.name} • ${(device.confidence * 100).toInt()}%',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_mode == _LiveMode.handTrackingActive && task != null)
                    ..._buildHandAndButtonsOverlays(viewSize, task),
                  Positioned(
                    top: 12,
                    left: 16,
                    right: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton.filled(
                          onPressed: () => Navigator.of(context).pop(),
                          style: IconButton.styleFrom(
                            backgroundColor:
                                Colors.black.withValues(alpha: 0.55),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        if (_mode == _LiveMode.handTrackingActive)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B)
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _colorForProximity(_proximityState),
                                width: 1.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.pan_tool_alt_rounded,
                                  color: _colorForProximity(_proximityState),
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  !_aiService.handTrackingAvailable
                                      ? 'Modo táctil'
                                      : (_handVisible
                                          ? 'Mano detectada'
                                          : 'Muestra tu mano'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.videocam_rounded,
                                  color: AppColors.cyanAccent,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  device == null
                                      ? 'IA EN VIVO'
                                      : device.name.toUpperCase(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (device != null && _mode != _LiveMode.detectingDevice)
                          IconButton.filled(
                            onPressed: _resetToScanning,
                            style: IconButton.styleFrom(
                              backgroundColor:
                                  Colors.black.withValues(alpha: 0.55),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.refresh_rounded),
                          )
                        else
                          const SizedBox(width: 48),
                      ],
                    ),
                  ),
                  if (_mode == _LiveMode.detectingDevice) _buildDetectPanel(),
                  if (_mode == _LiveMode.taskOverlayReady && device != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 16,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface.withValues(alpha: 0.96),
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.auto_awesome_rounded,
                                  color: AppColors.electricBlue,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Tareas posibles para ${device.name}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Selecciona una tarea para activar guía de botones y mano:',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ...device.suggestedTasks.map(
                              (t) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: InkWell(
                                  onTap: () => _selectTask(t),
                                  borderRadius: BorderRadius.circular(16),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: AppColors.background,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: AppColors.border,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: AppColors.electricBlueSoft,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: const Icon(
                                            Icons.touch_app_rounded,
                                            color: AppColors.electricBlue,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                t.title,
                                                style: const TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppColors.textPrimary,
                                                ),
                                              ),
                                              Text(
                                                '${t.subtitle} • ${t.estimatedDuration}',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          size: 15,
                                          color: AppColors.electricBlue,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_mode == _LiveMode.handTrackingActive && task != null)
                    _buildHandPanel(task),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildHandAndButtonsOverlays(
    Size viewSize,
    DeviceTaskOption task,
  ) {
    final activeButton = _currentTargetButton();
    final activeColor = _colorForProximity(_proximityState);
    final handPx = _handPoints
        ?.map((p) => Offset(p.dx * viewSize.width, p.dy * viewSize.height))
        .toList();
    final tapFinger =
        (!_aiService.handTrackingAvailable && _fingerNormalizedPos != null)
            ? Offset(
                _fingerNormalizedPos!.dx * viewSize.width,
                _fingerNormalizedPos!.dy * viewSize.height,
              )
            : null;

    return [
      Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(
            painter: _HandSkeletonPainter(
              points: handPx,
              fingerTip: tapFinger,
              accentColor: _colorForProximity(_proximityState),
            ),
          ),
        ),
      ),
      ...task.requiredButtons.asMap().entries.map((entry) {
        final idx = entry.key;
        final btn = entry.value;
        final isTarget = activeButton?.id == btn.id;
        final highlightColor = isTarget ? activeColor : AppColors.electricBlue;

        final posX = (btn.normalizedCenter.dx * viewSize.width)
            .clamp(24.0, viewSize.width - 155.0);
        final posY = (btn.normalizedCenter.dy * viewSize.height)
            .clamp(70.0, viewSize.height - 170.0);

        return Positioned(
          left: posX,
          top: posY,
          child: IgnorePointer(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: highlightColor,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: highlightColor.withValues(alpha: 0.45),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${idx + 1}. ${btn.label}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        btn.functionDescription,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: highlightColor.withValues(alpha: 0.22),
                    border: Border.all(color: highlightColor, width: 3),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    ];
  }
}

class _HandSkeletonPainter extends CustomPainter {
  final List<Offset>? points;
  final Offset? fingerTip;
  final Color accentColor;

  const _HandSkeletonPainter({
    required this.points,
    required this.fingerTip,
    required this.accentColor,
  });

  static const List<List<int>> _bones = [
    [0, 1], [1, 2], [2, 3], [3, 4],
    [0, 5], [5, 6], [6, 7], [7, 8],
    [5, 9], [9, 10], [10, 11], [11, 12],
    [9, 13], [13, 14], [14, 15], [15, 16],
    [13, 17], [0, 17], [17, 18], [18, 19], [19, 20],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = accentColor
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final nodePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;

    final pts = points;
    if (pts != null && pts.length >= 21) {
      for (final bone in _bones) {
        canvas.drawLine(pts[bone[0]], pts[bone[1]], linePaint);
      }
      for (var i = 0; i < pts.length; i++) {
        final isTip = i == ElectricalDeviceAIService.fingertipLandmarkIndex;
        final radius = isTip ? 9.0 : 4.5;
        canvas.drawCircle(pts[i], radius, nodePaint);
        canvas.drawCircle(pts[i], radius, borderPaint);
      }
      return;
    }

    final tip = fingerTip;
    if (tip != null) {
      canvas.drawCircle(tip, 11, nodePaint);
      canvas.drawCircle(tip, 11, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _HandSkeletonPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.fingerTip != fingerTip ||
      oldDelegate.accentColor != accentColor;
}

// ============================================================================
// PANTALLA 5: FELICITACIÓN + GUARDADO OFFLINE EN LA CUENTA
// ============================================================================
class TaskCompletedScreen extends StatefulWidget {
  final RecognizedElectricalDevice device;
  final DeviceTaskOption task;

  const TaskCompletedScreen({
    super.key,
    required this.device,
    required this.task,
  });

  @override
  State<TaskCompletedScreen> createState() => _TaskCompletedScreenState();
}

class _TaskCompletedScreenState extends State<TaskCompletedScreen> {
  bool _isSaving = false;
  bool _isSaved = false;

  Future<void> _saveGuideForOfflineUse() async {
    if (_isSaving || _isSaved) return;
    setState(() => _isSaving = true);
    try {
      await AppStateStore.instance.saveCompletedTaskGuide(
        device: widget.device,
        task: widget.task,
      );
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _isSaved = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.success,
          content: Text(
            'Guardado en tu cuenta bajo "Guías guardadas sin internet".',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _returnHome() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            children: [
              const Spacer(),
              Container(
                width: 104,
                height: 104,
                decoration: const BoxDecoration(
                  color: AppColors.successSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.celebration_rounded,
                  size: 54,
                  color: AppColors.success,
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                '¡Felicidades!',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  letterSpacing: -0.7,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Completaste "${widget.task.title}" en ${widget.device.name}.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Instrucciones de esta tarea:',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ...widget.task.stepInstructions.asMap().entries.map(
                          (e) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '${e.key + 1}. ${e.value}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: _isSaved ? null : _saveGuideForOfflineUse,
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        _isSaved ? AppColors.success : AppColors.electricBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  icon: Icon(
                    _isSaved
                        ? Icons.offline_pin_rounded
                        : Icons.bookmark_add_rounded,
                  ),
                  label: Text(
                    _isSaving
                        ? 'Guardando guía...'
                        : _isSaved
                            ? 'Guardada sin internet'
                            : 'Guardar instrucciones sin internet',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton(
                  onPressed: _returnHome,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.border, width: 1.4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  child: const Text(
                    'Ir a inicio',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}