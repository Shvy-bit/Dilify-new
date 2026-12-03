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
Responde SOLO con un JSON compacto en español (sin markdown, sin texto extra).
Analiza el dispositivo eléctrico de la foto y usa esta estructura exacta:
{"is_electrical_device":true,"name":"Laptop ASUS","category":"Tecnología","confidence":0.95,"bounds":{"left":0.15,"top":0.15,"width":0.7,"height":0.7},"tasks":[{"title":"Encender equipo","subtitle":"Inicio","estimatedDuration":"1 min","requiredButtons":[{"label":"Encendido","functionDescription":"Enciende el equipo","dx":0.5,"dy":0.5}],"stepInstructions":["Pulsa el botón de encendido"]}]}
Reglas:
- Si no hay aparato eléctrico/electrónico, pon "is_electrical_device":false y "tasks":[].
- "category" solo puede ser: "Cocina", "Limpieza", "Tecnología", "Hogar" u "Otro".
- Incluye exactamente 2 o 3 tareas cortas para el dispositivo visible.
- Cada tarea lleva 1 o 2 controles visibles con "dx" y "dy" entre 0.0 y 1.0 (0,0 arriba-izquierda; 1,1 abajo-derecha).
- Textos muy breves (máximo 5 palabras por campo).
''';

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
    Uint8List jpegBytes, {
    required Offset Function(Offset) mapPoint,
  }) async {
    if (!hasApiKey) {
      throw const DeviceAnalysisException(
        'Falta configurar OPENROUTER_API_KEY o GEMINI_API_KEY.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      String? jsonString;

      if (kOpenRouterApiKey.trim().isNotEmpty) {
        jsonString = await _callOpenRouter(client, jpegBytes);
      }

      if ((jsonString == null || jsonString.trim().isEmpty) &&
          kGeminiApiKey.trim().isNotEmpty) {
        jsonString = await _callGemini(client, jpegBytes);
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
    Uint8List jpegBytes,
  ) async {
    final base64Img = base64Encode(jpegBytes);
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
              {'type': 'text', 'text': _prompt},
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$base64Img'},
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

  Future<String?> _callGemini(HttpClient client, Uint8List jpegBytes) async {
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