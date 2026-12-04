import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

class _AnchorPatch {
  final double refX;
  final double refY;
  double curX;
  double curY;

  _AnchorPatch({
    required this.refX,
    required this.refY,
  })  : curX = refX,
        curY = refY;
}

class SceneMotionTracker {
  static const int _gridW = 96;
  static const int _gridH = 128;
  static const int _patchRadius = 4;
  static const int _searchRadius = 11;

  Uint8List? _anchorLuma;
  List<_AnchorPatch> _patches = [];
  Offset _anchorCenter = const Offset(0.5, 0.5);
  Offset _smoothedCenter = const Offset(0.5, 0.5);
  double _smoothedScale = 1.0;
  bool _hasAnchor = false;
  bool _needsAnchorCapture = false;
  Rect _pendingScreenBounds = const Rect.fromLTWH(0.2, 0.2, 0.6, 0.5);

  bool get isTracking => _hasAnchor;

  void armAnchorCapture(Rect screenBounds) {
    _pendingScreenBounds = screenBounds;
    _needsAnchorCapture = true;
    _hasAnchor = false;
    _patches = [];
    _anchorLuma = null;
  }

  void clear() {
    _hasAnchor = false;
    _needsAnchorCapture = false;
    _patches = [];
    _anchorLuma = null;
    _smoothedScale = 1.0;
  }

  Offset transformPoint(Offset initialScreenNorm) {
    if (!_hasAnchor) return initialScreenNorm;
    final dx = (initialScreenNorm.dx - _anchorCenter.dx) * _smoothedScale;
    final dy = (initialScreenNorm.dy - _anchorCenter.dy) * _smoothedScale;
    return Offset(
      (_smoothedCenter.dx + dx).clamp(0.02, 0.98),
      (_smoothedCenter.dy + dy).clamp(0.05, 0.94),
    );
  }

  Rect transformRect(Rect initialScreenRect) {
    if (!_hasAnchor) return initialScreenRect;
    final tl = transformPoint(initialScreenRect.topLeft);
    final br = transformPoint(initialScreenRect.bottomRight);
    return Rect.fromLTRB(
      tl.dx.clamp(0.0, 1.0),
      tl.dy.clamp(0.0, 1.0),
      br.dx.clamp(0.0, 1.0),
      br.dy.clamp(0.0, 1.0),
    );
  }

  bool processFrame({
    required CameraImage image,
    required int sensorOrientation,
    required bool isFrontCamera,
    required Offset Function(Offset uprightNorm) uprightToScreen,
    required Offset Function(Offset screenNorm) screenToUpright,
  }) {
    if (!_needsAnchorCapture && !_hasAnchor) return false;

    final luma = _extractUprightLuma(
      image: image,
      sensorOrientation: sensorOrientation,
      isFrontCamera: isFrontCamera,
    );
    if (luma == null) return false;

    if (_needsAnchorCapture) {
      _initializeAnchor(luma, _pendingScreenBounds, screenToUpright);
      _needsAnchorCapture = false;
      return true;
    }

    final ref = _anchorLuma;
    if (ref == null || _patches.isEmpty) return false;

    final displacementsX = <double>[];
    final displacementsY = <double>[];
    final validNewPositions = <Offset>[];
    final validRefPositions = <Offset>[];

    const minCoordX = _patchRadius + _searchRadius;
    const maxCoordX = _gridW - 1 - _patchRadius - _searchRadius;
    const minCoordY = _patchRadius + _searchRadius;
    const maxCoordY = _gridH - 1 - _patchRadius - _searchRadius;

    for (final patch in _patches) {
      final rx = patch.refX.round().clamp(_patchRadius, _gridW - 1 - _patchRadius);
      final ry = patch.refY.round().clamp(_patchRadius, _gridH - 1 - _patchRadius);
      final cx = patch.curX.round().clamp(minCoordX, maxCoordX);
      final cy = patch.curY.round().clamp(minCoordY, maxCoordY);

      var bestSad = 1 << 30;
      var bestX = cx;
      var bestY = cy;

      for (var sy = -_searchRadius; sy <= _searchRadius; sy += 2) {
        for (var sx = -_searchRadius; sx <= _searchRadius; sx += 2) {
          final sad = _computeSad(ref, luma, rx, ry, cx + sx, cy + sy);
          if (sad < bestSad) {
            bestSad = sad;
            bestX = cx + sx;
            bestY = cy + sy;
          }
        }
      }

      for (var sy = -1; sy <= 1; sy++) {
        for (var sx = -1; sx <= 1; sx++) {
          final candX = (bestX + sx).clamp(minCoordX, maxCoordX);
          final candY = (bestY + sy).clamp(minCoordY, maxCoordY);
          final sad = _computeSad(ref, luma, rx, ry, candX, candY);
          if (sad < bestSad) {
            bestSad = sad;
            bestX = candX;
            bestY = candY;
          }
        }
      }

      const patchArea = (2 * _patchRadius + 1) * (2 * _patchRadius + 1);
      if (bestSad / patchArea < 42.0) {
        patch.curX = bestX.toDouble();
        patch.curY = bestY.toDouble();
        displacementsX.add((bestX - rx) / _gridW);
        displacementsY.add((bestY - ry) / _gridH);
        validRefPositions.add(Offset(rx / _gridW, ry / _gridH));
        validNewPositions.add(Offset(bestX / _gridW, bestY / _gridH));
      }
    }

    if (displacementsX.length < 3) return false;

    final medDx = _median(displacementsX);
    final medDy = _median(displacementsY);

    final uprightAnchorCenter = screenToUpright(_anchorCenter);
    final uprightNewCenter = Offset(
      (uprightAnchorCenter.dx + medDx).clamp(0.05, 0.95),
      (uprightAnchorCenter.dy + medDy).clamp(0.05, 0.95),
    );
    final targetScreenCenter = uprightToScreen(uprightNewCenter);

    final refCentroid = _centroid(validRefPositions);
    final newCentroid = _centroid(validNewPositions);
    final scaleSamples = <double>[];
    for (var i = 0; i < validRefPositions.length; i++) {
      final refDist = (validRefPositions[i] - refCentroid).distance;
      if (refDist > 0.04) {
        final newDist = (validNewPositions[i] - newCentroid).distance;
        scaleSamples.add((newDist / refDist).clamp(0.65, 1.65));
      }
    }
    final targetScale =
        scaleSamples.isNotEmpty ? _median(scaleSamples) : _smoothedScale;

    const alpha = 0.38;
    _smoothedCenter = Offset(
      _smoothedCenter.dx + (targetScreenCenter.dx - _smoothedCenter.dx) * alpha,
      _smoothedCenter.dy + (targetScreenCenter.dy - _smoothedCenter.dy) * alpha,
    );
    _smoothedScale += (targetScale - _smoothedScale) * alpha;
    return true;
  }

  void _initializeAnchor(
    Uint8List luma,
    Rect screenBounds,
    Offset Function(Offset screenNorm) screenToUpright,
  ) {
    _anchorLuma = luma;
    _anchorCenter = screenBounds.center;
    _smoothedCenter = _anchorCenter;
    _smoothedScale = 1.0;

    final uprightTL = screenToUpright(screenBounds.topLeft);
    final uprightBR = screenToUpright(screenBounds.bottomRight);
    final left = math.min(uprightTL.dx, uprightBR.dx).clamp(0.12, 0.82);
    final right = math.max(uprightTL.dx, uprightBR.dx).clamp(left + 0.08, 0.88);
    final top = math.min(uprightTL.dy, uprightBR.dy).clamp(0.12, 0.82);
    final bottom = math.max(uprightTL.dy, uprightBR.dy).clamp(top + 0.08, 0.88);

    final patches = <_AnchorPatch>[];
    for (final fy in [0.22, 0.50, 0.78]) {
      for (final fx in [0.22, 0.50, 0.78]) {
        final ux = left + (right - left) * fx;
        final uy = top + (bottom - top) * fy;
        patches.add(
          _AnchorPatch(
            refX: (ux * _gridW).clamp(
              (_patchRadius + 2).toDouble(),
              (_gridW - 1 - _patchRadius - 2).toDouble(),
            ),
            refY: (uy * _gridH).clamp(
              (_patchRadius + 2).toDouble(),
              (_gridH - 1 - _patchRadius - 2).toDouble(),
            ),
          ),
        );
      }
    }
    _patches = patches;
    _hasAnchor = true;
  }

  int _computeSad(
    Uint8List ref,
    Uint8List cur,
    int rx,
    int ry,
    int cx,
    int cy,
  ) {
    var sad = 0;
    for (var dy = -_patchRadius; dy <= _patchRadius; dy++) {
      final refRow = (ry + dy) * _gridW;
      final curRow = (cy + dy) * _gridW;
      for (var dx = -_patchRadius; dx <= _patchRadius; dx++) {
        final diff = ref[refRow + rx + dx] - cur[curRow + cx + dx];
        sad += diff < 0 ? -diff : diff;
      }
    }
    return sad;
  }

  Uint8List? _extractUprightLuma({
    required CameraImage image,
    required int sensorOrientation,
    required bool isFrontCamera,
  }) {
    if (image.planes.isEmpty) return null;
    final plane = image.planes[0];
    final bytes = plane.bytes;
    final srcW = image.width;
    final srcH = image.height;
    if (srcW <= 0 || srcH <= 0 || bytes.isEmpty) return null;

    final stride = plane.bytesPerRow;
    final isBgra = image.format.group == ImageFormatGroup.bgra8888;
    final bpp = isBgra ? 4 : (plane.bytesPerPixel ?? 1);
    final lumaOffset = isBgra ? 1 : 0;
    final maxIdx = bytes.length - 1;

    final out = Uint8List(_gridW * _gridH);
    final deg = sensorOrientation % 360;

    for (var gy = 0; gy < _gridH; gy++) {
      final uy = (gy + 0.5) / _gridH;
      final rowOffset = gy * _gridW;
      for (var gx = 0; gx < _gridW; gx++) {
        final ux = (gx + 0.5) / _gridW;

        double sx;
        double sy;
        switch (deg) {
          case 90:
            sx = uy;
            sy = 1.0 - ux;
            break;
          case 180:
            sx = 1.0 - ux;
            sy = 1.0 - uy;
            break;
          case 270:
            sx = 1.0 - uy;
            sy = ux;
            break;
          default:
            sx = ux;
            sy = uy;
            break;
        }
        if (isFrontCamera) sy = 1.0 - sy;

        final px = (sx * srcW).floor().clamp(0, srcW - 1);
        final py = (sy * srcH).floor().clamp(0, srcH - 1);
        final idx = (py * stride + px * bpp + lumaOffset).clamp(0, maxIdx);
        out[rowOffset + gx] = bytes[idx];
      }
    }
    return out;
  }

  double _median(List<double> values) {
    final sorted = List<double>.from(values)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) * 0.5;
  }

  Offset _centroid(List<Offset> pts) {
    var sx = 0.0;
    var sy = 0.0;
    for (final p in pts) {
      sx += p.dx;
      sy += p.dy;
    }
    return Offset(sx / pts.length, sy / pts.length);
  }
}