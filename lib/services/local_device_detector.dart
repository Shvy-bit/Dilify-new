import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';

/// Modelo local (sin internet). Descárgalo y colócalo en esta ruta; mira
/// assets/models/LEEME.txt para el enlace y los pasos.
const String kLocalModelAsset = 'assets/models/efficientnet_lite0.tflite';

/// false (por defecto) = el modelo local solo dibuja y elige la caja; a la nube
///   se envía la foto COMPLETA con la zona aproximada del aparato en el texto.
/// true = además se recorta la foto a la caja y solo se envía el recorte.
const bool kCropForCloud = false;

// ---------------------------------------------------------------------------
// Qué etiquetas del modelo cuentan como "dispositivo" y cómo se llaman en la app
// ---------------------------------------------------------------------------
class _DeviceKind {
  final String key; // etiqueta en inglés tal como la devuelve el modelo
  final String nameEs;
  final String category; // Cocina | Limpieza | Tecnología | Hogar
  final bool exact; // true = la etiqueta debe ser exactamente esa palabra
  final RegExp? pattern;

  _DeviceKind(this.key, this.nameEs, this.category, {this.exact = false})
      : pattern = exact ? null : RegExp('\\b${RegExp.escape(key)}\\b');

  bool matches(String part) =>
      exact ? part == key : (pattern?.hasMatch(part) ?? false);
}

final List<_DeviceKind> _kinds = [
  // Limpieza y hogar
  _DeviceKind('washing machine', 'Lavadora', 'Limpieza'),
  _DeviceKind('washer', 'Lavadora', 'Limpieza'),
  _DeviceKind('dishwasher', 'Lavavajillas', 'Cocina'),
  _DeviceKind('vacuum', 'Aspiradora', 'Limpieza'),
  _DeviceKind('iron', 'Plancha', 'Limpieza', exact: true),
  _DeviceKind('sewing machine', 'Máquina de coser', 'Hogar'),
  _DeviceKind('space heater', 'Calefactor', 'Hogar'),
  _DeviceKind('electric fan', 'Ventilador', 'Hogar'),
  _DeviceKind('hand blower', 'Secador de pelo', 'Hogar'),
  // Cocina
  _DeviceKind('microwave', 'Microondas', 'Cocina'),
  _DeviceKind('refrigerator', 'Refrigerador', 'Cocina'),
  _DeviceKind('toaster', 'Tostadora', 'Cocina'),
  _DeviceKind('waffle iron', 'Wafflera', 'Cocina'),
  _DeviceKind('espresso maker', 'Cafetera', 'Cocina'),
  _DeviceKind('coffeepot', 'Cafetera', 'Cocina'),
  _DeviceKind('coffee maker', 'Cafetera', 'Cocina'),
  _DeviceKind('crock pot', 'Olla de cocción lenta', 'Cocina'),
  _DeviceKind('stove', 'Cocina / estufa', 'Cocina'),
  // Tecnología
  _DeviceKind('television', 'Televisor', 'Tecnología'),
  _DeviceKind('monitor', 'Monitor', 'Tecnología', exact: true),
  _DeviceKind('printer', 'Impresora', 'Tecnología'),
  _DeviceKind('laptop', 'Laptop', 'Tecnología'),
  _DeviceKind('notebook', 'Laptop', 'Tecnología'),
  _DeviceKind('desktop computer', 'Computadora', 'Tecnología'),
  _DeviceKind('modem', 'Módem / router', 'Tecnología'),
  _DeviceKind('projector', 'Proyector', 'Tecnología'),
  _DeviceKind('loudspeaker', 'Parlante', 'Tecnología'),
  _DeviceKind('radio', 'Radio', 'Tecnología', exact: true),
  _DeviceKind('cellular telephone', 'Teléfono móvil', 'Tecnología'),
  _DeviceKind('remote control', 'Control remoto', 'Tecnología'),
  _DeviceKind('cd player', 'Reproductor de CD', 'Tecnología'),
  _DeviceKind('cassette player', 'Reproductor de casetes', 'Tecnología'),
];

_DeviceKind? _matchKind(String labelText) {
  // Algunas listas de ImageNet traen sinónimos separados por comas.
  for (final raw in labelText.toLowerCase().split(',')) {
    final part = raw.trim();
    if (part.isEmpty) continue;
    for (final kind in _kinds) {
      if (kind.matches(part)) return kind;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Resultado de un fotograma
// ---------------------------------------------------------------------------
class LocalDeviceCandidate {
  /// Caja normalizada (0..1) sobre la imagen de la cámara ya en vertical.
  final Rect box;
  final String nameEs;
  final String category;
  final double confidence;
  final int? trackingId;

  const LocalDeviceCandidate({
    required this.box,
    required this.nameEs,
    required this.category,
    required this.confidence,
    required this.trackingId,
  });
}

// ---------------------------------------------------------------------------
// Detector local: localizador de ML Kit + clasificador ImageNet (EfficientNet)
// ---------------------------------------------------------------------------
class LocalDeviceDetector {
  ObjectDetector? _detector;

  bool get isReady => _detector != null;

  /// Devuelve false si falta el modelo en assets o ML Kit no pudo cargarlo; la
  /// pantalla entonces cae al análisis de imagen completa con la IA en la nube.
  Future<bool> initialize() async {
    try {
      final modelPath = await _copyAssetToFile(kLocalModelAsset);
      final options = LocalObjectDetectorOptions(
        mode: DetectionMode.stream,
        modelPath: modelPath,
        classifyObjects: true,
        multipleObjects: true,
        confidenceThreshold: 0.25,
        maximumLabelsPerObject: 5,
      );
      _detector = ObjectDetector(options: options);
      return true;
    } catch (_) {
      _detector = null;
      return false;
    }
  }

  Future<String> _copyAssetToFile(String asset) async {
    final file = File('${Directory.systemTemp.path}/${asset.split('/').last}');
    if (!await file.exists()) {
      final data = await rootBundle.load(asset);
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    return file.path;
  }

  Future<List<LocalDeviceCandidate>> detect(
    CameraImage image,
    int sensorOrientation,
  ) async {
    final detector = _detector;
    if (detector == null) return const [];
    final input = _toInputImage(image, sensorOrientation);
    if (input == null) return const [];

    final objects = await detector.processImage(input);

    final rotated = !Platform.isIOS &&
        (sensorOrientation % 180 == 90); // 90 o 270: ancho y alto se invierten
    final uprightW = (rotated ? image.height : image.width).toDouble();
    final uprightH = (rotated ? image.width : image.height).toDouble();

    final found = <LocalDeviceCandidate>[];
    for (final obj in objects) {
      _DeviceKind? bestKind;
      var bestConfidence = 0.0;
      for (final label in obj.labels) {
        final kind = _matchKind(label.text);
        if (kind != null && label.confidence > bestConfidence) {
          bestKind = kind;
          bestConfidence = label.confidence;
        }
      }
      if (bestKind == null) continue;

      final b = obj.boundingBox;
      final box = Rect.fromLTRB(
        (b.left / uprightW).clamp(0.0, 1.0).toDouble(),
        (b.top / uprightH).clamp(0.0, 1.0).toDouble(),
        (b.right / uprightW).clamp(0.0, 1.0).toDouble(),
        (b.bottom / uprightH).clamp(0.0, 1.0).toDouble(),
      );
      if (box.width < 0.04 || box.height < 0.04) continue;

      found.add(
        LocalDeviceCandidate(
          box: box,
          nameEs: bestKind.nameEs,
          category: bestKind.category,
          confidence: bestConfidence,
          trackingId: obj.trackingId,
        ),
      );
    }
    return found;
  }

  InputImage? _toInputImage(CameraImage image, int sensorOrientation) {
    if (image.planes.isEmpty) return null;

    final InputImageRotation rotation;
    switch (sensorOrientation % 360) {
      case 90:
        rotation = InputImageRotation.rotation90deg;
        break;
      case 180:
        rotation = InputImageRotation.rotation180deg;
        break;
      case 270:
        rotation = InputImageRotation.rotation270deg;
        break;
      default:
        rotation = InputImageRotation.rotation0deg;
        break;
    }

    if (Platform.isIOS) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    // Android: la cámara entrega YUV420 (lo que necesita hand_landmarker) y
    // ML Kit pide NV21, así que se convierte aquí.
    if (image.planes.length < 3) return null;
    final nv21 = _yuv420ToNv21(image);
    return InputImage.fromBytes(
      bytes: nv21,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: image.width,
      ),
    );
  }

  static Uint8List _yuv420ToNv21(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final out = Uint8List(width * height + 2 * (width ~/ 2) * (height ~/ 2));
    var o = 0;

    final yBytes = yPlane.bytes;
    final yStride = yPlane.bytesPerRow;
    if (yStride == width) {
      out.setRange(0, width * height, yBytes);
      o = width * height;
    } else {
      for (var r = 0; r < height; r++) {
        out.setRange(o, o + width, yBytes, r * yStride);
        o += width;
      }
    }

    final uBytes = uPlane.bytes;
    final vBytes = vPlane.bytes;
    final uvStride = uPlane.bytesPerRow;
    final uvPixelStride = uPlane.bytesPerPixel ?? 1;
    for (var r = 0; r < height ~/ 2; r++) {
      final rowStart = r * uvStride;
      for (var c = 0; c < width ~/ 2; c++) {
        final i = rowStart + c * uvPixelStride;
        out[o++] = vBytes[i];
        out[o++] = uBytes[i];
      }
    }
    return out;
  }

  Future<void> dispose() async {
    try {
      await _detector?.close();
    } catch (_) {}
    _detector = null;
  }
}

// ---------------------------------------------------------------------------
// Estabilización: suaviza las cajas, las mantiene unos instantes y deja un
// margen para que el movimiento de la mano no haga parpadear el resaltado.
// ---------------------------------------------------------------------------
class TrackedDeviceCandidate {
  static const int stableHits = 4;
  static const double displayMargin = 0.10; // resaltado
  static const double cropMargin = 0.22; // recorte que se envía a la nube

  final int id;
  int? trackingId;
  Rect box;
  String nameEs;
  String category;
  double confidence;
  int hits;
  DateTime lastSeen;

  TrackedDeviceCandidate({
    required this.id,
    required this.trackingId,
    required this.box,
    required this.nameEs,
    required this.category,
    required this.confidence,
    required this.lastSeen,
  }) : hits = 1;

  bool get isStable => hits >= stableHits;
  Rect get displayBox => _inflate(box, displayMargin);
  Rect get cropBox => _inflate(box, cropMargin);
  double get score => box.width * box.height * confidence;

  static Rect _inflate(Rect r, double factor) {
    final dx = r.width * factor;
    final dy = r.height * factor;
    return Rect.fromLTRB(
      (r.left - dx).clamp(0.0, 1.0).toDouble(),
      (r.top - dy).clamp(0.0, 1.0).toDouble(),
      (r.right + dx).clamp(0.0, 1.0).toDouble(),
      (r.bottom + dy).clamp(0.0, 1.0).toDouble(),
    );
  }
}

class DeviceCandidateTracker {
  static const Duration _holdTime = Duration(milliseconds: 700);
  static const double _smoothing = 0.4;

  final List<TrackedDeviceCandidate> _tracks = [];
  int _nextId = 1;

  void reset() => _tracks.clear();

  List<TrackedDeviceCandidate> update(List<LocalDeviceCandidate> found) {
    final now = DateTime.now();
    final used = <TrackedDeviceCandidate>{};

    // Quita cajas duplicadas del mismo aparato (se queda la más segura).
    final sorted = [...found]
      ..sort((a, b) => b.confidence.compareTo(a.confidence));
    final unique = <LocalDeviceCandidate>[];
    for (final f in sorted) {
      if (!unique.any((u) => _iou(u.box, f.box) > 0.6)) unique.add(f);
    }

    for (final f in unique) {
      TrackedDeviceCandidate? match;
      if (f.trackingId != null) {
        for (final t in _tracks) {
          if (t.trackingId == f.trackingId && !used.contains(t)) {
            match = t;
            break;
          }
        }
      }
      if (match == null) {
        var bestIou = 0.25;
        for (final t in _tracks) {
          if (used.contains(t)) continue;
          final iou = _iou(t.box, f.box);
          if (iou > bestIou) {
            bestIou = iou;
            match = t;
          }
        }
      }

      if (match == null) {
        final created = TrackedDeviceCandidate(
          id: _nextId++,
          trackingId: f.trackingId,
          box: f.box,
          nameEs: f.nameEs,
          category: f.category,
          confidence: f.confidence,
          lastSeen: now,
        );
        _tracks.add(created);
        used.add(created);
      } else {
        match.box = Rect.lerp(match.box, f.box, _smoothing) ?? f.box;
        match.trackingId = f.trackingId ?? match.trackingId;
        if (f.confidence >= match.confidence * 0.8) {
          match.nameEs = f.nameEs;
          match.category = f.category;
        }
        match.confidence = match.confidence * 0.6 + f.confidence * 0.4;
        match.hits++;
        match.lastSeen = now;
        used.add(match);
      }
    }

    _tracks.removeWhere((t) => now.difference(t.lastSeen) > _holdTime);
    return List.unmodifiable(_tracks);
  }

  static double _iou(Rect a, Rect b) {
    final inter = a.intersect(b);
    if (inter.width <= 0 || inter.height <= 0) return 0;
    final interArea = inter.width * inter.height;
    final union = a.width * a.height + b.width * b.height - interArea;
    return union <= 0 ? 0 : interArea / math.max(union, 1e-9);
  }
}
