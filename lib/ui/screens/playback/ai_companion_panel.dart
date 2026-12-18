import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/ai_companion_models.dart';
import '../../../data/services/ai_companion_service.dart';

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

class _AiCompanionPanelState extends State<AiCompanionPanel>
    with SingleTickerProviderStateMixin {
  late final AiCompanionService _service;
  late final TabController _tabs;

  AiCompanionConfig? _config;
  bool _loadingConfig = true;
  String? _configError;

  // Inline key setup state
  final _keyController = TextEditingController();
  bool _savingKey = false;
  String? _keyStatus;

  // Tab 1: X-Ray state
  bool _loadingXRay = false;
  AiXRayResult? _xray;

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
  String? _chatError;
  int _lastKeyframes = 0;

  @override
  void initState() {
    super.initState();
    _service = AiCompanionService(widget.client);
    _tabs = TabController(length: 3, vsync: this);
    _loadConfig();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _keyController.dispose();
    _askController.dispose();
    _chatController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    setState(() {
      _loadingConfig = true;
      _configError = null;
    });
    final cfg = await _service.getConfig();
    if (!mounted) return;
    setState(() {
      _config = cfg;
      _loadingConfig = false;
      if (cfg != null) {
        _persona = cfg.defaultPersona;
      } else {
        _configError =
            'Could not reach Moonbase AI endpoints on this server. Make sure the updated Moonbase plugin is installed.';
      }
    });
    if (cfg != null && cfg.ready) {
      _runXRay();
    }
  }

  Future<void> _saveInlineKey() async {
    final key = _keyController.text.trim();
    if (key.isEmpty) return;
    setState(() {
      _savingKey = true;
      _keyStatus = 'Testing Gemini API key…';
    });
    final test = await _service.testKey(apiKey: key);
    if (!mounted) return;
    if (!test.ok) {
      setState(() {
        _savingKey = false;
        _keyStatus = test.error ?? 'Key test failed.';
      });
      return;
    }
    final updated = await _service.updateUserConfig(geminiApiKey: key);
    if (!mounted) return;
    setState(() {
      _savingKey = false;
      _config = updated ?? _config;
      _keyStatus = null;
      _keyController.clear();
    });
    if (_config?.ready == true) {
      _runXRay();
    }
  }

  Future<void> _runXRay() async {
    setState(() => _loadingXRay = true);
    final res = await _service.xray(
      itemId: widget.itemId,
      positionTicks: widget.getPositionTicks(),
    );
    if (!mounted) return;
    setState(() {
      _xray = res;
      _loadingXRay = false;
    });
  }

  Future<void> _runAsk(String question, {String mode = 'qa'}) async {
    final q = question.trim();
    if (mode == 'qa' && q.isEmpty) return;
    setState(() {
      _loadingAsk = true;
      _lastQuestion = mode == 'catchup' && q.isEmpty ? 'Catch me up (spoiler-free)' : q;
    });
    _askController.clear();
    final res = await _service.ask(
      itemId: widget.itemId,
      positionTicks: widget.getPositionTicks(),
      question: q,
      mode: mode,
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
      _history.add(AiChatTurn(role: 'user', text: msg));
    });
    _scrollChatToBottom();

    final res = await _service.companion(
      itemId: widget.itemId,
      positionTicks: widget.getPositionTicks(),
      message: msg,
      persona: _persona,
      history: priorHistory,
    );
    if (!mounted) return;
    setState(() {
      _loadingChat = false;
      if (res.success) {
        _lastKeyframes = res.keyframesSampled;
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
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome, color: AppColorScheme.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'AI Watch Companion',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${widget.title} • ${_formatSeconds(posSec)} (spoiler-safe)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            if (_loadingConfig)
              const Expanded(
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_configError != null)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _configError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
              )
            else if (_config != null && !_config!.ready)
              Expanded(child: _buildKeySetup())
            else ...[
              TabBar(
                controller: _tabs,
                indicatorColor: AppColorScheme.accent,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white54,
                tabs: const [
                  Tab(icon: Icon(Icons.person_search, size: 18), text: 'X-Ray'),
                  Tab(icon: Icon(Icons.history_edu, size: 18), text: 'Catch Up'),
                  Tab(icon: Icon(Icons.forum_outlined, size: 18), text: 'Companion'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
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
            'Connect your Gemini API Key',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            allowUser
                ? 'Your personal Gemini API key is stored privately for your account on this server and syncs across all your Moonfin devices (TV, phone, web). Get a free key at aistudio.google.com.'
                : 'Personal API keys are disabled by the server admin. Ask your admin to set a fallback Gemini key in Moonbase settings.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 13),
          ),
          if (allowUser) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _keyController,
              obscureText: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'AIzaSy…',
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.08),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onSubmitted: (_) => _saveInlineKey(),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _savingKey ? null : _saveInlineKey,
              icon: _savingKey
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_circle_outline),
              label: const Text('Test & Save Key'),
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
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Scanning current frame & cast…', style: TextStyle(color: Colors.white70)),
          ],
        ),
      );
    }

    final res = _xray;
    if (res == null) {
      return Center(
        child: ElevatedButton.icon(
          onPressed: _runXRay,
          icon: const Icon(Icons.person_search),
          label: const Text('Scan Current Frame'),
        ),
      );
    }

    if (!res.success) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(res.error ?? 'X-Ray failed.', style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _runXRay, child: const Text('Retry')),
          ],
        ),
      );
    }

    final imageApi = widget.client.imageApi;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                res.sceneSummary.isNotEmpty
                    ? res.sceneSummary
                    : 'Frame analyzed at ${_formatSeconds(res.positionSeconds)}.',
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(Icons.refresh, color: AppColorScheme.accent),
              tooltip: 'Re-scan current frame',
              onPressed: _runXRay,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'At ${_formatSeconds(res.positionSeconds)} • ${res.castImagesMatched} cast portraits compared • ${res.model}',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11),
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
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: actor.personId != null && actor.personId!.isNotEmpty
                            ? Image.network(
                                imageApi.getPrimaryImageUrl(actor.personId!, maxHeight: 160),
                                width: 52,
                                height: 72,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => _actorPlaceholder(),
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
                                  child: InkWell(
                                    onTap: actor.personId != null
                                        ? () => widget.onOpenItem(actor.personId!)
                                        : null,
                                    child: Text(
                                      actor.name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: _confidenceColor(actor.confidence).withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    actor.confidence,
                                    style: TextStyle(
                                      color: _confidenceColor(actor.confidence),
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
                                style: TextStyle(color: AppColorScheme.accent, fontSize: 13),
                              ),
                            if (actor.sceneNote.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  actor.sceneNote,
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (actor.bio.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      actor.bio,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5),
                    ),
                  ],
                  if (actor.knownFor.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Known for: ${actor.knownFor.join(', ')}',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12),
                    ),
                  ],
                  if (actor.libraryCredits.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final credit in actor.libraryCredits)
                          ActionChip(
                            label: Text(
                              credit.year != null ? '${credit.name} (${credit.year})' : credit.name,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            avatar: const Icon(Icons.movie_outlined, size: 14),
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
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (label, mode) in quickChips)
                ActionChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  onPressed: _loadingAsk ? null : () => _runAsk(mode == 'catchup' ? '' : label, mode: mode),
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
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 13),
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
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: SelectableText(
                              _askResult!.answer,
                              style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Spoiler-safe cutoff: ${_formatSeconds(_askResult!.spoilerCutoffSeconds)}'
                            ' • ${_askResult!.watchedEpisodesUsed} prior watched ep(s)'
                            ' • ${_askResult!.subtitleLinesUsed} subtitle lines',
                            style: TextStyle(color: Colors.greenAccent.withValues(alpha: 0.8), fontSize: 11),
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
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (final p in personas)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(p.name, style: const TextStyle(fontSize: 12)),
                    selected: _persona == p.id,
                    onSelected: (_) => setState(() => _persona = p.id),
                  ),
                ),
            ],
          ),
        ),
        if (_history.isEmpty && activePersona != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  activePersona.tagline,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 12),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final prompt in activePersona.quickPrompts)
                      ActionChip(
                        label: Text(prompt, style: const TextStyle(fontSize: 12)),
                        onPressed: _loadingChat ? null : () => _sendCompanion(prompt),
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
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 10),
                      Text('Scanning keyframes & reacting…', style: TextStyle(color: Colors.white60, fontSize: 12.5)),
                    ],
                  ),
                );
              }
              final turn = _history[idx];
              final isUser = turn.role == 'user';
              return Align(
                alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  constraints: const BoxConstraints(maxWidth: 340),
                  decoration: BoxDecoration(
                    color: isUser
                        ? AppColorScheme.accent.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    turn.text,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4),
                  ),
                ),
              );
            },
          ),
        ),
        if (_chatError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(_chatError!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
          ),
        if (_lastKeyframes > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              'Context: $_lastKeyframes recent keyframes + rolling dialogue',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 10.5),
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

  Widget _buildInputBar({
    required TextEditingController controller,
    required String hint,
    required bool busy,
    required VoidCallback onSend,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.1))),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: !busy,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: const TextStyle(color: Colors.white38),
                isDense: true,
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.08),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (_) => onSend(),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(Icons.send_rounded, color: AppColorScheme.accent),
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
