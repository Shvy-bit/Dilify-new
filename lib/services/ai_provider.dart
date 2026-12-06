// ============================================================================
//  ai_provider.dart  —  ÚNICO archivo que habla con servicios de IA.
//
//  Si cambias de IA (otro proveedor, otro modelo, otra API key) solo tocas
//  ESTE archivo. El resto de la app usa únicamente [AiGateway]:
//
//      AiGateway.isConfigured
//      AiGateway.missingKeyMessage
//      AiGateway.generateFromImage(prompt: ..., imageBytes: ...)
//
//  Cómo agregar una IA nueva:
//    1. Declara su API key en la sección "CLAVES" (String.fromEnvironment).
//    2. Crea una clase que extienda [AiVisionProvider] (copia una existente).
//    3. Agrégala a la lista [AiGateway._providers] (el orden = prioridad).
//
//  Cómo cambiar solo el modelo: edita la lista `models` del proveedor.
//  Orden actual: Firebase AI Logic → OpenRouter → Gemini (API key directa).
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, SocketException;
import 'dart:typed_data' show Uint8List;

import 'package:firebase_ai/firebase_ai.dart' as fai;
import 'package:firebase_core/firebase_core.dart';

// ───────────────────────────── CLAVES ──────────────────────────────────────
// Se pasan al compilar:  --dart-define=GEMINI_API_KEY=xxx
const String kGeminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String kOpenRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');

// ───────────────────────────── ERRORES ─────────────────────────────────────
/// Error de acceso a la IA (red, clave inválida, límite, respuesta vacía...).
/// El mensaje está pensado para mostrarse al usuario.
class AiProviderException implements Exception {
  final String message;
  const AiProviderException(this.message);

  @override
  String toString() => message;
}

// ───────────────────────────── CONTRATO ────────────────────────────────────
/// Un proveedor de IA con visión (recibe prompt + imagen y devuelve texto).
abstract class AiVisionProvider {
  const AiVisionProvider();

  /// Nombre legible (para mensajes/depuración).
  String get name;

  /// Nombre de la variable --dart-define que necesita.
  String get keyName;

  /// `true` si su API key está configurada.
  bool get isConfigured;

  /// Devuelve el texto generado, o `null` si este proveedor no pudo responder
  /// y conviene probar con el siguiente. Lanza [AiProviderException] para
  /// errores que deben mostrarse al usuario.
  Future<String?> generateFromImage(
    HttpClient client, {
    required String prompt,
    required Uint8List imageBytes,
    required String mimeType,
  });
}

// ───────────────────────────── OPENROUTER ──────────────────────────────────
class OpenRouterProvider extends AiVisionProvider {
  const OpenRouterProvider();

  static const List<String> models = [
    'google/gemma-3-27b-it:free',
    'qwen/qwen2.5-vl-72b-instruct:free',
    'meta-llama/llama-3.2-11b-vision-instruct:free',
    'openrouter/free',
  ];

  static const String _endpoint =
      'https://openrouter.ai/api/v1/chat/completions';

  @override
  String get name => 'OpenRouter';

  @override
  String get keyName => 'OPENROUTER_API_KEY';

  @override
  bool get isConfigured => kOpenRouterApiKey.trim().isNotEmpty;

  @override
  Future<String?> generateFromImage(
    HttpClient client, {
    required String prompt,
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    final base64Img = base64Encode(imageBytes);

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

      final request = await client.postUrl(Uri.parse(_endpoint));
      request.headers.set('Content-Type', 'application/json');
      request.headers
          .set('Authorization', 'Bearer ${kOpenRouterApiKey.trim()}');
      request.headers.set('HTTP-Referer', 'https://dilify.app');
      request.headers.set('X-Title', 'Go-dili');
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
        throw const AiProviderException(
          'La clave OPENROUTER_API_KEY no es válida.',
        );
      }
      // Cualquier otro caso: se prueba con el siguiente modelo.
    }
    return null;
  }
}

// ───────────────────────────── FIREBASE AI LOGIC ───────────────────────────
/// Gemini a través de Firebase AI Logic: NO usa API key dentro de la app
/// (la clave queda protegida del lado de Firebase). Requiere:
///   - Firebase inicializado (ya lo hace main.dart).
///   - Firebase AI Logic habilitado en la consola de Firebase.
class FirebaseAiProvider extends AiVisionProvider {
  const FirebaseAiProvider();

  static const List<String> models = ['gemini-2.5-flash', 'gemini-2.0-flash'];

  @override
  String get name => 'Firebase AI Logic';

  @override
  String get keyName => 'Firebase';

  @override
  bool get isConfigured => Firebase.apps.isNotEmpty;

  @override
  Future<String?> generateFromImage(
    HttpClient client, {
    required String prompt,
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    for (final modelName in models) {
      try {
        final model = fai.FirebaseAI.googleAI().generativeModel(
          model: modelName,
          generationConfig: fai.GenerationConfig(
            temperature: 0.2,
            responseMimeType: 'application/json',
          ),
        );
        final response = await model
            .generateContent([
              fai.Content.multi([
                fai.TextPart(prompt),
                fai.InlineDataPart(mimeType, imageBytes),
              ]),
            ])
            .timeout(const Duration(seconds: 30));
        final text = response.text;
        if (text != null && text.trim().isNotEmpty) return text;
      } on TimeoutException {
        rethrow;
      } catch (_) {
        // Modelo no disponible o servicio sin habilitar: se prueba el
        // siguiente modelo y, si no hay más, el siguiente proveedor.
      }
    }
    return null;
  }
}

// ───────────────────────────── GEMINI ──────────────────────────────────────
class GeminiProvider extends AiVisionProvider {
  const GeminiProvider();

  static const List<String> models = ['gemini-2.5-flash', 'gemini-2.0-flash'];

  @override
  String get name => 'Gemini';

  @override
  String get keyName => 'GEMINI_API_KEY';

  @override
  bool get isConfigured => kGeminiApiKey.trim().isNotEmpty;

  @override
  Future<String?> generateFromImage(
    HttpClient client, {
    required String prompt,
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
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

    for (final model in models) {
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
        throw const AiProviderException(
          'Límite temporal de Gemini alcanzado. Espera 30 segundos e inténtalo de nuevo.',
        );
      }
      throw AiProviderException(
        'Gemini (${response.statusCode}): $responseText',
      );
    }
    throw const AiProviderException('Modelos Gemini no disponibles (404).');
  }
}

// ───────────────────────────── PUNTO DE ENTRADA ────────────────────────────
/// Fachada que usa el resto de la app. Prueba los proveedores configurados
/// en orden y devuelve la primera respuesta no vacía.
class AiGateway {
  AiGateway._();

  /// Orden = prioridad. Agrega aquí cualquier proveedor nuevo.
  static const List<AiVisionProvider> _providers = [
    FirebaseAiProvider(),
    OpenRouterProvider(),
    GeminiProvider(),
  ];

  /// `true` si hay al menos un proveedor con su clave configurada.
  static bool get isConfigured => _providers.any((p) => p.isConfigured);

  /// Mensaje para mostrar cuando no hay ninguna clave configurada.
  static String get missingKeyMessage =>
      'Falta configurar ${_providers.map((p) => p.keyName).join(' o ')}.';

  /// Envía [prompt] + [imageBytes] a la IA y devuelve el texto de respuesta.
  /// Lanza [AiProviderException] con un mensaje apto para el usuario.
  static Future<String> generateFromImage({
    required String prompt,
    required Uint8List imageBytes,
    String mimeType = 'image/jpeg',
  }) async {
    if (!isConfigured) throw AiProviderException(missingKeyMessage);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      for (final provider in _providers) {
        if (!provider.isConfigured) continue;
        final text = await provider.generateFromImage(
          client,
          prompt: prompt,
          imageBytes: imageBytes,
          mimeType: mimeType,
        );
        if (text != null && text.trim().isNotEmpty) return text;
      }
      throw const AiProviderException(
        'La IA devolvió una respuesta vacía. Inténtalo de nuevo.',
      );
    } on TimeoutException {
      throw const AiProviderException(
        'La IA tardó demasiado en responder. Inténtalo de nuevo.',
      );
    } on SocketException {
      throw const AiProviderException(
        'Sin conexión a internet para consultar la IA.',
      );
    } finally {
      client.close();
    }
  }
}
