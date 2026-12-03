import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, SocketException;
import 'dart:typed_data' show Uint8List;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:hand_landmarker/hand_landmarker.dart' show HandLandmarkerPlugin;

import '../models/dilify_models.dart';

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
  "currentState": "estado actual visible: encendido o apagado, pantalla, luces, puerta abierta o cerrada, programa en curso",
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
- Adapta las tareas al ESTADO ACTUAL que ves: si está apagado, la primera tarea debe ser encenderlo; si la puerta está abierta, indícalo; no propongas pasos que ya estén hechos.
- Responde en español.
''';

  static String _promptFor(String? localHint, Rect? localZone) {
    final hint = localHint?.trim() ?? '';
    final lines = <String>[];
    if (hint.isNotEmpty) {
      lines.add(
        'Un detector local ya identificó este aparato como: "$hint". '
        'Úsalo solo como pista y corrígelo si la imagen muestra otra cosa.',
      );
    }
    if (localZone != null) {
      String f(double v) => v.toStringAsFixed(2);
      lines.add(
        'El aparato está aproximadamente en esta zona de la imagen (valores de '
        '0 a 1): izquierda ${f(localZone.left)}, arriba ${f(localZone.top)}, '
        'ancho ${f(localZone.width)}, alto ${f(localZone.height)}. Céntrate en '
        'esa zona e ignora los demás objetos. Las coordenadas dx, dy y bounds '
        'que devuelvas siguen siendo relativas a la imagen COMPLETA.',
      );
    } else if (hint.isNotEmpty) {
      lines.add(
        'La imagen puede ser un recorte centrado en el aparato, así que las '
        'coordenadas dx, dy y bounds son relativas a ESTA imagen.',
      );
    }
    if (lines.isEmpty) return _prompt;
    return '${lines.join(' ')}\n\n$_prompt';
  }

  Future<RecognizedElectricalDevice> analyzeDeviceImage(
    Uint8List imageBytes, {
    required Offset Function(Offset) mapPoint,
    String mimeType = 'image/jpeg',
    String? localHint,
    Rect? localZone,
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
            {'text': _promptFor(localHint, localZone)},
            {
              'inline_data': {
                'mime_type': mimeType,
                'data': base64Encode(imageBytes),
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

          if (code == 404) continue;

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
      currentState: ((json['currentState'] as String?) ?? '').trim(),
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