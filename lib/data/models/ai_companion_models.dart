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
  final String model;
  final List<String> availableModels;
  final String defaultPersona;
  final List<AiPersona> personas;

  factory AiCompanionConfig.fromJson(Map<String, dynamic> json) {
    return AiCompanionConfig(
      enabled: json['enabled'] == true,
      ready: json['ready'] == true,
      allowUserKeys: json['allowUserKeys'] != false,
      hasPersonalKey: json['hasPersonalKey'] == true,
      personalKeyHint: json['personalKeyHint'] as String?,
      hasServerFallback: json['hasServerFallback'] == true,
      model: (json['model'] as String?) ?? 'gemini-2.5-flash',
      availableModels: (json['availableModels'] as List<dynamic>? ?? const ['gemini-2.5-flash'])
          .map((e) => e.toString())
          .toList(),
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
    required this.castImagesMatched,
    required this.model,
  });

  final bool success;
  final String? error;
  final String sceneSummary;
  final List<AiXRayActor> actors;
  final int positionSeconds;
  final bool frameCaptured;
  final int castImagesMatched;
  final String model;

  factory AiXRayResult.fromJson(Map<String, dynamic> json) {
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
      castImagesMatched: (json['castImagesMatched'] as num?)?.toInt() ?? 0,
      model: (json['model'] as String?) ?? '',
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
