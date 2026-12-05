import 'package:flutter_tts/flutter_tts.dart';

/// Lee en voz alta las instrucciones paso a paso (Text-to-Speech nativo:
/// en Android usa el motor TextToSpeech del sistema, en iOS AVSpeech).
///
/// No depende de ninguna pantalla: cualquier parte de la app puede usarlo.
class VoiceGuideService {
  VoiceGuideService({this.language = 'es-ES', this.speechRate = 0.5});

  final String language;
  final double speechRate;

  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  bool _enabled = true;
  String? _lastSpoken;

  /// `true` si la voz está activada (el usuario puede silenciarla).
  bool get enabled => _enabled;

  Future<void> _ensureReady() async {
    if (_ready) return;
    try {
      await _tts.setLanguage(language);
      await _tts.setSpeechRate(speechRate);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _ready = true;
    } catch (_) {
      // Sin motor de voz disponible: la guía sigue funcionando en texto.
    }
  }

  /// Activa o desactiva la voz. Al desactivar corta lo que esté sonando.
  Future<void> setEnabled(bool value) async {
    _enabled = value;
    if (!value) {
      await stop();
    } else {
      _lastSpoken = null;
    }
  }

  /// Dice [text]. Interrumpe lo anterior y no repite el mismo texto seguido.
  Future<void> speak(String text) async {
    final clean = text.trim();
    if (!_enabled || clean.isEmpty || clean == _lastSpoken) return;
    await _ensureReady();
    if (!_ready) return;
    _lastSpoken = clean;
    try {
      await _tts.stop();
      await _tts.speak(clean);
    } catch (_) {}
  }

  /// Corta la voz y permite repetir la misma instrucción más adelante.
  Future<void> stop() async {
    _lastSpoken = null;
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stop();
  }
}
