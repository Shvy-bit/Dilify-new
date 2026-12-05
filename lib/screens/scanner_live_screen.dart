import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/dilify_models.dart';
import '../services/electrical_device_ai_service.dart';
import '../services/local_device_detector.dart';
import '../services/scene_motion_tracker.dart';
import '../services/voice_guide_service.dart';
import '../theme/app_colors.dart';
import 'task_completed_screen.dart';

enum _LiveMode {
  detectingDevice,
  taskOverlayReady,
  handTrackingActive,
}

class _CloudImage {
  final Uint8List bytes;
  final String mimeType;

  /// Región de la cámara (0..1, imagen en vertical) que cubre esta imagen.
  final Rect region;

  const _CloudImage(this.bytes, this.mimeType, this.region);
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
    with WidgetsBindingObserver {
  static const Duration _dwellDuration = Duration(milliseconds: 800);
  static const Duration _autoScanDelay = Duration(milliseconds: 2200);
  static const Duration _handFrameInterval = Duration(milliseconds: 66);
  static const Duration _localDetectInterval = Duration(milliseconds: 140);
  static const Duration _autoAnalyzeStableTime = Duration(milliseconds: 900);
  static const Duration _autoRetryCooldown = Duration(seconds: 10);

  final ElectricalDeviceAIService _aiService = ElectricalDeviceAIService();
  final SceneMotionTracker _motionTracker = SceneMotionTracker();
  final LocalDeviceDetector _localDetector = LocalDeviceDetector();
  final DeviceCandidateTracker _candidateTracker = DeviceCandidateTracker();
  final VoiceGuideService _voice = VoiceGuideService();

  CameraController? _cameraController;
  bool _isCameraInitialized = false;
  bool _isInitializingCamera = false;
  Size? _viewSize;

  _LiveMode _mode = _LiveMode.detectingDevice;
  RecognizedElectricalDevice? _detectedDevice;
  DeviceTaskOption? _selectedTask;
  int _currentButtonIndex = 0;

  bool _isAnalyzing = false;
  bool _isProcessingHand = false;
  Timer? _autoScanTimer;
  DateTime _lastHandFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _statusMessage;

  // Detección local (sin internet)
  bool _localDetectorReady = false;
  bool _localDetectorChecked = false;
  bool _isDetectingLocal = false;
  DateTime _lastLocalDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _stableSince;
  DateTime _autoBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  List<TrackedDeviceCandidate> _candidates = const [];

  List<Offset>? _handPoints;
  bool _handVisible = false;
  DateTime _lastHandSeen = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _dwellStart;
  double _dwellProgress = 0;
  Offset? _fingerNormalizedPos;
  double? _previousDistanceToTarget;
  FingerProximityState _proximityState = FingerProximityState.neutral;
  bool _taskCompleted = false;

  Timer? _completionTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _aiService.initialize();
    _aiService.onHandResult = _onHandResult;
    if (widget.preselectedDevice == null) _initLocalDetector();

    if (!_aiService.hasApiKey && widget.preselectedDevice == null) {
      _statusMessage =
          _aiService.missingKeyMessage;
    }

    if (widget.preselectedDevice != null && widget.directTask != null) {
      _detectedDevice = widget.preselectedDevice;
      _selectedTask = widget.directTask;
      _mode = _LiveMode.handTrackingActive;
      _motionTracker.armAnchorCapture(widget.preselectedDevice!.normalizedBounds);
    } else if (widget.preselectedDevice != null) {
      _detectedDevice = widget.preselectedDevice;
      _mode = _LiveMode.taskOverlayReady;
      _motionTracker.armAnchorCapture(widget.preselectedDevice!.normalizedBounds);
    }

    _initLiveCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _autoScanTimer?.cancel();
      if (controller != null && controller.value.isInitialized) {
        _stopStreamSafely(controller).then((_) => controller.dispose());
        _cameraController = null;
        if (mounted) setState(() => _isCameraInitialized = false);
      }
    } else if (state == AppLifecycleState.resumed && !_taskCompleted) {
      _initLiveCamera();
    }
  }

  Future<void> _initLiveCamera() async {
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;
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
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );

      await controller.initialize();
      try {
        await controller.setFlashMode(FlashMode.off);
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _isCameraInitialized = true;
        _statusMessage = null;
      });

      await _ensureStreamRunning();
      if (_mode == _LiveMode.detectingDevice &&
          _localDetectorChecked &&
          !_localDetectorReady) {
        _scheduleAutoScan();
      }
    } catch (_) {
      _setCameraError();
    } finally {
      _isInitializingCamera = false;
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

  Future<void> _ensureStreamRunning() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        _taskCompleted) {
      return;
    }
    if (!controller.value.isStreamingImages) {
      try {
        await controller.startImageStream(_onCameraFrame);
      } catch (_) {}
    }
  }

  Future<void> _stopStreamSafely(CameraController controller) async {
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
  }

  Offset _sensorToUpright(Offset n) {
    final camera = _cameraController?.description;
    final degrees = kHandRotationOverride >= 0
        ? kHandRotationOverride
        : (camera?.sensorOrientation ?? (Platform.isIOS ? 0 : 90));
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

    final isPortrait = view.height >= view.width;
    final pw = isPortrait
        ? math.min(preview.width, preview.height)
        : math.max(preview.width, preview.height);
    final ph = isPortrait
        ? math.max(preview.width, preview.height)
        : math.min(preview.width, preview.height);

    final scale = math.max(view.width / pw, view.height / ph);
    final x = n.dx * pw * scale - (pw * scale - view.width) / 2;
    final y = n.dy * ph * scale - (ph * scale - view.height) / 2;
    return Offset(x / view.width, y / view.height);
  }

  Offset _screenToUpright(Offset screenNorm) {
    final view = _viewSize;
    final preview = _cameraController?.value.previewSize;
    if (view == null || preview == null || view.isEmpty) return screenNorm;

    final isPortrait = view.height >= view.width;
    final pw = isPortrait
        ? math.min(preview.width, preview.height)
        : math.max(preview.width, preview.height);
    final ph = isPortrait
        ? math.max(preview.width, preview.height)
        : math.min(preview.width, preview.height);

    final scale = math.max(view.width / pw, view.height / ph);
    final ux =
        (screenNorm.dx * view.width + (pw * scale - view.width) / 2) / (pw * scale);
    final uy = (screenNorm.dy * view.height + (ph * scale - view.height) / 2) /
        (ph * scale);
    return Offset(ux.clamp(0.0, 1.0), uy.clamp(0.0, 1.0));
  }

  Widget _buildCoverPreview() {
    final controller = _cameraController!;
    final preview = controller.value.previewSize;
    if (preview == null) return CameraPreview(controller);
    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;
    final w = isPortrait
        ? math.min(preview.width, preview.height)
        : math.max(preview.width, preview.height);
    final h = isPortrait
        ? math.max(preview.width, preview.height)
        : math.min(preview.width, preview.height);

    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: w,
          height: h,
          child: CameraPreview(controller),
        ),
      ),
    );
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (!mounted || _taskCompleted) return;

    final camera = _cameraController?.description;
    final sensor =
        camera?.sensorOrientation ?? (Platform.isIOS ? 0 : 90);
    final isFront = camera?.lensDirection == CameraLensDirection.front;

    if (_mode == _LiveMode.detectingDevice) {
      _runLocalDetection(image, sensor);
      return;
    }

    if (_mode == _LiveMode.taskOverlayReady ||
        _mode == _LiveMode.handTrackingActive) {
      final moved = _motionTracker.processFrame(
        image: image,
        sensorOrientation: sensor,
        isFrontCamera: isFront,
        uprightToScreen: _cameraToScreen,
        screenToUpright: _screenToUpright,
      );
      if (moved && mounted) {
        setState(() {});
      }
    }

    if (_mode != _LiveMode.handTrackingActive || _selectedTask == null) return;

    final now = DateTime.now();
    if (!_isProcessingHand &&
        now.difference(_lastHandFrameAt) >= _handFrameInterval) {
      _lastHandFrameAt = now;
      _isProcessingHand = true;
      _aiService.processHandFrame(image, sensor);
      _isProcessingHand = false;
    }

    if (_handVisible &&
        now.difference(_lastHandSeen) > const Duration(milliseconds: 600)) {
      _onHandResult(null);
    }
  }

  Future<void> _initLocalDetector() async {
    final ok = await _localDetector.initialize();
    if (!mounted) return;
    setState(() {
      _localDetectorReady = ok;
      _localDetectorChecked = true;
    });
    if (!ok && _mode == _LiveMode.detectingDevice && _isCameraInitialized) {
      _scheduleAutoScan();
    }
  }

  void _runLocalDetection(CameraImage image, int sensor) {
    if (!_localDetectorReady || _isDetectingLocal || _isAnalyzing) return;
    final now = DateTime.now();
    if (now.difference(_lastLocalDetectAt) < _localDetectInterval) return;
    _lastLocalDetectAt = now;
    _isDetectingLocal = true;

    _localDetector.detect(image, sensor).then((found) {
      if (!mounted || _mode != _LiveMode.detectingDevice || _isAnalyzing) {
        return;
      }
      final tracks = _candidateTracker.update(found);
      setState(() => _candidates = tracks);
      _maybeAutoAnalyze(tracks);
    }).catchError((Object _) {}).whenComplete(() {
      _isDetectingLocal = false;
    });
  }

  /// Lanza el análisis en la nube solo cuando hay UN dispositivo estable.
  /// Con varios, el usuario toca el que quiere usar.
  void _maybeAutoAnalyze(List<TrackedDeviceCandidate> tracks) {
    final now = DateTime.now();
    final stable = tracks.where((t) => t.isStable).toList();
    if (stable.length != 1 ||
        now.isBefore(_autoBlockedUntil) ||
        !_aiService.hasApiKey) {
      _stableSince = null;
      return;
    }
    _stableSince ??= now;
    if (now.difference(_stableSince!) >= _autoAnalyzeStableTime) {
      _stableSince = null;
      _analyzeCurrentScene(candidate: stable.first);
    }
  }

  TrackedDeviceCandidate? _bestCandidate() {
    if (_candidates.isEmpty) return null;
    final sorted = [..._candidates]..sort((a, b) {
        if (a.isStable != b.isStable) return a.isStable ? -1 : 1;
        return b.score.compareTo(a.score);
      });
    return sorted.first;
  }

  bool _handleDetectTap(Offset screenNorm) {
    for (final c in _candidates.reversed) {
      final tl = _cameraToScreen(c.displayBox.topLeft);
      final br = _cameraToScreen(c.displayBox.bottomRight);
      if (Rect.fromPoints(tl, br).contains(screenNorm)) {
        _analyzeCurrentScene(candidate: c);
        return true;
      }
    }
    return false;
  }

  Future<Uint8List> _captureJpeg(CameraController controller) async {
    await _stopStreamSafely(controller);
    final shot = await controller.takePicture();
    final bytes = await shot.readAsBytes();
    try {
      await File(shot.path).delete();
    } catch (_) {}
    return bytes;
  }

  /// Recorta la foto a la caja resaltada (con margen) para que la IA de la
  /// nube vea solo el dispositivo. Si algo no cuadra, envía la foto completa.
  Future<_CloudImage> _prepareCloudImage(
    Uint8List jpeg,
    TrackedDeviceCandidate? candidate,
  ) async {
    const full = Rect.fromLTWH(0, 0, 1, 1);
    final fallback = _CloudImage(jpeg, 'image/jpeg', full);
    // Por defecto no se recorta: la caja local solo es un elemento visual.
    if (candidate == null || !kCropForCloud) return fallback;

    ui.Image? source;
    try {
      final codec = await ui.instantiateImageCodec(jpeg);
      final frame = await codec.getNextFrame();
      source = frame.image;
      codec.dispose();

      final w = source.width.toDouble();
      final h = source.height.toDouble();

      // Si la foto no tiene la misma orientación que la vista previa, la
      // región no sería fiable: se envía completa.
      final view = _viewSize;
      final expectPortrait = view == null ? true : view.height >= view.width;
      if ((h >= w) != expectPortrait) return fallback;

      final region = candidate.cropBox;
      if (region.width < 0.12 || region.height < 0.12) return fallback;

      final srcRect = Rect.fromLTWH(
        region.left * w,
        region.top * h,
        region.width * w,
        region.height * h,
      );
      final scale =
          math.min(1.0, 1024 / math.max(srcRect.width, srcRect.height));
      final outW = math.max(1, (srcRect.width * scale).round());
      final outH = math.max(1, (srcRect.height * scale).round());

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        source,
        srcRect,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      final cropped = await picture.toImage(outW, outH);
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      cropped.dispose();
      picture.dispose();
      if (data == null) return fallback;

      return _CloudImage(data.buffer.asUint8List(), 'image/png', region);
    } catch (_) {
      return fallback;
    } finally {
      source?.dispose();
    }
  }

  Future<void> _analyzeCurrentScene({TrackedDeviceCandidate? candidate}) async {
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
            _aiService.missingKeyMessage;
      });
      return;
    }

    final target = candidate ?? _bestCandidate();
    _autoScanTimer?.cancel();
    setState(() {
      _isAnalyzing = true;
      _statusMessage = null;
    });
    HapticFeedback.selectionClick();

    try {
      final photo = await _captureJpeg(controller);
      final prepared = await _prepareCloudImage(photo, target);
      final region = prepared.region;
      final sentWholePhoto = region == const Rect.fromLTWH(0, 0, 1, 1);

      final device = await _aiService.analyzeDeviceImage(
        prepared.bytes,
        mimeType: prepared.mimeType,
        localHint: target?.nameEs,
        // Foto completa: se le indica a la IA dónde está el aparato.
        localZone: sentWholePhoto ? target?.displayBox : null,
        // Las coordenadas de la IA son relativas a la imagen enviada: se
        // devuelven a la cámara completa y de ahí a la pantalla.
        mapPoint: (p) => _cameraToScreen(
          Offset(
            region.left + p.dx * region.width,
            region.top + p.dy * region.height,
          ),
        ),
      );
      if (!mounted) return;
      _motionTracker.armAnchorCapture(device.normalizedBounds);
      _candidateTracker.reset();
      setState(() {
        _detectedDevice = device;
        _candidates = const [];
        _mode = _LiveMode.taskOverlayReady;
      });
      await _ensureStreamRunning();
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
      _stableSince = null;
      // Evita reintentos automáticos en bucle si el análisis falló.
      _autoBlockedUntil = DateTime.now().add(_autoRetryCooldown);
      if (mounted) {
        if (_mode == _LiveMode.detectingDevice) await _ensureStreamRunning();
        if (mounted) setState(() => _isAnalyzing = false);
      }
    }
  }

  void _reanchorCurrentView() {
    final device = _detectedDevice;
    if (device == null) return;
    HapticFeedback.selectionClick();
    _motionTracker.armAnchorCapture(device.normalizedBounds);
    setState(() {});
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

  Future<void> _selectTask(DeviceTaskOption task) async {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedTask = task;
      _currentButtonIndex = 0;
      _resetHandTracking();
      _mode = _LiveMode.handTrackingActive;
    });
    _speakCurrentStep();
    await _ensureStreamRunning();
  }

  /// Lee en voz alta la instrucción del paso actual.
  void _speakCurrentStep() {
    final task = _selectedTask;
    if (task == null || task.stepInstructions.isEmpty) return;
    final i = _currentButtonIndex.clamp(0, task.stepInstructions.length - 1);
    _voice.speak(task.stepInstructions[i]);
  }

  Future<void> _toggleVoice() async {
    await _voice.setEnabled(!_voice.enabled);
    if (!mounted) return;
    setState(() {});
    if (_voice.enabled) _speakCurrentStep();
  }

  void _backToTaskList() {
    _voice.stop();
    setState(() {
      _selectedTask = null;
      _currentButtonIndex = 0;
      _resetHandTracking();
      _mode = _LiveMode.taskOverlayReady;
    });
  }

  Future<void> _resetToScanning() async {
    _voice.stop();
    _motionTracker.clear();
    _candidateTracker.reset();
    _stableSince = null;
    _autoBlockedUntil = DateTime.now().add(const Duration(seconds: 2));
    setState(() {
      _detectedDevice = null;
      _selectedTask = null;
      _currentButtonIndex = 0;
      _statusMessage = null;
      _candidates = const [];
      _resetHandTracking();
      _mode = _LiveMode.detectingDevice;
    });
    await _ensureStreamRunning();
    if (_localDetectorChecked && !_localDetectorReady) _scheduleAutoScan();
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

  Offset _trackedButtonCenter(DeviceButtonTarget btn) {
    return _motionTracker.transformPoint(btn.normalizedCenter);
  }

  void _updateFingerProximity(Offset fingerPos) {
    final target = _currentTargetButton();
    if (target == null || _taskCompleted) return;

    final liveCenter = _trackedButtonCenter(target);
    final dx = fingerPos.dx - liveCenter.dx;
    final dy = fingerPos.dy - liveCenter.dy;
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
      _speakCurrentStep();
    } else {
      _completeCurrentTask();
    }
  }

  void _completeCurrentTask() {
    final device = _detectedDevice;
    final task = _selectedTask;
    if (device == null || task == null || _taskCompleted) return;

    _taskCompleted = true;
    _voice.stop();
    _completionTimer?.cancel();
    if (_cameraController != null) {
      _stopStreamSafely(_cameraController!);
    }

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
      return 'Modo táctil (iOS/emulador): toca $label sobre la cámara.';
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

  String _detectMessage() {
    if (_isAnalyzing) return 'Analizando el dispositivo con IA…';
    if (_statusMessage != null) return _statusMessage!;
    if (_localDetectorChecked && !_localDetectorReady) {
      return 'Modelo local no disponible: se analizará la imagen completa '
          'con la IA en la nube.';
    }
    final stable = _candidates.where((t) => t.isStable).toList();
    if (stable.length > 1) {
      return 'Varios dispositivos detectados: toca el que quieres usar.';
    }
    if (stable.length == 1) {
      return 'Detectado: ${stable.first.nameEs}. Mantenlo quieto para analizar…';
    }
    if (_candidates.isNotEmpty) return 'Reconociendo el dispositivo…';
    return 'Apunta la cámara a un aparato y mantenlo quieto.';
  }

  List<Widget> _buildCandidateOverlays(Size view) {
    final widgets = <Widget>[];
    for (final c in _candidates) {
      final tl = _cameraToScreen(c.displayBox.topLeft);
      final br = _cameraToScreen(c.displayBox.bottomRight);
      final rect = Rect.fromLTRB(
        tl.dx * view.width,
        tl.dy * view.height,
        br.dx * view.width,
        br.dy * view.height,
      );
      if (rect.width < 24 || rect.height < 24) continue;

      final color = c.isStable ? AppColors.cyanAccent : Colors.white70;
      widgets.add(
        Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: color, width: c.isStable ? 3 : 1.5),
                color: color.withValues(alpha: c.isStable ? 0.10 : 0.04),
              ),
              alignment: Alignment.topLeft,
              padding: const EdgeInsets.all(8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${c.nameEs} • ${(c.confidence * 100).round()}%',
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  Widget _buildDetectPanel() {
    final isError = !_isAnalyzing && _statusMessage != null;
    final message = _detectMessage();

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
                const SizedBox(width: 4),
                IconButton(
                  tooltip: _voice.enabled ? 'Silenciar voz' : 'Activar voz',
                  visualDensity: VisualDensity.compact,
                  onPressed: _toggleVoice,
                  icon: Icon(
                    _voice.enabled
                        ? Icons.volume_up_rounded
                        : Icons.volume_off_rounded,
                    color: Colors.white,
                    size: 20,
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
    WidgetsBinding.instance.removeObserver(this);
    _autoScanTimer?.cancel();
    _completionTimer?.cancel();
    _cameraController?.dispose();
    _localDetector.dispose();
    _aiService.dispose();
    _voice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final device = _detectedDevice;
    final task = _selectedTask;
    final liveBounds = device != null
        ? _motionTracker.transformRect(device.normalizedBounds)
        : null;

    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
            _viewSize = viewSize;
            return GestureDetector(
              onTapDown: (details) {
                if (_mode == _LiveMode.detectingDevice) {
                  _handleDetectTap(
                    Offset(
                      (details.localPosition.dx / viewSize.width)
                          .clamp(0.0, 1.0),
                      (details.localPosition.dy / viewSize.height)
                          .clamp(0.0, 1.0),
                    ),
                  );
                  return;
                }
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
                    final dist = (norm - _trackedButtonCenter(target)).distance;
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
                  if (_mode == _LiveMode.detectingDevice)
                    ..._buildCandidateOverlays(viewSize),
                  if (device != null &&
                      liveBounds != null &&
                      _mode != _LiveMode.handTrackingActive)
                    Positioned(
                      left: liveBounds.left * viewSize.width,
                      top: liveBounds.top * viewSize.height,
                      width: liveBounds.width * viewSize.width,
                      height: liveBounds.height * viewSize.height,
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
                                      ? 'AR activo • Toca botón'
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
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton.filled(
                                tooltip: 'Re-fijar botones',
                                onPressed: _reanchorCurrentView,
                                style: IconButton.styleFrom(
                                  backgroundColor:
                                      Colors.black.withValues(alpha: 0.55),
                                  foregroundColor: AppColors.cyanAccent,
                                ),
                                icon: const Icon(Icons.my_location_rounded),
                              ),
                              const SizedBox(width: 6),
                              IconButton.filled(
                                tooltip: 'Escanear otro aparato',
                                onPressed: _resetToScanning,
                                style: IconButton.styleFrom(
                                  backgroundColor:
                                      Colors.black.withValues(alpha: 0.55),
                                  foregroundColor: Colors.white,
                                ),
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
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
                            if (device.currentState.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Estado actual: ${device.currentState}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.electricBlue,
                                ),
                              ),
                            ],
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
        final trackedCenter = _trackedButtonCenter(btn);

        final posX = (trackedCenter.dx * viewSize.width - 17.0)
            .clamp(16.0, viewSize.width - 165.0);
        final posY = (trackedCenter.dy * viewSize.height - 62.0)
            .clamp(68.0, viewSize.height - 175.0);

        return Positioned(
          left: posX,
          top: posY,
          child: IgnorePointer(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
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
                Container(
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