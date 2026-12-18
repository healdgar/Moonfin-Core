import 'package:dio/dio.dart';
import 'package:server_core/server_core.dart';

import '../models/ai_companion_models.dart';
import 'moonbase_endpoint.dart';

/// Client for Moonbase's Gemini-powered AI Watch Companion endpoints (`/Moonfin/Ai/*`).
class AiCompanionService {
  AiCompanionService(this._client);

  final MediaServerClient _client;

  Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),
        headers: const {'Accept': 'application/json'},
      ),
    );
    configureServerDio(dio);
    return dio;
  }

  Future<AiCompanionConfig?> getConfig() async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) return null;
      final resp = await dio.get<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/Config',
        options: Options(headers: ep.headers),
      );
      final data = resp.data;
      return data == null ? null : AiCompanionConfig.fromJson(data);
    } catch (_) {
      return null;
    } finally {
      dio.close();
    }
  }

  Future<AiCompanionConfig?> updateUserConfig({
    String? geminiApiKey,
    String? model,
    String? defaultPersona,
    bool? enabled,
  }) async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) return null;
      final body = <String, dynamic>{};
      if (geminiApiKey != null) body['geminiApiKey'] = geminiApiKey;
      if (model != null) body['model'] = model;
      if (defaultPersona != null) body['defaultPersona'] = defaultPersona;
      if (enabled != null) body['enabled'] = enabled;

      final resp = await dio.put<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/UserConfig',
        data: body,
        options: Options(headers: ep.headers),
      );
      final data = resp.data;
      return data == null ? null : AiCompanionConfig.fromJson(data);
    } finally {
      dio.close();
    }
  }

  Future<({bool ok, String? error})> testKey({
    String? apiKey,
    String? model,
  }) async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) {
        return (ok: false, error: 'Moonbase plugin not available on this server.');
      }
      final resp = await dio.post<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/TestKey',
        data: {
          'apiKey': ?apiKey,
          'model': ?model,
        },
        options: Options(headers: ep.headers),
      );
      final data = resp.data ?? const {};
      return (ok: data['ok'] == true, error: data['error'] as String?);
    } catch (e) {
      return (ok: false, error: e.toString());
    } finally {
      dio.close();
    }
  }

  Future<AiXRayResult> xray({
    required String itemId,
    required int positionTicks,
    bool includeLibraryCredits = true,
  }) async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) {
        return const AiXRayResult(
          success: false,
          error: 'Moonbase plugin is required for AI X-Ray.',
          sceneSummary: '',
          actors: [],
          positionSeconds: 0,
          frameCaptured: false,
          castImagesMatched: 0,
          model: '',
        );
      }
      final resp = await dio.post<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/XRay',
        data: {
          'itemId': itemId,
          'positionTicks': positionTicks,
          'includeLibraryCredits': includeLibraryCredits,
        },
        options: Options(headers: ep.headers),
      );
      return AiXRayResult.fromJson(resp.data ?? const {});
    } catch (e) {
      return AiXRayResult(
        success: false,
        error: 'X-Ray request failed: $e',
        sceneSummary: '',
        actors: const [],
        positionSeconds: positionTicks ~/ 10000000,
        frameCaptured: false,
        castImagesMatched: 0,
        model: '',
      );
    } finally {
      dio.close();
    }
  }

  Future<AiAskResult> ask({
    required String itemId,
    required int positionTicks,
    required String question,
    String mode = 'qa',
    bool includeFrame = true,
  }) async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) {
        return const AiAskResult(
          success: false,
          error: 'Moonbase plugin is required for AI Q&A.',
          answer: '',
          mode: 'qa',
          spoilerCutoffSeconds: 0,
          watchedEpisodesUsed: 0,
          subtitleLinesUsed: 0,
          model: '',
        );
      }
      final resp = await dio.post<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/Ask',
        data: {
          'itemId': itemId,
          'positionTicks': positionTicks,
          'question': question,
          'mode': mode,
          'includeFrame': includeFrame,
        },
        options: Options(headers: ep.headers),
      );
      return AiAskResult.fromJson(resp.data ?? const {});
    } catch (e) {
      return AiAskResult(
        success: false,
        error: 'Ask request failed: $e',
        answer: '',
        mode: mode,
        spoilerCutoffSeconds: positionTicks ~/ 10000000,
        watchedEpisodesUsed: 0,
        subtitleLinesUsed: 0,
        model: '',
      );
    } finally {
      dio.close();
    }
  }

  Future<AiCompanionReply> companion({
    required String itemId,
    required int positionTicks,
    required String message,
    required String persona,
    required List<AiChatTurn> history,
    bool includeKeyframes = true,
  }) async {
    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) {
        return AiCompanionReply(
          success: false,
          error: 'Moonbase plugin is required for AI Companion.',
          reply: '',
          persona: persona,
          keyframesSampled: 0,
          subtitleLinesUsed: 0,
          spoilerCutoffSeconds: 0,
          suggestedPrompts: const [],
          model: '',
        );
      }
      final resp = await dio.post<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/Companion',
        data: {
          'itemId': itemId,
          'positionTicks': positionTicks,
          'message': message,
          'persona': persona,
          'includeKeyframes': includeKeyframes,
          'history': history.map((t) => t.toJson()).toList(),
        },
        options: Options(headers: ep.headers),
      );
      return AiCompanionReply.fromJson(resp.data ?? const {});
    } catch (e) {
      return AiCompanionReply(
        success: false,
        error: 'Companion request failed: $e',
        reply: '',
        persona: persona,
        keyframesSampled: 0,
        subtitleLinesUsed: 0,
        spoilerCutoffSeconds: positionTicks ~/ 10000000,
        suggestedPrompts: const [],
        model: '',
      );
    } finally {
      dio.close();
    }
  }
}
