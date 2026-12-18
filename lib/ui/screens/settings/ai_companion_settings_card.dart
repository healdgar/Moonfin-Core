import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/ai_companion_models.dart';
import '../../../data/services/ai_companion_service.dart';

/// Settings card inside Moonbase Plugin Settings for managing the user's
/// personal BYOK Gemini API key, model, and default Watching Companion persona.
class AiCompanionSettingsCard extends StatefulWidget {
  const AiCompanionSettingsCard({super.key});

  @override
  State<AiCompanionSettingsCard> createState() => _AiCompanionSettingsCardState();
}

class _AiCompanionSettingsCardState extends State<AiCompanionSettingsCard> {
  AiCompanionConfig? _config;
  bool _loading = true;
  bool _busy = false;
  String? _statusMsg;
  final _keyController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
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
    if (!mounted) return;
    setState(() {
      _config = cfg;
      _loading = false;
    });
  }

  Future<void> _saveKey() async {
    final svc = _service();
    final key = _keyController.text.trim();
    if (svc == null || key.isEmpty) return;
    setState(() {
      _busy = true;
      _statusMsg = 'Testing Gemini API key…';
    });
    final test = await svc.testKey(apiKey: key, model: _config?.model);
    if (!mounted) return;
    if (!test.ok) {
      setState(() {
        _busy = false;
        _statusMsg = test.error ?? 'Key validation failed.';
      });
      return;
    }
    final updated = await svc.updateUserConfig(geminiApiKey: key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _config = updated ?? _config;
      _keyController.clear();
      _statusMsg = 'Gemini API key verified and saved!';
    });
  }

  Future<void> _clearKey() async {
    final svc = _service();
    if (svc == null) return;
    setState(() => _busy = true);
    final updated = await svc.updateUserConfig(geminiApiKey: '');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _config = updated ?? _config;
      _statusMsg = 'Personal Gemini API key removed.';
    });
  }

  Future<void> _updatePref({String? model, String? persona}) async {
    final svc = _service();
    if (svc == null) return;
    setState(() => _busy = true);
    final updated = await svc.updateUserConfig(
      model: model,
      defaultPersona: persona,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _config = updated ?? _config;
      _statusMsg = 'Saved AI preferences.';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final cfg = _config;
    if (cfg == null) return const SizedBox.shrink();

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
                Icon(Icons.auto_awesome, color: AppColorScheme.accent, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'AI Watch Companion (Gemini)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Chip(
                  label: Text(cfg.ready ? 'Ready' : 'Needs Key', style: const TextStyle(fontSize: 11)),
                  backgroundColor: (cfg.ready ? Colors.green : Colors.orange).withValues(alpha: 0.2),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Powers in-player AI X-Ray, spoiler-free Catch Me Up & Q&A, and your sidekick Watching Companion.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            if (cfg.hasPersonalKey)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Personal key saved (${cfg.personalKeyHint ?? '••••'})',
                      style: const TextStyle(color: Colors.greenAccent, fontSize: 13),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _clearKey,
                    child: const Text('Remove Key'),
                  ),
                ],
              )
            else if (cfg.hasServerFallback)
              Text(
                'Using server-wide fallback key (you can still set your own below).',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12.5),
              ),
            if (cfg.allowUserKeys) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _keyController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        hintText: 'Enter Gemini API key (AIzaSy…)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _busy ? null : _saveKey,
                    child: const Text('Test & Save'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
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
                      labelText: 'Gemini Model',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final m in cfg.availableModels)
                        DropdownMenuItem(value: m, child: Text(m)),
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
              Text(_statusMsg!, style: TextStyle(color: AppColorScheme.accent, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
}
