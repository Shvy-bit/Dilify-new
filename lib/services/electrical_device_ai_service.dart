import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, SocketException;
import 'dart:typed_data' show Uint8List;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:hand_landmarker/hand_landmarker.dart' show HandLandmarkerPlugin;

import '../models/dilify_models.dart';

const String kGeminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String kOpenRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');

const int kHandRotationOverride = -1;

class DeviceAnalysisException implements Exception {
  final String message;
  const DeviceAnalysisException(this.message);

  @override
  String toString() => message;
}

class ElectricalDeviceAIService {
  static const int fingertipLandmarkIndex = 8;

  HandLandmarkerPlugin? _handPlugin;
  StreamSubscription<dynamic>? _handSubscription;

  void Function(List<Offset>? points)? onHandResult;

  bool get hasApiKey =>
      kOpenRouterApiKey.trim().isNotEmpty || kGeminiApiKey.trim().isNotEmpty;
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

  Map<String, dynamic> _decodeRobustJson(String raw) {
    var text = raw
        .replaceAll(RegExp(r'```(?:json)?', caseSensitive: false), '')
        .replaceAll('```', '')
        .trim();

    final start = text.indexOf('{');
    if (start == -1) {
      throw DeviceAnalysisException(
        'Respuesta sin JSON: ${text.substring(0, text.length.clamp(0, 120))}',
      );
    }

    var slice = text.substring(start);
    final stack = <String>[];
    var inString = false;
    var escaped = false;
    var end = -1;

    for (var i = 0; i < slice.length; i++) {
      final ch = slice[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == r'\' && inString) {
        escaped = true;
        continue;
      }
      if (ch == '"') {
        inString = !inString;
        continue;
      }
      if (!inString) {
        if (ch == '{') {
          stack.add('}');
        } else if (ch == '[') {
          stack.add(']');
        } else if (ch == '}' || ch == ']') {
          if (stack.isNotEmpty) stack.removeLast();
          if (stack.isEmpty) {
            end = i;
            break;
          }
        }
      }
    }

    if (end != -1) {
      slice = slice.substring(0, end + 1);
    } else {
      if (inString) slice += '"';
      slice = slice.replaceAll(RegExp(r',\s*$'), '');
      while (stack.isNotEmpty) {
        slice += stack.removeLast();
      }
    }

    slice = slice.replaceAll(RegExp(r',\s*([}\]])'), r'$1');

    try {
      return jsonDecode(slice) as Map<String, dynamic>;
    } catch (_) {
      final tailStart = (slice.length - 120).clamp(0, slice.length);
      throw DeviceAnalysisException(
        'JSON incompleto: ...${slice.substring(tailStart)}',
      );
    }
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
        'Falta configurar OPENROUTER_API_KEY o GEMINI_API_KEY.',
      );
    }

    final prompt = _promptFor(localHint, localZone);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      String? jsonString;

      if (kOpenRouterApiKey.trim().isNotEmpty) {
        jsonString = await _callOpenRouter(client, imageBytes, mimeType, prompt);
      }

      if ((jsonString == null || jsonString.trim().isEmpty) &&
          kGeminiApiKey.trim().isNotEmpty) {
        jsonString = await _callGemini(client, imageBytes, mimeType, prompt);
      }

      if (jsonString == null || jsonString.trim().isEmpty) {
        throw const DeviceAnalysisException(
          'La IA devolvió una respuesta vacía. Inténtalo de nuevo.',
        );
      }

      final parsedMap = _decodeRobustJson(jsonString);
      return _parseDevice(parsedMap, mapPoint);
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
    } finally {
      client.close();
    }
  }

  Future<String?> _callOpenRouter(
    HttpClient client,
    Uint8List imageBytes,
    String mimeType,
    String prompt,
  ) async {
    final base64Img = base64Encode(imageBytes);
    final models = [
      'google/gemma-3-27b-it:free',
      'qwen/qwen2.5-vl-72b-instruct:free',
      'meta-llama/llama-3.2-11b-vision-instruct:free',
      'openrouter/free',
    ];

    for (final model in models) {
      final body = jsonEncode({
        'model': model,
        'temperature': 0.1,
        'max_tokens': 4096,
        'messages': [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': prompt},
              {
                'type': 'image_url',
                'image_url': {'url': 'data:$mimeType;base64,$base64Img'},
              },
            ],
          },
        ],
      });

      final uri = Uri.parse('https://openrouter.ai/api/v1/chat/completions');
      final request = await client.postUrl(uri);
      request.headers.set('Content-Type', 'application/json');
      request.headers
          .set('Authorization', 'Bearer ${kOpenRouterApiKey.trim()}');
      request.headers.set('HTTP-Referer', 'https://dilify.app');
      request.headers.set('X-Title', 'Dilify');
      request.add(utf8.encode(body));

      final response =
          await request.close().timeout(const Duration(seconds: 30));
      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode == 200) {
        final decoded = jsonDecode(responseText) as Map<String, dynamic>;
        final choices = decoded['choices'] as List<dynamic>?;
        if (choices != null && choices.isNotEmpty) {
          final msg = (choices.first as Map<String, dynamic>)['message']
              as Map<String, dynamic>?;
          final content = msg?['content']?.toString();
          if (content != null && content.contains('{')) {
            return content;
          }
        }
      }
      if (response.statusCode == 401) {
        throw const DeviceAnalysisException(
          'La clave OPENROUTER_API_KEY no es válida.',
        );
      }
    }
    return null;
  }

  Future<String?> _callGemini(
    HttpClient client,
    Uint8List imageBytes,
    String mimeType,
    String prompt,
  ) async {
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt},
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

    for (final model in ['gemini-2.5-flash', 'gemini-2.0-flash']) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/'
        '$model:generateContent',
      );
      final request = await client.postUrl(uri);
      request.headers.set('Content-Type', 'application/json');
      request.headers.set('x-goog-api-key', kGeminiApiKey.trim());
      request.add(utf8.encode(body));

      final response =
          await request.close().timeout(const Duration(seconds: 25));
      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode == 200) {
        final decoded = jsonDecode(responseText) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>?;
        if (candidates != null && candidates.isNotEmpty) {
          final content = (candidates.first as Map<String, dynamic>)['content']
              as Map<String, dynamic>?;
          final parts = (content?['parts'] as List<dynamic>?) ?? const [];
          return parts
              .map((p) => (p as Map<String, dynamic>)['text']?.toString() ?? '')
              .join();
        }
      }
      if (response.statusCode == 404) continue;
      if (response.statusCode == 429) {
        throw const DeviceAnalysisException(
          'Límite temporal de Gemini alcanzado. Espera 30 segundos e inténtalo de nuevo.',
        );
      }
      throw DeviceAnalysisException(
        'Gemini (${response.statusCode}): $responseText',
      );
    }
    throw const DeviceAnalysisException('Modelos Gemini no disponibles (404).');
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
        'No reconozco un dispositivo eléctrico en la imagen. Acércate e inténtalo de nuevo.',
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
        'Veo el dispositivo pero no su panel de control. Acerca la cámara a los botones e inténtalo de nuevo.',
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