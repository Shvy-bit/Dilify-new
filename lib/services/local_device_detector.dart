import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';

const String kLocalModelAsset = 'assets/models/efficientnet_lite0.tflite';
const bool kCropForCloud = false;

class _DeviceKind {
  final String key;
  final String nameEs;
  final String category;
  final bool exact;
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
  for (final raw in labelText.toLowerCase().split(',')) {
    final part = raw.trim();
    if (part.isEmpty) continue;
    for (final kind in _kinds) {
      if (kind.matches(part)) return kind;
    }
  }
  return null;
}

class LocalDeviceCandidate {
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

class TrackedBoxUpdate {
  /// Caja normalizada (0..1) en coordenadas verticales de cámara.
  final Rect box;
  final int? trackingId;

  const TrackedBoxUpdate({
    required this.box,
    required this.trackingId,
  });
}

class LocalDeviceDetector {
  ObjectDetector? _detector;
  ObjectDetector? _photoDetector;
  Uint8List? _nv21Buffer;

  bool get isReady => _detector != null;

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
      try {
        // Mismo modelo, pero en modo imagen fija para analizar la foto.
        _photoDetector = ObjectDetector(
          options: LocalObjectDetectorOptions(
            mode: DetectionMode.single,
            modelPath: modelPath,
            classifyObjects: true,
            multipleObjects: true,
            confidenceThreshold: 0.25,
            maximumLabelsPerObject: 5,
          ),
        );
      } catch (_) {
        _photoDetector = null;
      }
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

    final rotated = !Platform.isIOS && (sensorOrientation % 180 == 90);
    final uprightW = (rotated ? image.height : image.width).toDouble();
    final uprightH = (rotated ? image.width : image.height).toDouble();
    return _toCandidates(objects, uprightW, uprightH);
  }

  /// Analiza una foto ya tomada (ruta de archivo). [width] y [height] son las
  /// medidas de la imagen derecha (con la orientación EXIF ya aplicada).
  Future<List<LocalDeviceCandidate>> detectInPhoto(
    String path, {
    required double width,
    required double height,
  }) async {
    final detector = _photoDetector;
    if (detector == null || width <= 0 || height <= 0) return const [];
    try {
      final objects = await detector.processImage(InputImage.fromFilePath(path));
      return _toCandidates(objects, width, height);
    } catch (_) {
      return const [];
    }
  }

  List<LocalDeviceCandidate> _toCandidates(
    List<DetectedObject> objects,
    double uprightW,
    double uprightH,
  ) {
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

  /// Sigue el objeto ya identificado por ML Kit usando su [preferredTrackingId]
  /// (o máxima solapación IoU con [lastKnownBox]) para mantener los botones
  /// pegados al dispositivo sin depender de etiquetas en cada frame.
  Future<TrackedBoxUpdate?> trackDeviceBox(
    CameraImage image,
    int sensorOrientation, {
    int? preferredTrackingId,
    required Rect lastKnownBox,
  }) async {
    final detector = _detector;
    if (detector == null) return null;
    final input = _toInputImage(image, sensorOrientation);
    if (input == null) return null;

    final objects = await detector.processImage(input);
    if (objects.isEmpty) return null;

    final rotated = !Platform.isIOS && (sensorOrientation % 180 == 90);
    final uprightW = (rotated ? image.height : image.width).toDouble();
    final uprightH = (rotated ? image.width : image.height).toDouble();

    Rect? bestBox;
    int? bestId;
    var bestScore = 0.0;

    for (final obj in objects) {
      final b = obj.boundingBox;
      final box = Rect.fromLTRB(
        (b.left / uprightW).clamp(0.0, 1.0).toDouble(),
        (b.top / uprightH).clamp(0.0, 1.0).toDouble(),
        (b.right / uprightW).clamp(0.0, 1.0).toDouble(),
        (b.bottom / uprightH).clamp(0.0, 1.0).toDouble(),
      );
      if (box.width < 0.05 || box.height < 0.05) continue;

      final iou = _boxIou(box, lastKnownBox);
      if (preferredTrackingId != null &&
          obj.trackingId == preferredTrackingId &&
          iou >= 0.12) {
        return TrackedBoxUpdate(box: box, trackingId: obj.trackingId);
      }

      final hasDeviceLabel = obj.labels.any((l) => _matchKind(l.text) != null);
      final score = iou + (hasDeviceLabel ? 0.12 : 0.0);
      if (iou >= 0.28 && score > bestScore) {
        bestScore = score;
        bestBox = box;
        bestId = obj.trackingId;
      }
    }

    if (bestBox == null) return null;
    return TrackedBoxUpdate(box: bestBox, trackingId: bestId);
  }

  static double _boxIou(Rect a, Rect b) {
    final inter = a.intersect(b);
    if (inter.width <= 0 || inter.height <= 0) return 0;
    final interArea = inter.width * inter.height;
    final union = a.width * a.height + b.width * b.height - interArea;
    return union <= 0 ? 0 : interArea / math.max(union, 1e-9);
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

  Uint8List _yuv420ToNv21(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final needed = width * height + 2 * (width ~/ 2) * (height ~/ 2);
    var out = _nv21Buffer;
    if (out == null || out.length != needed) {
      out = Uint8List(needed);
      _nv21Buffer = out;
    }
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
    final halfW = width ~/ 2;
    final halfH = height ~/ 2;
    for (var r = 0; r < halfH; r++) {
      final rowStart = r * uvStride;
      for (var c = 0; c < halfW; c++) {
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
    try {
      await _photoDetector?.close();
    } catch (_) {}
    _photoDetector = null;
    _nv21Buffer = null;
  }
}

class TrackedDeviceCandidate {
  static const int stableHits = 4;
  static const double displayMargin = 0.10;
  static const double cropMargin = 0.22;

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