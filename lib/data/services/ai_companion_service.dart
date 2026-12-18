import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:server_core/server_core.dart';

import '../models/ai_companion_models.dart';
import 'moonbase_endpoint.dart';

/// Client for Moonbase's Gemini-powered AI Watch Companion endpoints (`/Moonfin/Ai/*`).
class AiCompanionService {
  AiCompanionService(this._client);

  final MediaServerClient _client;

  // Match CredentialStoreImpl: file-based keychain on macOS so ad-hoc / local
  // builds can still persist keys without requiring a keychain access group.
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  // In-memory config cache per server so reopening the AI panel can fire X-Ray
  // immediately without waiting for an extra Config round-trip first.
  static final Map<String, AiCompanionConfig> _configCache = {};

  String get _serverCacheKey => _client.baseUrl.trim().toLowerCase();

  AiCompanionConfig? get cachedConfig => _configCache[_serverCacheKey];

  String get _localKeyStorageKey => 'moonfin_ai_gemini_key_$_serverCacheKey';
  String get _localCometKeyStorageKey =>
      'moonfin_ai_comet_key_$_serverCacheKey';

  Future<void> saveLocalApiKey(String key) async {
    try {
      final trimmed = key.trim();
      if (trimmed.isEmpty) {
        await _secureStorage.delete(key: _localKeyStorageKey);
      } else {
        await _secureStorage.write(key: _localKeyStorageKey, value: trimmed);
      }
    } catch (_) {
      // Best-effort local persistence; server storage remains primary.
    }
  }

  Future<String?> loadLocalApiKey() async {
    try {
      final value = await _secureStorage.read(key: _localKeyStorageKey);
      if (value == null || value.trim().isEmpty) return null;
      return value.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLocalApiKey() async {
    try {
      await _secureStorage.delete(key: _localKeyStorageKey);
    } catch (_) {}
  }

  Future<void> saveLocalCometApiKey(String key) async {
    try {
      final trimmed = key.trim();
      if (trimmed.isEmpty) {
        await _secureStorage.delete(key: _localCometKeyStorageKey);
      } else {
        await _secureStorage.write(
          key: _localCometKeyStorageKey,
          value: trimmed,
        );
      }
    } catch (_) {
      // Best-effort local persistence; server storage remains primary.
    }
  }

  Future<String?> loadLocalCometApiKey() async {
    try {
      final value = await _secureStorage.read(key: _localCometKeyStorageKey);
      if (value == null || value.trim().isEmpty) return null;
      return value.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLocalCometApiKey() async {
    try {
      await _secureStorage.delete(key: _localCometKeyStorageKey);
    } catch (_) {}
  }

  static String maskKey(String key) {
    final trimmed = key.trim();
    if (trimmed.length <= 8) return '••••';
    return '${trimmed.substring(0, 4)}…${trimmed.substring(trimmed.length - 4)}';
  }

  Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 90),
        headers: const {'Accept': 'application/json'},
      ),
    );
    configureServerDio(dio);
    return dio;
  }

  /// Extracts the actual server error message from a [DioException] (including
  /// ASP.NET Core ProblemDetails / JSON `{error: ...}` / plain-text 500 bodies)
  /// instead of returning Dio's generic boilerplate.
  static String describeError(Object error, {String fallback = 'Request failed'}) {
    if (error is DioException) {
      final status = error.response?.statusCode;
      final data = error.response?.data;
      String? detail;

      if (data is Map) {
        for (final key in const ['error', 'detail', 'message', 'title']) {
          final v = data[key];
          if (v is String && v.trim().isNotEmpty) {
            detail = v.trim();
            break;
          }
          if (v is Map && v['message'] is String) {
            detail = (v['message'] as String).trim();
            break;
          }
        }
        if (detail == null && data.isNotEmpty) {
          try {
            detail = jsonEncode(data);
          } catch (_) {
            detail = data.toString();
          }
        }
      } else if (data is String && data.trim().isNotEmpty) {
        final lines = data
            .trim()
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .take(3)
            .join(' — ');
        detail = lines.length > 320 ? '${lines.substring(0, 320)}…' : lines;
      }

      if (status != null && detail != null && detail.isNotEmpty) {
        return 'HTTP $status: $detail';
      }
      if (status != null) {
        return 'HTTP $status (${error.response?.statusMessage ?? fallback})';
      }
      if (error.message != null && error.message!.trim().isNotEmpty) {
        return error.message!.trim();
      }
    }
    return '$fallback: $error';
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
      if (data == null) return null;
      var cfg = AiCompanionConfig.fromJson(data);

      // If the server doesn't have the user's personal Gemini or CometAPI key
      // yet (e.g. after a plugin update or failed earlier sync) but we saved
      // one locally on this device, automatically push it back to Moonbase.
      if (cfg.allowUserKeys) {
        final localGemini =
            !cfg.hasPersonalKey ? await loadLocalApiKey() : null;
        final localComet =
            !cfg.hasCometApiKey ? await loadLocalCometApiKey() : null;
        if ((localGemini != null && localGemini.isNotEmpty) ||
            (localComet != null && localComet.isNotEmpty)) {
          final synced = await updateUserConfig(
            geminiApiKey: localGemini,
            cometApiKey: localComet,
            model: cfg.model,
          );
          if (synced.config != null) {
            cfg = synced.config!;
          }
        }
      }
      _configCache[_serverCacheKey] = cfg;
      return cfg;
    } catch (_) {
      return null;
    } finally {
      dio.close();
    }
  }

  Future<({AiCompanionConfig? config, String? error})> updateUserConfig({
    String? geminiApiKey,
    String? cometApiKey,
    String? model,
    String? defaultPersona,
    bool? enabled,
  }) async {
    if (geminiApiKey != null) {
      if (geminiApiKey.trim().isEmpty) {
        await clearLocalApiKey();
      } else {
        await saveLocalApiKey(geminiApiKey);
      }
    }
    if (cometApiKey != null) {
      if (cometApiKey.trim().isEmpty) {
        await clearLocalCometApiKey();
      } else {
        await saveLocalCometApiKey(cometApiKey);
      }
    }

    final dio = _createDio();
    try {
      final ep = await moonbaseEndpoint(_client, dio);
      if (ep == null) {
        return (
          config: null,
          error: 'Moonbase plugin not available on this server.',
        );
      }
      final body = <String, dynamic>{};
      if (geminiApiKey != null) body['geminiApiKey'] = geminiApiKey;
      if (cometApiKey != null) body['cometApiKey'] = cometApiKey;
      if (model != null) body['model'] = model;
      if (defaultPersona != null) body['defaultPersona'] = defaultPersona;
      if (enabled != null) body['enabled'] = enabled;

      final resp = await dio.put<Map<String, dynamic>>(
        '${ep.base}/Moonfin/Ai/UserConfig',
        data: body,
        options: Options(headers: ep.headers),
      );
      final data = resp.data;
      final parsed = data == null ? null : AiCompanionConfig.fromJson(data);
      if (parsed != null) {
        _configCache[_serverCacheKey] = parsed;
      }
      return (config: parsed, error: null);
    } catch (e) {
      return (
        config: null,
        error: describeError(e, fallback: 'Failed to save AI settings'),
      );
    } finally {
      dio.close();
    }
  }

  Future<({bool ok, String? error})> testKey({
    String? apiKey,
    String? cometApiKey,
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
          'cometApiKey': ?cometApiKey,
          'model': ?model,
        },
        options: Options(headers: ep.headers),
      );
      final data = resp.data ?? const {};
      return (ok: data['ok'] == true, error: data['error'] as String?);
    } catch (e) {
      return (ok: false, error: describeError(e, fallback: 'Key test failed'));
    } finally {
      dio.close();
    }
  }

  Future<AiXRayResult> xray({
    required String itemId,
    required int positionTicks,
    bool includeLibraryCredits = true,
    String? model,
  }) async {
    final sw = Stopwatch()..start();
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
          'includeFramePreview': true,
          'model': ?model,
        },
        options: Options(headers: ep.headers),
      );
      sw.stop();
      final result = AiXRayResult.fromJson(resp.data ?? const {});
      return result.elapsedMs != null
          ? result
          : result.copyWith(elapsedMs: sw.elapsedMilliseconds);
    } catch (e) {
      sw.stop();
      return AiXRayResult(
        success: false,
        error: describeError(e, fallback: 'X-Ray request failed'),
        sceneSummary: '',
        actors: const [],
        positionSeconds: positionTicks ~/ 10000000,
        frameCaptured: false,
        castImagesMatched: 0,
        model: '',
        elapsedMs: sw.elapsedMilliseconds,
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
    String? model,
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
          'model': ?model,
        },
        options: Options(headers: ep.headers),
      );
      return AiAskResult.fromJson(resp.data ?? const {});
    } catch (e) {
      return AiAskResult(
        success: false,
        error: describeError(e, fallback: 'Ask request failed'),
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
    String? model,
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
          'model': ?model,
          'history': history.map((t) => t.toJson()).toList(),
        },
        options: Options(headers: ep.headers),
      );
      return AiCompanionReply.fromJson(resp.data ?? const {});
    } catch (e) {
      return AiCompanionReply(
        success: false,
        error: describeError(e, fallback: 'Companion request failed'),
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
