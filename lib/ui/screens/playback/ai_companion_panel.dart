import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get_it/get_it.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/ai_companion_models.dart';
import '../../../data/services/ai_companion_service.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/focus/focusable_wrapper.dart';
import '../../widgets/overlay_sheet.dart';

/// Presents [AiCompanionPanel] as a right-docked side panel on TV/wide screens
/// (with TV Menu/Back & on-screen keyboard interception) or a modal bottom
/// sheet on narrow mobile screens.
Future<void> showAiCompanionOverlay({
  required BuildContext context,
  required MediaServerClient client,
  required String itemId,
  required String title,
  required int Function() getPositionTicks,
  required void Function(BuildContext routeContext, String targetItemId)
  onOpenItem,
}) async {
  final screenWidth = MediaQuery.of(context).size.width;
  final useSidePanel = PlatformDetection.isTV || screenWidth >= 720;

  if (useSidePanel) {
    final panelWidth = PlatformDetection.isTV
        ? math.min(560.0, screenWidth * 0.44).clamp(440.0, 580.0)
        : math.min(440.0, screenWidth * 0.42).clamp(360.0, 460.0);

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'AI Companion',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogCtx, _, _) {
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            // Swallow Record so it doesn't pause playback underneath.
            if (event.logicalKey == LogicalKeyboardKey.mediaRecord) {
              return KeyEventResult.handled;
            }
            if (!event.logicalKey.isBackKey) return KeyEventResult.ignored;

            if (event is KeyDownEvent) {
              // If the custom tvOS/TV keyboard is open, close it first rather
              // than popping the whole AI panel out from under it.
              if (CustomTVTextField.hasOpenKeyboard) {
                CustomTVTextField.closeTopKeyboard();
                return KeyEventResult.handled;
              }
              // Backspace inside an active text field edits text instead of
              // dismissing the panel (Escape still dismisses).
              if (event.logicalKey == LogicalKeyboardKey.backspace) {
                final focusContext = FocusManager.instance.primaryFocus?.context;
                if (focusContext != null &&
                    focusContext
                            .findAncestorWidgetOfExactType<EditableText>() !=
                        null) {
                  return KeyEventResult.ignored;
                }
              }
              DialogBackSuppressor.markDismissed();
              Navigator.of(dialogCtx).maybePop();
              return KeyEventResult.handled;
            }
            if (event is KeyUpEvent) {
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: SafeArea(
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.all(PlatformDetection.isTV ? 24 : 12),
                child: SizedBox(
                  width: panelWidth.toDouble(),
                  height: double.infinity,
                  child: FocusTraversalGroup(
                    child: Material(
                      color: Colors.transparent,
                      elevation: 16,
                      borderRadius: BorderRadius.circular(20),
                      clipBehavior: Clip.antiAlias,
                      child: AiCompanionPanel(
                        client: client,
                        itemId: itemId,
                        title: title,
                        getPositionTicks: getPositionTicks,
                        onOpenItem: (targetId) =>
                            onOpenItem(dialogCtx, targetId),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim, _, child) {
        final slide = Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));
        return SlideTransition(position: slide, child: child);
      },
    );
  } else {
    await showFocusRestoringModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return FractionallySizedBox(
          heightFactor: 0.84,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: AiCompanionPanel(
              client: client,
              itemId: itemId,
              title: title,
              getPositionTicks: getPositionTicks,
              onOpenItem: (targetId) => onOpenItem(sheetCtx, targetId),
            ),
          ),
        );
      },
    );
  }
}

/// In-player Gemini AI Watch Companion sheet/panel with three modes:
/// 1. AI X-Ray (who's on screen right now + bio + "Also in your library")
/// 2. Spoiler-free Catch Me Up & Q&A (grounded in watched episodes & subtitles up to timestamp)
/// 3. Watching Companion / Sidekick Critic (rolling keyframes + dialogue + switchable personas)
class AiCompanionPanel extends StatefulWidget {
  const AiCompanionPanel({
    super.key,
    required this.client,
    required this.itemId,
    required this.title,
    required this.getPositionTicks,
    required this.onOpenItem,
  });

  final MediaServerClient client;
  final String itemId;
  final String title;
  final int Function() getPositionTicks;
  final void Function(String targetItemId) onOpenItem;

  @override
  State<AiCompanionPanel> createState() => _AiCompanionPanelState();
}

class _AiCompanionPanelState extends State<AiCompanionPanel> {
  late final AiCompanionService _service;
  int _selectedTab = 0;
  late final List<FocusNode> _tabFocusNodes;

  AiCompanionConfig? _config;
  bool _loadingConfig = true;
  String? _configError;
  String _selectedModel = kDefaultGeminiModel;
  bool _savingModel = false;

  // Inline key setup state
  final _keyController = TextEditingController();
  bool _savingKey = false;
  bool _showKeyEditor = false;
  String? _keyStatus;
  String? _localKeyHint;
  String? _localCometKeyHint;

  // Tab 1: X-Ray state
  bool _loadingXRay = false;
  AiXRayResult? _xray;
  Uint8List? _xrayFrameBytes;
  int _xrayScanTargetSec = 0;
  int _xrayElapsedMs = 0;
  Timer? _xrayTimer;

  // Tab 2: Catch Up / Q&A state
  final _askController = TextEditingController();
  bool _loadingAsk = false;
  AiAskResult? _askResult;
  String? _lastQuestion;

  // Tab 3: Companion state
  final _chatController = TextEditingController();
  final _chatScroll = ScrollController();
  bool _loadingChat = false;
  String _persona = 'buddy';
  final List<AiChatTurn> _history = [];
  List<String> _suggestedPrompts = const [];
  String? _chatError;
  int _lastKeyframes = 0;

  @override
  void initState() {
    super.initState();
    _service = AiCompanionService(widget.client);
    _tabFocusNodes = List.generate(
      3,
      (i) => FocusNode(debugLabel: 'ai-companion-tab-$i'),
    );
    final cached = _service.cachedConfig;
    if (cached != null) {
      _config = cached;
      _loadingConfig = false;
      _persona = cached.defaultPersona;
      _selectedModel = cached.model;
      if (cached.ready) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _tabFocusNodes[_selectedTab].canRequestFocus) {
            _tabFocusNodes[_selectedTab].requestFocus();
          }
        });
        unawaited(_runXRay());
      }
      unawaited(_loadConfig(silent: true));
    } else {
      unawaited(_loadConfig());
    }
  }

  @override
  void dispose() {
    _xrayTimer?.cancel();
    for (final node in _tabFocusNodes) {
      node.dispose();
    }
    _keyController.dispose();
    _askController.dispose();
    _chatController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    if (_selectedTab == index) return;
    setState(() => _selectedTab = index);
  }

  Future<void> _loadConfig({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loadingConfig = true;
        _configError = null;
      });
    }
    final cfg = await _service.getConfig();
    final localKey = await _service.loadLocalApiKey();
    final localCometKey = await _service.loadLocalCometApiKey();
    if (!mounted) return;
    final shouldAutoRunXRay =
        cfg != null && cfg.ready && !_loadingXRay && _xray == null;
    setState(() {
      if (cfg != null || !silent) {
        _config = cfg;
      }
      _loadingConfig = false;
      _localKeyHint =
          localKey != null ? AiCompanionService.maskKey(localKey) : null;
      _localCometKeyHint = localCometKey != null
          ? AiCompanionService.maskKey(localCometKey)
          : null;
      if (cfg != null) {
        _persona = cfg.defaultPersona;
        _selectedModel = cfg.model;
      } else if (!silent) {
        _configError =
            'Could not reach Moonbase AI endpoints on this server. Make sure the updated Moonbase plugin is installed.';
      }
    });
    if (shouldAutoRunXRay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tabFocusNodes[_selectedTab].canRequestFocus) {
          _tabFocusNodes[_selectedTab].requestFocus();
        }
      });
      unawaited(_runXRay());
    }
  }

  Future<void> _saveInlineKey({required bool runTest}) async {
    final key = _keyController.text.trim();
    if (key.isEmpty) return;
    final cometKey = isCometApiKey(key);
    final providerLabel = cometKey ? 'CometAPI' : 'Gemini API';
    final targetModel = cometKey && !modelRequiresCometApi(_selectedModel)
        ? 'deepseek-v4.1-flash-1214'
        : _selectedModel;

    setState(() {
      _savingKey = true;
      _keyStatus = 'Saving $providerLabel key…';
    });

    // Always persist locally + sync to Moonbase first so the user never loses
    // their pasted key if the live test fails or needs a server update.
    final saved = await _service.updateUserConfig(
      geminiApiKey: cometKey ? null : key,
      cometApiKey: cometKey ? key : null,
      model: targetModel,
    );
    if (!mounted) return;

    final updatedCfg = saved.config ?? _config;
    setState(() {
      _config = updatedCfg;
      if (saved.config != null) {
        _selectedModel = saved.config!.model;
      } else {
        _selectedModel = targetModel;
      }
      if (cometKey) {
        _localCometKeyHint = AiCompanionService.maskKey(key);
      } else {
        _localKeyHint = AiCompanionService.maskKey(key);
      }
      _keyController.clear();
    });

    if (saved.error != null) {
      setState(() {
        _savingKey = false;
        _keyStatus =
            'Saved on this device, but Moonbase sync failed (${saved.error}).';
      });
      return;
    }

    if (runTest) {
      setState(
        () => _keyStatus =
            '$providerLabel key saved. Testing against ${aiModelDisplayName(_selectedModel)}…',
      );
      final test = await _service.testKey(
        apiKey: cometKey ? null : key,
        cometApiKey: cometKey ? key : null,
        model: _selectedModel,
      );
      if (!mounted) return;
      if (!test.ok) {
        setState(() {
          _savingKey = false;
          _keyStatus =
              '$providerLabel key saved to Moonbase, but live test failed: ${test.error ?? 'Unknown error'}';
        });
        return;
      }
    }

    setState(() {
      _savingKey = false;
      _showKeyEditor = false;
      _keyStatus = null;
    });
    if (_config?.ready == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tabFocusNodes[0].canRequestFocus) {
          _tabFocusNodes[0].requestFocus();
        }
      });
      _runXRay();
    }
  }

  Future<void> _pickModel() async {
    final models = _config?.availableModels ?? kPreferredGeminiModels;
    if (_savingModel || models.isEmpty) return;

    final picked = await showFocusRestoringDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xF5151822),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
        title: const Row(
          children: [
            Icon(Icons.auto_awesome, size: 20, color: Colors.white),
            SizedBox(width: 8),
            Text('Select AI Model', style: TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final modelId in models)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FocusableWrapper(
                      autofocus: modelId == _selectedModel,
                      borderRadius: 12,
                      disableScale: true,
                      autoScroll: true,
                      highlightOnHover: true,
                      descendantsAreFocusable: false,
                      onSelect: () => Navigator.of(dialogCtx).pop(modelId),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: modelId == _selectedModel
                              ? AppColorScheme.accent.withValues(alpha: 0.24)
                              : Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: modelId == _selectedModel
                                ? AppColorScheme.accent.withValues(alpha: 0.8)
                                : Colors.white.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    aiModelDisplayName(modelId),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (aiModelDescription(modelId) != null) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      aiModelDescription(modelId)!,
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: 0.65,
                                        ),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (modelId == _selectedModel)
                              Icon(
                                Icons.check_circle_rounded,
                                color: AppColorScheme.accent,
                                size: 20,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (picked == null || picked == _selectedModel || !mounted) return;
    setState(() {
      _selectedModel = picked;
      _savingModel = true;
    });
    final saved = await _service.updateUserConfig(model: picked);
    if (!mounted) return;
    setState(() {
      _savingModel = false;
      if (saved.config != null) {
        _config = saved.config;
      }
    });
  }

  Future<void> _runXRay() async {
    final ticks = widget.getPositionTicks();
    final sw = Stopwatch()..start();
    _xrayTimer?.cancel();
    setState(() {
      _loadingXRay = true;
      _xrayScanTargetSec = ticks ~/ 10000000;
      _xrayElapsedMs = 0;
    });
    _xrayTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted && _loadingXRay) {
        setState(() => _xrayElapsedMs = sw.elapsedMilliseconds);
      }
    });

    final res = await _service.xray(
      itemId: widget.itemId,
      positionTicks: ticks,
      model: _selectedModel,
    );
    _xrayTimer?.cancel();
    _xrayTimer = null;
    if (!mounted) return;

    Uint8List? decodedFrame;
    if (res.framePreviewBase64 != null) {
      try {
        final raw = res.framePreviewBase64!;
        final clean = raw.contains(',') ? raw.split(',').last : raw;
        decodedFrame = base64Decode(clean);
      } catch (_) {
        decodedFrame = null;
      }
    }

    setState(() {
      _xray = res;
      _xrayFrameBytes = decodedFrame;
      _loadingXRay = false;
    });
  }

  Future<void> _runAsk(String question, {String mode = 'qa'}) async {
    final q = question.trim();
    if (mode == 'qa' && q.isEmpty) return;
    setState(() {
      _loadingAsk = true;
      _lastQuestion = mode == 'catchup' && q.isEmpty
          ? 'Catch me up (spoiler-free)'
          : q;
    });
    _askController.clear();
    final res = await _service.ask(
      itemId: widget.itemId,
      positionTicks: widget.getPositionTicks(),
      question: q,
      mode: mode,
      model: _selectedModel,
    );
    if (!mounted) return;
    setState(() {
      _askResult = res;
      _loadingAsk = false;
    });
  }

  Future<void> _sendCompanion(String text) async {
    final msg = text.trim();
    if (msg.isEmpty || _loadingChat) return;
    _chatController.clear();
    final priorHistory = List<AiChatTurn>.from(_history);
    setState(() {
      _loadingChat = true;
      _chatError = null;
      _suggestedPrompts = const [];
      _history.add(AiChatTurn(role: 'user', text: msg));
    });
    _scrollChatToBottom();

    final res = await _service.companion(
      itemId: widget.itemId,
      positionTicks: widget.getPositionTicks(),
      message: msg,
      persona: _persona,
      history: priorHistory,
      model: _selectedModel,
    );
    if (!mounted) return;
    setState(() {
      _loadingChat = false;
      if (res.success) {
        _lastKeyframes = res.keyframesSampled;
        _suggestedPrompts = res.suggestedPrompts;
        _history.add(AiChatTurn(role: 'model', text: res.reply));
      } else {
        _chatError = res.error ?? 'Companion failed to respond.';
      }
    });
    _scrollChatToBottom();
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScroll.hasClients) {
        _chatScroll.animateTo(
          _chatScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _formatSeconds(int sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final posSec = widget.getPositionTicks() ~/ 10000000;
    return Material(
      color: const Color(0xEE12141C),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome,
                        color: AppColorScheme.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'AI Watch Companion',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (!_loadingConfig &&
                          _config != null &&
                          _config!.allowUserKeys) ...[
                        _AiIconButton(
                          icon: _showKeyEditor
                              ? Icons.arrow_back_rounded
                              : Icons.vpn_key_outlined,
                          color:
                              (_config!.hasPersonalKey ||
                                  _config!.hasCometApiKey ||
                                  _localKeyHint != null ||
                                  _localCometKeyHint != null)
                              ? Colors.greenAccent
                              : Colors.amberAccent,
                          tooltip: _showKeyEditor
                              ? 'Back to AI Companion'
                              : 'API Keys (Gemini / CometAPI)',
                          onPressed: () => setState(() {
                            _showKeyEditor = !_showKeyEditor;
                            _keyStatus = null;
                          }),
                        ),
                        const SizedBox(width: 6),
                      ],
                      _AiIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.title} • ${_formatSeconds(posSec)} • Spoiler-safe',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (!_loadingConfig && _config != null) ...[
                        const SizedBox(width: 8),
                        _AiModelPill(
                          label: aiModelDisplayName(_selectedModel),
                          busy: _savingModel,
                          onPressed: _pickModel,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            if (_loadingConfig)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_configError != null)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _configError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 16),
                        _AiPrimaryButton(
                          label: 'Retry',
                          icon: Icons.refresh_rounded,
                          autofocus: true,
                          onPressed: _loadConfig,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_config != null && (!_config!.ready || _showKeyEditor))
              Expanded(child: _buildKeySetup())
            else ...[
              _buildTabBar(),
              Expanded(
                child: IndexedStack(
                  index: _selectedTab,
                  children: [
                    _buildXRayTab(),
                    _buildAskTab(),
                    _buildCompanionTab(),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    const tabMeta = [
      (Icons.person_search_rounded, 'X-Ray'),
      (Icons.history_edu_rounded, 'Catch Up'),
      (Icons.forum_outlined, 'Companion'),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < tabMeta.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: FocusableWrapper(
                focusNode: _tabFocusNodes[i],
                autofocus: i == _selectedTab,
                borderRadius: 12,
                disableScale: true,
                highlightOnHover: true,
                descendantsAreFocusable: false,
                onSelect: () => _selectTab(i),
                onNavigateLeft: i > 0
                    ? () => _tabFocusNodes[i - 1].requestFocus()
                    : null,
                onNavigateRight: i < tabMeta.length - 1
                    ? () => _tabFocusNodes[i + 1].requestFocus()
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedTab == i
                        ? AppColorScheme.accent.withValues(alpha: 0.24)
                        : Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _selectedTab == i
                          ? AppColorScheme.accent.withValues(alpha: 0.7)
                          : Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        tabMeta[i].$1,
                        size: 16,
                        color: _selectedTab == i
                            ? AppColorScheme.accent
                            : Colors.white70,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          tabMeta[i].$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _selectedTab == i
                                ? Colors.white
                                : Colors.white70,
                            fontSize: 13,
                            fontWeight: _selectedTab == i
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildKeySetup() {
    final allowUser = _config?.allowUserKeys ?? true;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.vpn_key_rounded, color: AppColorScheme.accent, size: 36),
          const SizedBox(height: 12),
          const Text(
            'Connect your AI API Key',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            allowUser
                ? 'Paste a CometAPI key (sk-…) for DeepSeek V4.1 Flash (12-14) & Gemini models, or a Google AI Studio key (AIza…) for Gemini directly. Keys are stored privately on your server and sync across Apple TV, Mac, mobile, and web.'
                : 'Personal API keys are disabled by the server admin. Ask your admin to set a fallback Gemini or CometAPI key in Moonbase settings.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
            ),
          ),
          if (allowUser) ...[
            if (_config?.hasPersonalKey == true ||
                _localKeyHint != null ||
                _config?.hasCometApiKey == true ||
                _localCometKeyHint != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.greenAccent.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  children: [
                    if (_config?.hasCometApiKey == true ||
                        _localCometKeyHint != null)
                      Text(
                        'CometAPI key: ${_config?.cometApiKeyHint ?? _localCometKeyHint ?? '••••'}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (_config?.hasPersonalKey == true ||
                        _localKeyHint != null)
                      Text(
                        'Gemini key: ${_config?.personalKeyHint ?? _localKeyHint ?? '••••'}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _AiTextInput(
              controller: _keyController,
              hint: 'Paste sk-… (CometAPI) or AIza… (Gemini)',
              obscureText: true,
              enabled: !_savingKey,
              autofocus: true,
              onSubmitted: (_) => _saveInlineKey(runTest: false),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _AiPrimaryButton(
                    label: _savingKey ? 'Saving…' : 'Save Key',
                    icon: Icons.save_rounded,
                    busy: _savingKey,
                    onPressed: _savingKey
                        ? null
                        : () => _saveInlineKey(runTest: false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _AiPrimaryButton(
                    label: 'Save & Test',
                    icon: Icons.check_circle_outline,
                    onPressed: _savingKey
                        ? null
                        : () => _saveInlineKey(runTest: true),
                  ),
                ),
              ],
            ),
            if (_keyStatus != null) ...[
              const SizedBox(height: 10),
              Text(
                _keyStatus!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildXRayTab() {
    if (_loadingXRay) {
      final secText = (_xrayElapsedMs / 1000).toStringAsFixed(1);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              'Capturing frame at ${_formatSeconds(_xrayScanTargetSec)} & identifying cast…',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 6),
            Text(
              '${aiModelDisplayName(_selectedModel)} • ${secText}s',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.45),
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      );
    }

    final res = _xray;
    if (res == null) {
      return Center(
        child: _AiPrimaryButton(
          label: 'Scan Current Frame',
          icon: Icons.person_search_rounded,
          onPressed: _runXRay,
        ),
      );
    }

    if (!res.success) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              res.error ?? 'X-Ray failed.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.redAccent),
            ),
            const SizedBox(height: 12),
            _AiPrimaryButton(
              label: 'Retry',
              icon: Icons.refresh_rounded,
              onPressed: _runXRay,
            ),
          ],
        ),
      );
    }

    final imageApi = widget.client.imageApi;
    final elapsedText = res.elapsedMs != null
        ? '${(res.elapsedMs! / 1000).toStringAsFixed(1)}s'
        : null;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Frame grounding status bar + optional captured frame thumbnail
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: (res.frameCaptured ? Colors.green : Colors.amber)
                .withValues(alpha: 0.12),
            borderRadius: AppRadius.circular(10),
            border: Border.all(
              color: (res.frameCaptured ? Colors.greenAccent : Colors.amberAccent)
                  .withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Icon(
                res.frameCaptured
                    ? Icons.videocam_outlined
                    : Icons.warning_amber_rounded,
                size: 15,
                color: res.frameCaptured
                    ? Colors.greenAccent
                    : Colors.amberAccent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  res.frameCaptured
                      ? [
                          'Frame captured at ${_formatSeconds(res.positionSeconds)}',
                          ?elapsedText,
                        ].join(' • ')
                      : 'Screen frame was NOT captured — server fell back to metadata only',
                  style: TextStyle(
                    color: res.frameCaptured
                        ? Colors.greenAccent
                        : Colors.amberAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _AiIconButton(
                icon: Icons.refresh_rounded,
                color: AppColorScheme.accent,
                tooltip: 'Re-scan current frame',
                onPressed: _runXRay,
              ),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_xrayFrameBytes != null) ...[
              ClipRRect(
                borderRadius: AppRadius.circular(8),
                child: Container(
                  width: 112,
                  height: 63,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                    borderRadius: AppRadius.circular(8),
                  ),
                  child: Image.memory(
                    _xrayFrameBytes!,
                    width: 112,
                    height: 63,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: _AiMarkdown(
                data: res.sceneSummary.isNotEmpty
                    ? res.sceneSummary
                    : 'Frame analyzed at ${_formatSeconds(res.positionSeconds)}.',
                fontSize: 13.5,
                compact: true,
                selectable: false,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          [
            if (res.castImagesMatched > 0)
              '${res.castImagesMatched} cast portraits compared',
            aiModelDisplayName(
              res.model.isNotEmpty ? res.model : _selectedModel,
            ),
          ].join(' • '),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5),
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 12),
        if (res.actors.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'No cast member was clearly visible in this frame. Try advancing a couple seconds and tapping Re-scan.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          )
        else
          for (final actor in res.actors)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FocusableWrapper(
                    borderRadius: 10,
                    autoScroll: true,
                    disableScale: true,
                    highlightOnHover: true,
                    descendantsAreFocusable: false,
                    onSelect:
                        actor.personId != null && actor.personId!.isNotEmpty
                        ? () => widget.onOpenItem(actor.personId!)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child:
                                actor.personId != null &&
                                    actor.personId!.isNotEmpty
                                ? Image.network(
                                    imageApi.getPrimaryImageUrl(
                                      actor.personId!,
                                      maxHeight: 160,
                                    ),
                                    width: 52,
                                    height: 72,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        _actorPlaceholder(),
                                  )
                                : _actorPlaceholder(),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        actor.name,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _confidenceColor(
                                          actor.confidence,
                                        ).withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        actor.confidence,
                                        style: TextStyle(
                                          color: _confidenceColor(
                                            actor.confidence,
                                          ),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (actor.character.isNotEmpty)
                                  Text(
                                    'as ${actor.character}',
                                    style: TextStyle(
                                      color: AppColorScheme.accent,
                                      fontSize: 13,
                                    ),
                                  ),
                                if (actor.sceneNote.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: _AiMarkdown(
                                      data: actor.sceneNote,
                                      fontSize: 12,
                                      textColor: Colors.white.withValues(
                                        alpha: 0.74,
                                      ),
                                      compact: true,
                                      selectable: false,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (actor.bio.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _AiMarkdown(
                      data: actor.bio,
                      fontSize: 12.5,
                      textColor: Colors.white.withValues(alpha: 0.86),
                      compact: true,
                      selectable: !PlatformDetection.isTV,
                    ),
                  ],
                  if (actor.knownFor.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Known for: ${actor.knownFor.join(', ')}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (actor.libraryCredits.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final credit in actor.libraryCredits)
                          _AiChip(
                            label: credit.year != null
                                ? '${credit.name} (${credit.year})'
                                : credit.name,
                            icon: Icons.movie_outlined,
                            onPressed: () => widget.onOpenItem(credit.itemId),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildAskTab() {
    final quickChips = [
      ('Catch me up (spoiler-free)', 'catchup'),
      ('What just happened in this scene?', 'qa'),
      ('Who are the key characters so far?', 'qa'),
      ('Why is there tension here?', 'qa'),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (label, mode) in quickChips)
                _AiChip(
                  label: label,
                  onPressed: _loadingAsk
                      ? null
                      : () => _runAsk(
                          mode == 'catchup' ? '' : label,
                          mode: mode,
                        ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loadingAsk
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 10),
                      Text(
                        'Reading watched episodes & dialogue up to now…',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                )
              : _askResult == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Ask anything about the plot or characters — answers are strictly locked to what you have watched so far (zero spoilers).',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 13,
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    if (_lastQuestion != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _lastQuestion!,
                          style: TextStyle(
                            color: AppColorScheme.accent,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    if (_askResult!.success) ...[
                      _buildReadableCard(_askResult!.answer),
                      const SizedBox(height: 8),
                      Text(
                        'Spoiler-safe cutoff: ${_formatSeconds(_askResult!.spoilerCutoffSeconds)}'
                        ' • ${_askResult!.watchedEpisodesUsed} prior watched ep(s)'
                        ' • ${_askResult!.subtitleLinesUsed} subtitle lines',
                        style: TextStyle(
                          color: Colors.greenAccent.withValues(alpha: 0.8),
                          fontSize: 11,
                        ),
                      ),
                    ] else
                      Text(
                        _askResult!.error ?? 'Request failed.',
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                  ],
                ),
        ),
        _buildInputBar(
          controller: _askController,
          hint: 'Ask about the plot or characters…',
          busy: _loadingAsk,
          onSend: () => _runAsk(_askController.text, mode: 'qa'),
        ),
      ],
    );
  }

  Widget _buildCompanionTab() {
    final personas = _config?.personas ?? const <AiPersona>[];
    final activePersona = personas.where((p) => p.id == _persona).firstOrNull;

    return Column(
      children: [
        // Persona switcher
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (final p in personas)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _AiChip(
                    label: p.name,
                    selected: _persona == p.id,
                    onPressed: () => setState(() => _persona = p.id),
                  ),
                ),
            ],
          ),
        ),
        if (_history.isEmpty && activePersona != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  activePersona.tagline,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final prompt in activePersona.quickPrompts)
                      _AiChip(
                        label: prompt,
                        onPressed: _loadingChat
                            ? null
                            : () => _sendCompanion(prompt),
                      ),
                  ],
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _chatScroll,
            padding: const EdgeInsets.all(12),
            itemCount: _history.length + (_loadingChat ? 1 : 0),
            itemBuilder: (_, idx) {
              if (idx >= _history.length) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Scanning keyframes & reacting…',
                        style: TextStyle(color: Colors.white60, fontSize: 12.5),
                      ),
                    ],
                  ),
                );
              }
              final turn = _history[idx];
              final isUser = turn.role == 'user';
              final bubble = Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 10,
                ),
                constraints: BoxConstraints(
                  maxWidth: PlatformDetection.isTV ? 440 : 370,
                ),
                decoration: BoxDecoration(
                  color: isUser
                      ? AppColorScheme.accent.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.07),
                  borderRadius: AppRadius.circular(14),
                  border: Border.all(
                    color: isUser
                        ? AppColorScheme.accent.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: isUser
                    ? Text(
                        turn.text,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          height: 1.4,
                        ),
                      )
                    : _AiMarkdown(
                        data: turn.text,
                        fontSize: PlatformDetection.isTV ? 14 : 13.5,
                        selectable: !PlatformDetection.isTV,
                      ),
              );
              return Align(
                alignment: isUser
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: PlatformDetection.isTV
                    ? FocusableWrapper(
                        borderRadius: 12,
                        autoScroll: true,
                        disableScale: true,
                        descendantsAreFocusable: false,
                        child: bubble,
                      )
                    : bubble,
              );
            },
          ),
        ),
        if (!_loadingChat && _suggestedPrompts.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              children: [
                for (final prompt in _suggestedPrompts)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _AiChip(
                      label: prompt,
                      onPressed: () => _sendCompanion(prompt),
                    ),
                  ),
              ],
            ),
          ),
        if (_chatError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(
              _chatError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        if (_lastKeyframes > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              'Context: $_lastKeyframes recent keyframes + rolling dialogue',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.45),
                fontSize: 10.5,
              ),
            ),
          ),
        _buildInputBar(
          controller: _chatController,
          hint: 'Comment on what is happening…',
          busy: _loadingChat,
          onSend: () => _sendCompanion(_chatController.text),
        ),
      ],
    );
  }

  /// Renders long-form Markdown answers cleanly across TV (focus-scrollable
  /// blocks for the Siri Remote) and Desktop/Mobile (selectable Markdown).
  Widget _buildReadableCard(String text) {
    if (!PlatformDetection.isTV) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: AppRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
        ),
        child: _AiMarkdown(
          data: text,
          fontSize: 13.5,
          selectable: true,
        ),
      );
    }

    final blocks = _splitMarkdownBlocks(text);
    if (blocks.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          FocusableWrapper(
            borderRadius: 12,
            autoScroll: true,
            disableScale: true,
            descendantsAreFocusable: false,
            child: Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: AppRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: _AiMarkdown(
                data: blocks[i],
                fontSize: 14.5,
                selectable: false,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Splits Markdown on blank lines outside fenced code blocks so TV focus can
  /// scroll long responses smoothly without slicing inside lists or code fences.
  List<String> _splitMarkdownBlocks(String text) {
    final blocks = <String>[];
    final current = StringBuffer();
    var inFence = false;

    void flush() {
      final value = current.toString().trim();
      if (value.isNotEmpty) blocks.add(value);
      current.clear();
    }

    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('```')) {
        inFence = !inFence;
      }
      if (!inFence && trimmed.isEmpty) {
        flush();
      } else {
        if (current.isNotEmpty) current.writeln();
        current.write(line);
      }
    }
    flush();
    return blocks;
  }

  Widget _buildInputBar({
    required TextEditingController controller,
    required String hint,
    required bool busy,
    required VoidCallback onSend,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _AiTextInput(
              controller: controller,
              hint: hint,
              enabled: !busy,
              onSubmitted: (_) => onSend(),
            ),
          ),
          const SizedBox(width: 8),
          _AiIconButton(
            icon: Icons.send_rounded,
            color: AppColorScheme.accent,
            tooltip: 'Send',
            onPressed: busy ? null : onSend,
          ),
        ],
      ),
    );
  }

  Widget _actorPlaceholder() {
    return Container(
      width: 52,
      height: 72,
      color: Colors.white12,
      child: const Icon(Icons.person, color: Colors.white38),
    );
  }

  Color _confidenceColor(String conf) {
    return switch (conf.toLowerCase()) {
      'high' => Colors.greenAccent,
      'low' => Colors.orangeAccent,
      _ => Colors.lightBlueAccent,
    };
  }
}

/// Moonfin-styled Markdown renderer for AI responses (bold, italic, headings,
/// accent-tinted bullets and blockquotes, inline code, and clean spacing).
class _AiMarkdown extends StatelessWidget {
  const _AiMarkdown({
    required this.data,
    this.fontSize = 13.5,
    this.textColor,
    this.compact = false,
    this.selectable = false,
  });

  final String data;
  final double fontSize;
  final Color? textColor;
  final bool compact;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final accent = AppColorScheme.accent;
    final bodyColor = textColor ?? Colors.white.withValues(alpha: 0.92);
    final mutedColor = Colors.white.withValues(alpha: 0.72);
    final bodyStyle = TextStyle(
      color: bodyColor,
      fontSize: fontSize,
      height: compact ? 1.38 : 1.48,
    );

    return MarkdownBody(
      data: data,
      shrinkWrap: true,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      selectable: selectable,
      // Prevent AI responses from fetching arbitrary external images.
      imageBuilder: (_, _, _) => const SizedBox.shrink(),
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: bodyStyle,
        pPadding: EdgeInsets.zero,
        h1: TextStyle(
          color: Colors.white,
          fontSize: fontSize + 3.5,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        h1Padding: const EdgeInsets.only(top: 6, bottom: 2),
        h2: TextStyle(
          color: Colors.white,
          fontSize: fontSize + 2,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        h2Padding: const EdgeInsets.only(top: 6, bottom: 2),
        h3: TextStyle(
          color: accent,
          fontSize: fontSize + 0.5,
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        h3Padding: const EdgeInsets.only(top: 4, bottom: 2),
        strong: bodyStyle.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
        em: bodyStyle.copyWith(
          fontStyle: FontStyle.italic,
          color: Colors.white.withValues(alpha: 0.88),
        ),
        del: bodyStyle.copyWith(
          color: mutedColor,
          decoration: TextDecoration.lineThrough,
        ),
        a: bodyStyle.copyWith(
          color: accent,
          decoration: TextDecoration.underline,
          decorationColor: accent.withValues(alpha: 0.6),
        ),
        listBullet: TextStyle(
          color: accent,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: compact ? 1.38 : 1.48,
        ),
        listIndent: 18,
        blockquote: bodyStyle.copyWith(
          color: mutedColor,
          fontStyle: FontStyle.italic,
        ),
        blockquoteDecoration: BoxDecoration(
          color: accent.withValues(alpha: 0.08),
          borderRadius: AppRadius.circular(8),
          border: Border(
            left: BorderSide(color: accent.withValues(alpha: 0.75), width: 3),
          ),
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        code: TextStyle(
          fontFamily: 'monospace',
          fontSize: fontSize - 1,
          color: Colors.white,
          backgroundColor: Colors.white.withValues(alpha: 0.1),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          borderRadius: AppRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
        ),
        blockSpacing: compact ? 5 : 9,
      ),
    );
  }
}

class _AiModelPill extends StatelessWidget {
  const _AiModelPill({
    required this.label,
    this.busy = false,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Switch Gemini model',
      child: FocusableWrapper(
        borderRadius: 16,
        disableScale: true,
        highlightOnHover: true,
        descendantsAreFocusable: false,
        semanticLabel: 'Switch Gemini model: $label',
        onSelect: busy ? null : onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              else
                Icon(
                  Icons.tune_rounded,
                  size: 13,
                  color: AppColorScheme.accent,
                ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 135),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.arrow_drop_down_rounded,
                size: 16,
                color: Colors.white70,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AiChip extends StatelessWidget {
  const _AiChip({
    required this.label,
    this.icon,
    this.selected = false,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    return FocusableWrapper(
      borderRadius: 20,
      autoScroll: true,
      disableScale: !PlatformDetection.isTV,
      highlightOnHover: true,
      descendantsAreFocusable: false,
      onSelect: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColorScheme.accent.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: disabled ? 0.04 : 0.09),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppColorScheme.accent.withValues(alpha: 0.8)
                : Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: selected ? AppColorScheme.accent : Colors.white70,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: disabled
                      ? Colors.white38
                      : (selected ? Colors.white : Colors.white.withValues(alpha: 0.9)),
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiIconButton extends StatelessWidget {
  const _AiIconButton({
    required this.icon,
    required this.tooltip,
    this.color = Colors.white70,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: FocusableWrapper(
        borderRadius: 20,
        disableScale: true,
        highlightOnHover: true,
        descendantsAreFocusable: false,
        semanticLabel: tooltip,
        onSelect: onPressed,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(20),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 20,
            color: onPressed == null ? Colors.white24 : color,
          ),
        ),
      ),
    );
  }
}

class _AiPrimaryButton extends StatelessWidget {
  const _AiPrimaryButton({
    required this.label,
    required this.icon,
    this.autofocus = false,
    this.busy = false,
    this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool autofocus;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FocusableWrapper(
      autofocus: autofocus,
      borderRadius: 12,
      disableScale: !PlatformDetection.isTV,
      highlightOnHover: true,
      descendantsAreFocusable: false,
      onSelect: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: onPressed == null
              ? Colors.white.withValues(alpha: 0.08)
              : AppColorScheme.accent.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: onPressed == null
                ? Colors.white.withValues(alpha: 0.1)
                : AppColorScheme.accent.withValues(alpha: 0.75),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text input that uses tvOS/TV native keyboard + Siri dictation via
/// [CustomTVTextField] on TV platforms, and a hotkey-isolated [TextField]
/// on desktop/mobile/web.
class _AiTextInput extends StatefulWidget {
  const _AiTextInput({
    required this.controller,
    required this.hint,
    this.obscureText = false,
    this.enabled = true,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscureText;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_AiTextInput> createState() => _AiTextInputState();
}

class _AiTextInputState extends State<_AiTextInput> {
  final _tvFieldKey = GlobalKey<CustomTVTextFieldState>();
  final _focusNode = FocusNode(debugLabel: 'ai-companion-text-input');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformDetection.isTV) {
      return Focus(
        onKeyEvent: (_, event) {
          // Keep Escape working to close the panel while blocking playback
          // shortcuts (Space, arrows, etc.) from leaking out while typing.
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.skipRemainingHandlers;
        },
        child: DefaultTextEditingShortcuts(
          child: TextField(
            controller: widget.controller,
            enabled: widget.enabled,
            autofocus: widget.autofocus,
            obscureText: widget.obscureText,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: const TextStyle(color: Colors.white38),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.08),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                  color: AppColorScheme.accent.withValues(alpha: 0.8),
                ),
              ),
            ),
            onSubmitted: widget.onSubmitted,
          ),
        ),
      );
    }

    final keyboardStyle = GetIt.instance.isRegistered<UserPreferences>()
        ? GetIt.instance<UserPreferences>().get(UserPreferences.keyboardStyle)
        : KeyboardStyle.docked;

    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: (node, event) {
        if (event.logicalKey.isBackKey) {
          if (event is KeyDownEvent &&
              (_tvFieldKey.currentState?.isKeyboardVisible ?? false)) {
            _tvFieldKey.currentState?.closeKeyboard();
            node.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (event.isActionable && event.logicalKey.isSelectKey) {
          if (!widget.enabled) return KeyEventResult.handled;
          if (!node.hasFocus) node.requestFocus();
          _tvFieldKey.currentState?.openKeyboard();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () {
          if (!widget.enabled) return;
          if (!_focusNode.hasFocus) _focusNode.requestFocus();
          _tvFieldKey.currentState?.openKeyboard();
        },
        child: ListenableBuilder(
          listenable: _focusNode,
          builder: (_, _) => CustomTVTextField(
            key: _tvFieldKey,
            controller: widget.controller,
            isFocused: _focusNode.hasFocus,
            inputPurpose: widget.obscureText
                ? InputPurpose.password
                : InputPurpose.text,
            textFieldType: widget.obscureText
                ? TextFieldType.password
                : TextFieldType.other,
            keyboardType: KeyboardType.alphabetic,
            keyboardStyle: keyboardStyle,
            hint: widget.hint,
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            borderColor: Colors.white.withValues(alpha: 0.14),
            focusedBorderColor: AppColorScheme.accent,
            hintStyle: const TextStyle(color: Colors.white38, fontSize: 13.5),
            textStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
            popParentOnKeyboardClose: false,
            onFieldSubmitted: (v) => widget.onSubmitted?.call(v),
          ),
        ),
      ),
    );
  }
}
