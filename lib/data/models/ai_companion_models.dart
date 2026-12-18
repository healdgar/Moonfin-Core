/// Default AI model for AI Watch Companion.
const String kDefaultGeminiModel = 'gemini-4-hydrogen';

/// Current supported multimodal AI models offered in the model picker
/// (Gemini API + CometAPI OpenAI-compatible models).
const List<String> kPreferredGeminiModels = [
  'deepseek-v4.1-flash-1214',
  'gemini-4-hydrogen',
  'gemini-3.5-flash-lite',
  'gemini-4-neon',
  'gemini-4-carbon',
];

/// Returns true when a key looks like a CometAPI key (`sk-...`).
bool isCometApiKey(String key) => key.trim().startsWith('sk-');

/// Returns true when a model requires CometAPI routing (cannot be called
/// directly on Google's Gemini API).
bool modelRequiresCometApi(String modelId) {
  final m = modelId.trim().toLowerCase();
  return m.contains('deepseek');
}

/// Returns true for discontinued/legacy Gemini models that should not be
/// selected by default or offered in the picker.
bool isDeprecatedGeminiModel(String model) {
  final m = model.trim().toLowerCase();
  if (m.isEmpty) return true;
  return m == 'gemini-2.5-flash' ||
      m.startsWith('gemini-2.5-flash-') ||
      m.startsWith('gemini-2.0-') ||
      m.startsWith('gemini-1.5-') ||
      m.startsWith('gemini-1.0-');
}

/// Human-friendly display label for an AI model ID.
String aiModelDisplayName(String modelId) {
  return switch (modelId.trim().toLowerCase()) {
    'deepseek-v4.1-flash-1214' => 'DeepSeek V4.1 Flash (12-14)',
    'deepseek-v4.1-flash' => 'DeepSeek V4.1 Flash',
    'deepseek-v4.1-flash-nothinking' => 'DeepSeek V4.1 Flash (No Thinking)',
    'gemini-4-hydrogen' => 'Gemini 4 Hydrogen',
    'gemini-4-neon' => 'Gemini 4 Neon',
    'gemini-4-carbon' => 'Gemini 4 Carbon',
    'gemini-3.5-flash-lite' => 'Gemini 3.5 Flash-Lite',
    _ => modelId,
  };
}

/// Short subtitle shown in the model picker for known AI models.
String? aiModelDescription(String modelId) {
  return switch (modelId.trim().toLowerCase()) {
    'deepseek-v4.1-flash-1214' =>
      'CometAPI • Fast vision, zero-thinking X-Ray, 5–10x cheaper',
    'deepseek-v4.1-flash' => 'CometAPI • Fast multimodal MoE',
    'deepseek-v4.1-flash-nothinking' => 'CometAPI • Instant non-thinking vision',
    'gemini-4-hydrogen' => 'Fast & accurate Gemini 4 (Gemini API or CometAPI)',
    'gemini-4-neon' => 'Frontier intelligence & fast execution',
    'gemini-4-carbon' => 'Strongest multimodal & deep reasoning',
    'gemini-3.5-flash-lite' => 'Ultra-lightweight Gemini vision model',
    _ => null,
  };
}

class AiPersona {
  const AiPersona({
    required this.id,
    required this.name,
    required this.tagline,
    required this.quickPrompts,
  });

  final String id;
  final String name;
  final String tagline;
  final List<String> quickPrompts;

  factory AiPersona.fromJson(Map<String, dynamic> json) {
    return AiPersona(
      id: (json['id'] as String?) ?? 'buddy',
      name: (json['name'] as String?) ?? 'Watch Buddy',
      tagline: (json['tagline'] as String?) ?? '',
      quickPrompts: (json['quickPrompts'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class AiCompanionConfig {
  const AiCompanionConfig({
    required this.enabled,
    required this.ready,
    required this.allowUserKeys,
    required this.hasPersonalKey,
    this.personalKeyHint,
    required this.hasServerFallback,
    this.hasCometApiKey = false,
    this.cometApiKeyHint,
    this.hasServerCometFallback = false,
    required this.model,
    required this.availableModels,
    required this.defaultPersona,
    required this.personas,
  });

  final bool enabled;
  final bool ready;
  final bool allowUserKeys;
  final bool hasPersonalKey;
  final String? personalKeyHint;
  final bool hasServerFallback;
  final bool hasCometApiKey;
  final String? cometApiKeyHint;
  final bool hasServerCometFallback;
  final String model;
  final List<String> availableModels;
  final String defaultPersona;
  final List<AiPersona> personas;

  bool get hasAnyCometKey => hasCometApiKey || hasServerCometFallback;
  bool get hasAnyGeminiKey => hasPersonalKey || hasServerFallback;

  factory AiCompanionConfig.fromJson(Map<String, dynamic> json) {
    final serverModels = (json['availableModels'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((m) => m.isNotEmpty && !isDeprecatedGeminiModel(m))
        .toList();

    final mergedModels = <String>[
      ...kPreferredGeminiModels,
      for (final m in serverModels)
        if (!kPreferredGeminiModels.contains(m)) m,
    ];

    final rawModel = (json['model'] as String?)?.trim() ?? '';
    final resolvedModel = isDeprecatedGeminiModel(rawModel)
        ? kDefaultGeminiModel
        : rawModel;

    if (!mergedModels.contains(resolvedModel)) {
      mergedModels.insert(0, resolvedModel);
    }

    final hasPersonalKey = json['hasPersonalKey'] == true;
    final hasServerFallback = json['hasServerFallback'] == true;
    final hasCometApiKey = json['hasCometApiKey'] == true;
    final hasServerCometFallback = json['hasServerCometFallback'] == true;

    return AiCompanionConfig(
      enabled: json['enabled'] == true,
      ready:
          json['ready'] == true ||
          hasPersonalKey ||
          hasServerFallback ||
          hasCometApiKey ||
          hasServerCometFallback,
      allowUserKeys: json['allowUserKeys'] != false,
      hasPersonalKey: hasPersonalKey,
      personalKeyHint: json['personalKeyHint'] as String?,
      hasServerFallback: hasServerFallback,
      hasCometApiKey: hasCometApiKey,
      cometApiKeyHint: json['cometApiKeyHint'] as String?,
      hasServerCometFallback: hasServerCometFallback,
      model: resolvedModel,
      availableModels: mergedModels,
      defaultPersona: (json['defaultPersona'] as String?) ?? 'buddy',
      personas: (json['personas'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AiPersona.fromJson)
          .toList(),
    );
  }
}

class AiLibraryCredit {
  const AiLibraryCredit({
    required this.itemId,
    required this.name,
    required this.type,
    this.year,
  });

  final String itemId;
  final String name;
  final String type;
  final int? year;

  factory AiLibraryCredit.fromJson(Map<String, dynamic> json) {
    return AiLibraryCredit(
      itemId: (json['itemId'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      type: (json['type'] as String?) ?? 'Movie',
      year: (json['year'] as num?)?.toInt(),
    );
  }
}

class AiXRayActor {
  const AiXRayActor({
    required this.name,
    required this.character,
    this.personId,
    this.tmdbId,
    required this.confidence,
    required this.sceneNote,
    required this.bio,
    required this.knownFor,
    required this.libraryCredits,
  });

  final String name;
  final String character;
  final String? personId;
  final String? tmdbId;
  final String confidence;
  final String sceneNote;
  final String bio;
  final List<String> knownFor;
  final List<AiLibraryCredit> libraryCredits;

  factory AiXRayActor.fromJson(Map<String, dynamic> json) {
    return AiXRayActor(
      name: (json['name'] as String?) ?? '',
      character: (json['character'] as String?) ?? '',
      personId: json['personId'] as String?,
      tmdbId: json['tmdbId'] as String?,
      confidence: (json['confidence'] as String?) ?? 'medium',
      sceneNote: (json['sceneNote'] as String?) ?? '',
      bio: (json['bio'] as String?) ?? '',
      knownFor: (json['knownFor'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      libraryCredits: (json['libraryCredits'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AiLibraryCredit.fromJson)
          .toList(),
    );
  }
}

class AiXRayResult {
  const AiXRayResult({
    required this.success,
    this.error,
    required this.sceneSummary,
    required this.actors,
    required this.positionSeconds,
    required this.frameCaptured,
    this.framePreviewBase64,
    required this.castImagesMatched,
    required this.model,
    this.elapsedMs,
  });

  final bool success;
  final String? error;
  final String sceneSummary;
  final List<AiXRayActor> actors;
  final int positionSeconds;
  final bool frameCaptured;
  final String? framePreviewBase64;
  final int castImagesMatched;
  final String model;
  final int? elapsedMs;

  AiXRayResult copyWith({int? elapsedMs}) {
    return AiXRayResult(
      success: success,
      error: error,
      sceneSummary: sceneSummary,
      actors: actors,
      positionSeconds: positionSeconds,
      frameCaptured: frameCaptured,
      framePreviewBase64: framePreviewBase64,
      castImagesMatched: castImagesMatched,
      model: model,
      elapsedMs: elapsedMs ?? this.elapsedMs,
    );
  }

  factory AiXRayResult.fromJson(Map<String, dynamic> json) {
    final rawPreview =
        (json['framePreviewBase64'] as String?) ??
        (json['capturedFrameBase64'] as String?) ??
        (json['frameBase64'] as String?);
    return AiXRayResult(
      success: json['success'] == true,
      error: json['error'] as String?,
      sceneSummary: (json['sceneSummary'] as String?) ?? '',
      actors: (json['actors'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AiXRayActor.fromJson)
          .toList(),
      positionSeconds: (json['positionSeconds'] as num?)?.toInt() ?? 0,
      frameCaptured: json['frameCaptured'] == true,
      framePreviewBase64: (rawPreview != null && rawPreview.trim().isNotEmpty)
          ? rawPreview.trim()
          : null,
      castImagesMatched: (json['castImagesMatched'] as num?)?.toInt() ?? 0,
      model: (json['model'] as String?) ?? '',
      elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
    );
  }
}

class AiAskResult {
  const AiAskResult({
    required this.success,
    this.error,
    required this.answer,
    required this.mode,
    required this.spoilerCutoffSeconds,
    required this.watchedEpisodesUsed,
    required this.subtitleLinesUsed,
    required this.model,
  });

  final bool success;
  final String? error;
  final String answer;
  final String mode;
  final int spoilerCutoffSeconds;
  final int watchedEpisodesUsed;
  final int subtitleLinesUsed;
  final String model;

  factory AiAskResult.fromJson(Map<String, dynamic> json) {
    return AiAskResult(
      success: json['success'] == true,
      error: json['error'] as String?,
      answer: (json['answer'] as String?) ?? '',
      mode: (json['mode'] as String?) ?? 'qa',
      spoilerCutoffSeconds: (json['spoilerCutoffSeconds'] as num?)?.toInt() ?? 0,
      watchedEpisodesUsed: (json['watchedEpisodesUsed'] as num?)?.toInt() ?? 0,
      subtitleLinesUsed: (json['subtitleLinesUsed'] as num?)?.toInt() ?? 0,
      model: (json['model'] as String?) ?? '',
    );
  }
}

class AiChatTurn {
  const AiChatTurn({required this.role, required this.text});

  final String role;
  final String text;

  Map<String, dynamic> toJson() => {'role': role, 'text': text};
}

class AiCompanionReply {
  const AiCompanionReply({
    required this.success,
    this.error,
    required this.reply,
    required this.persona,
    required this.keyframesSampled,
    required this.subtitleLinesUsed,
    required this.spoilerCutoffSeconds,
    required this.suggestedPrompts,
    required this.model,
  });

  final bool success;
  final String? error;
  final String reply;
  final String persona;
  final int keyframesSampled;
  final int subtitleLinesUsed;
  final int spoilerCutoffSeconds;
  final List<String> suggestedPrompts;
  final String model;

  factory AiCompanionReply.fromJson(Map<String, dynamic> json) {
    return AiCompanionReply(
      success: json['success'] == true,
      error: json['error'] as String?,
      reply: (json['reply'] as String?) ?? '',
      persona: (json['persona'] as String?) ?? 'buddy',
      keyframesSampled: (json['keyframesSampled'] as num?)?.toInt() ?? 0,
      subtitleLinesUsed: (json['subtitleLinesUsed'] as num?)?.toInt() ?? 0,
      spoilerCutoffSeconds: (json['spoilerCutoffSeconds'] as num?)?.toInt() ?? 0,
      suggestedPrompts: (json['suggestedPrompts'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      model: (json['model'] as String?) ?? '',
    );
  }
}
