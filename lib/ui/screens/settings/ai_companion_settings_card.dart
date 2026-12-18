import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/ai_companion_models.dart';
import '../../../data/services/ai_companion_service.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/focus/focusable_wrapper.dart';
import '../../widgets/overlay_sheet.dart';

/// Settings card inside Moonbase Plugin Settings for managing the user's
/// personal BYOK Gemini API key, model, and default Watching Companion persona.
class AiCompanionSettingsCard extends StatefulWidget {
  const AiCompanionSettingsCard({super.key});

  @override
  State<AiCompanionSettingsCard> createState() =>
      _AiCompanionSettingsCardState();
}

class _AiCompanionSettingsCardState extends State<AiCompanionSettingsCard> {
  AiCompanionConfig? _config;
  bool _loading = true;
  bool _busy = false;
  String? _statusMsg;
  String? _localKeyHint;
  String? _localCometKeyHint;
  final _keyController = TextEditingController();
  final _tvFieldKey = GlobalKey<CustomTVTextFieldState>();
  final _keyFocusNode = FocusNode(debugLabel: 'ai-settings-key-input');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyFocusNode.dispose();
    _keyController.dispose();
    super.dispose();
  }

  AiCompanionService? _service() {
    if (!GetIt.instance.isRegistered<MediaServerClient>()) return null;
    return AiCompanionService(GetIt.instance<MediaServerClient>());
  }

  Future<void> _load() async {
    final svc = _service();
    if (svc == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final cfg = await svc.getConfig();
    final localKey = await svc.loadLocalApiKey();
    final localCometKey = await svc.loadLocalCometApiKey();
    if (!mounted) return;
    setState(() {
      _config = cfg;
      _localKeyHint =
          localKey != null ? AiCompanionService.maskKey(localKey) : null;
      _localCometKeyHint = localCometKey != null
          ? AiCompanionService.maskKey(localCometKey)
          : null;
      _loading = false;
    });
  }

  Future<void> _saveKey({required bool runTest}) async {
    final svc = _service();
    final key = _keyController.text.trim();
    if (svc == null || key.isEmpty) return;
    final cometKey = isCometApiKey(key);
    final providerLabel = cometKey ? 'CometAPI' : 'Gemini API';
    final selectedModel = cometKey &&
            !modelRequiresCometApi(_config?.model ?? kDefaultGeminiModel)
        ? 'deepseek-v4.1-flash-1214'
        : (_config?.model ?? kDefaultGeminiModel);
    setState(() {
      _busy = true;
      _statusMsg = 'Saving $providerLabel key…';
    });

    // Save locally + sync to Moonbase first so the key is never lost if
    // the live test fails.
    final saved = await svc.updateUserConfig(
      geminiApiKey: cometKey ? null : key,
      cometApiKey: cometKey ? key : null,
      model: selectedModel,
    );
    if (!mounted) return;
    setState(() {
      _config = saved.config ?? _config;
      if (cometKey) {
        _localCometKeyHint = AiCompanionService.maskKey(key);
      } else {
        _localKeyHint = AiCompanionService.maskKey(key);
      }
      _keyController.clear();
    });

    if (saved.error != null) {
      setState(() {
        _busy = false;
        _statusMsg =
            'Saved locally, but Moonbase sync failed (${saved.error}).';
      });
      return;
    }

    if (runTest) {
      setState(
        () => _statusMsg =
            '$providerLabel key saved. Testing against ${aiModelDisplayName(selectedModel)}…',
      );
      final test = await svc.testKey(
        apiKey: cometKey ? null : key,
        cometApiKey: cometKey ? key : null,
        model: selectedModel,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMsg = test.ok
            ? '$providerLabel key verified and saved!'
            : '$providerLabel key saved to Moonbase, but test failed: ${test.error ?? 'Unknown error'}';
      });
      return;
    }

    setState(() {
      _busy = false;
      _statusMsg = '$providerLabel key saved to Moonbase!';
    });
  }

  Future<void> _clearKey({bool comet = false}) async {
    final svc = _service();
    if (svc == null) return;
    setState(() => _busy = true);
    final saved = await svc.updateUserConfig(
      geminiApiKey: comet ? null : '',
      cometApiKey: comet ? '' : null,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _config = saved.config ?? _config;
      if (comet) {
        _localCometKeyHint = null;
      } else {
        _localKeyHint = null;
      }
      _statusMsg = saved.error != null
          ? 'Removed locally, but server returned: ${saved.error}'
          : 'Personal ${comet ? 'CometAPI' : 'Gemini API'} key removed.';
    });
  }

  Future<void> _updatePref({String? model, String? persona}) async {
    final svc = _service();
    if (svc == null) return;
    setState(() => _busy = true);
    final saved = await svc.updateUserConfig(
      model: model,
      defaultPersona: persona,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _config = saved.config ?? _config;
      _statusMsg = saved.error ?? 'Saved AI preferences.';
    });
  }

  Future<void> _pickOptionOnTv({
    required String title,
    required List<(String value, String label, String? subtitle)> options,
    required String currentValue,
    required ValueChanged<String> onSelected,
  }) async {
    if (_busy || options.isEmpty) return;
    final picked = await showFocusRestoringDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xF0151822),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (value, label, subtitle) in options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FocusableWrapper(
                      autofocus: value == currentValue,
                      borderRadius: 10,
                      disableScale: true,
                      autoScroll: true,
                      descendantsAreFocusable: false,
                      onSelect: () => Navigator.of(dialogCtx).pop(value),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: value == currentValue
                              ? AppColorScheme.accent.withValues(alpha: 0.24)
                              : Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: value == currentValue
                                ? AppColorScheme.accent.withValues(alpha: 0.8)
                                : Colors.white.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (value == currentValue)
                                  Icon(
                                    Icons.check_rounded,
                                    color: AppColorScheme.accent,
                                    size: 18,
                                  ),
                              ],
                            ),
                            if (subtitle != null && subtitle.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.65),
                                  fontSize: 12,
                                ),
                              ),
                            ],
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
    if (picked != null && picked != currentValue && mounted) {
      onSelected(picked);
    }
  }

  Widget _buildKeyInput() {
    if (!PlatformDetection.isTV) {
      return TextField(
        controller: _keyController,
        obscureText: true,
        decoration: const InputDecoration(
          hintText: 'Paste sk-… (CometAPI) or AIza… (Gemini)',
          isDense: true,
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _saveKey(runTest: false),
      );
    }

    final keyboardStyle = GetIt.instance.isRegistered<UserPreferences>()
        ? GetIt.instance<UserPreferences>().get(UserPreferences.keyboardStyle)
        : KeyboardStyle.docked;

    return Focus(
      focusNode: _keyFocusNode,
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
          if (_busy) return KeyEventResult.handled;
          if (!node.hasFocus) node.requestFocus();
          _tvFieldKey.currentState?.openKeyboard();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () {
          if (_busy) return;
          if (!_keyFocusNode.hasFocus) _keyFocusNode.requestFocus();
          _tvFieldKey.currentState?.openKeyboard();
        },
        child: ListenableBuilder(
          listenable: _keyFocusNode,
          builder: (_, _) => CustomTVTextField(
            key: _tvFieldKey,
            controller: _keyController,
            isFocused: _keyFocusNode.hasFocus,
            inputPurpose: InputPurpose.password,
            textFieldType: TextFieldType.password,
            keyboardType: KeyboardType.alphabetic,
            keyboardStyle: keyboardStyle,
            hint: 'Paste sk-… (CometAPI) or AIza… (Gemini)',
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            borderColor: Colors.white.withValues(alpha: 0.16),
            focusedBorderColor: AppColorScheme.accent,
            hintStyle: const TextStyle(color: Colors.white38),
            textStyle: const TextStyle(color: Colors.white),
            popParentOnKeyboardClose: false,
            onFieldSubmitted: (_) => _saveKey(runTest: false),
          ),
        ),
      ),
    );
  }

  Widget _buildTvPickerButton({
    required String label,
    required String valueText,
    required VoidCallback onPressed,
  }) {
    return FocusableWrapper(
      borderRadius: 10,
      autoScroll: true,
      disableScale: true,
      highlightOnHover: true,
      descendantsAreFocusable: false,
      onSelect: _busy ? null : onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    valueText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.unfold_more_rounded, color: Colors.white70, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final cfg = _config;
    if (cfg == null) return const SizedBox.shrink();

    final currentModel = cfg.availableModels.contains(cfg.model)
        ? cfg.model
        : (cfg.availableModels.isNotEmpty ? cfg.availableModels.first : cfg.model);
    final currentPersona = cfg.personas
        .where((p) => p.id == cfg.defaultPersona)
        .firstOrNull ??
        (cfg.personas.isNotEmpty ? cfg.personas.first : null);

    return Card(
      color: Colors.white.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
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
                    'AI Watch Companion (Gemini / CometAPI)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Chip(
                  label: Text(
                    cfg.ready ? 'Ready' : 'Needs Key',
                    style: const TextStyle(fontSize: 11),
                  ),
                  backgroundColor: (cfg.ready ? Colors.green : Colors.orange)
                      .withValues(alpha: 0.2),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Powers in-player AI X-Ray, spoiler-free Catch Me Up & Q&A, and your sidekick Watching Companion.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 12),
            if (cfg.hasCometApiKey || _localCometKeyHint != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'CometAPI key saved (${cfg.cometApiKeyHint ?? _localCometKeyHint ?? '••••'})',
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  FocusableWrapper(
                    borderRadius: 10,
                    disableScale: true,
                    highlightOnHover: true,
                    descendantsAreFocusable: false,
                    onSelect: _busy ? null : () => _clearKey(comet: true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        'Remove',
                        style: TextStyle(
                          color: _busy ? Colors.white38 : Colors.redAccent,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (cfg.hasPersonalKey || _localKeyHint != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Gemini key saved (${cfg.personalKeyHint ?? _localKeyHint ?? '••••'})',
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  FocusableWrapper(
                    borderRadius: 10,
                    disableScale: true,
                    highlightOnHover: true,
                    descendantsAreFocusable: false,
                    onSelect: _busy ? null : () => _clearKey(comet: false),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        'Remove',
                        style: TextStyle(
                          color: _busy ? Colors.white38 : Colors.redAccent,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            else if (cfg.hasServerFallback || cfg.hasServerCometFallback)
              Text(
                'Using server-wide fallback key (you can still set your own Gemini or CometAPI key below).',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 12.5,
                ),
              ),
            if (cfg.allowUserKeys) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _buildKeyInput()),
                  const SizedBox(width: 8),
                  FocusableWrapper(
                    borderRadius: 10,
                    disableScale: true,
                    highlightOnHover: true,
                    descendantsAreFocusable: false,
                    onSelect: _busy ? null : () => _saveKey(runTest: false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: _busy
                            ? Colors.white.withValues(alpha: 0.08)
                            : AppColorScheme.accent.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _busy
                              ? Colors.white.withValues(alpha: 0.1)
                              : AppColorScheme.accent.withValues(alpha: 0.75),
                        ),
                      ),
                      child: const Text(
                        'Save',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FocusableWrapper(
                    borderRadius: 10,
                    disableScale: true,
                    highlightOnHover: true,
                    descendantsAreFocusable: false,
                    onSelect: _busy ? null : () => _saveKey(runTest: true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: const Text(
                        'Save & Test',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (PlatformDetection.isTV)
              Row(
                children: [
                  Expanded(
                    child: _buildTvPickerButton(
                      label: 'AI Model',
                      valueText: aiModelDisplayName(currentModel),
                      onPressed: () => _pickOptionOnTv(
                        title: 'Select AI Model',
                        currentValue: currentModel,
                        options: [
                          for (final m in cfg.availableModels)
                            (m, aiModelDisplayName(m), aiModelDescription(m)),
                        ],
                        onSelected: (v) => _updatePref(model: v),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildTvPickerButton(
                      label: 'Default Persona',
                      valueText: currentPersona?.name ?? cfg.defaultPersona,
                      onPressed: () => _pickOptionOnTv(
                        title: 'Select Default Persona',
                        currentValue: currentPersona?.id ?? cfg.defaultPersona,
                        options: [
                          for (final p in cfg.personas)
                            (p.id, p.name, p.tagline),
                        ],
                        onSelected: (v) => _updatePref(persona: v),
                      ),
                    ),
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: cfg.availableModels.contains(cfg.model)
                          ? cfg.model
                          : (cfg.availableModels.isNotEmpty
                                ? cfg.availableModels.first
                                : null),
                      decoration: const InputDecoration(
                        labelText: 'AI Model',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final m in cfg.availableModels)
                          DropdownMenuItem(
                            value: m,
                            child: Text(
                              aiModelDisplayName(m),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _busy ? null : (v) => _updatePref(model: v),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue:
                          cfg.personas.any((p) => p.id == cfg.defaultPersona)
                          ? cfg.defaultPersona
                          : (cfg.personas.isNotEmpty
                                ? cfg.personas.first.id
                                : null),
                      decoration: const InputDecoration(
                        labelText: 'Default Persona',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final p in cfg.personas)
                          DropdownMenuItem(value: p.id, child: Text(p.name)),
                      ],
                      onChanged: _busy ? null : (v) => _updatePref(persona: v),
                    ),
                  ),
                ],
              ),
            if (_statusMsg != null) ...[
              const SizedBox(height: 8),
              Text(
                _statusMsg!,
                style: TextStyle(color: AppColorScheme.accent, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
