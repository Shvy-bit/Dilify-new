import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/dilify_models.dart';
import '../services/google_auth_service.dart';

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

  String? get _activeAccountUid {
    if (Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null) {
      return FirebaseAuth.instance.currentUser!.uid;
    }
    return _currentUser?.uid;
  }

  String _storageKeyForUid(String uid) => '$_guidesPrefix$uid';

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