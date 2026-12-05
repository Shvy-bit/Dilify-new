import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/dilify_models.dart';
import 'guide_database.dart';

/// Capa de datos de las guías guardadas. El resto de la app (AppStateStore)
/// solo habla con este repositorio y no sabe si abajo hay SQLite u otra cosa.
class GuideRepository {
  GuideRepository._({GuideDao? dao}) : _dao = dao ?? GuideDao();
  static final GuideRepository instance = GuideRepository._();

  static const String _legacyPrefix = 'dilify_saved_offline_guides_v2_';

  final GuideDao _dao;

  Future<List<SavedOfflineGuide>> loadForUser(String uid) async {
    await _migrateLegacyIfNeeded(uid);
    return _dao.getByOwner(uid);
  }

  Future<void> replaceForUser(
    String uid,
    List<SavedOfflineGuide> guides,
  ) async {
    try {
      await _dao.replaceAllForOwner(uid, guides);
    } catch (_) {
      // Un fallo de disco no debe tumbar la pantalla; la lista en memoria
      // sigue funcionando y se reintenta en el siguiente guardado.
    }
  }

  Future<void> deleteForUser(String uid) => _dao.deleteByOwner(uid);

  /// Pasa una sola vez las guías que antes se guardaban en
  /// SharedPreferences a la base de datos, sin perder lo que ya tenía el
  /// usuario.
  Future<void> _migrateLegacyIfNeeded(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_legacyPrefix$uid';
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return;

      if (await _dao.countByOwner(uid) == 0) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final guides = decoded
            .map((e) => SavedOfflineGuide.fromJson(e as Map<String, dynamic>))
            .where((g) => g.ownerUid.isEmpty || g.ownerUid == uid)
            .map(
              (g) => SavedOfflineGuide(
                id: g.id,
                ownerUid: uid,
                deviceName: g.deviceName,
                category: g.category,
                iconCodePoint: g.iconCodePoint,
                task: g.task,
                savedAt: g.savedAt,
                usageCount: g.usageCount,
              ),
            )
            .toList();
        await _dao.replaceAllForOwner(uid, guides);
      }
      await prefs.remove(key);
    } catch (_) {
      // Si algo falla, el dato antiguo se conserva y se reintenta luego.
    }
  }
}
