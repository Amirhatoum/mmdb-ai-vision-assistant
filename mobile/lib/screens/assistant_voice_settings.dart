import '../theme/app_theme.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/assistant_profile_service.dart';

/// Settings panel for the account's assistant voice. Gender is an optional,
/// self-declared preference that only chooses the default voice; any user can
/// pick a different voice manually.
class AssistantVoiceSettings extends StatefulWidget {
  const AssistantVoiceSettings({
    super.key,
    required this.arabic,
    required this.naturalVoiceEnabled,
    required this.onNaturalVoiceChanged,
    required this.onPlaySample,
    this.service,
  });

  final bool arabic;
  final bool naturalVoiceEnabled;
  final ValueChanged<bool> onNaturalVoiceChanged;
  final Future<void> Function(String text, String language) onPlaySample;
  final AssistantProfileService? service;

  @override
  State<AssistantVoiceSettings> createState() => _AssistantVoiceSettingsState();
}

class _AssistantVoiceSettingsState extends State<AssistantVoiceSettings> {
  late final AssistantProfileService _service =
      widget.service ?? AssistantProfileService();
  NaturalVoiceCatalog? _catalog;
  AssistantVoiceProfile _profile = const AssistantVoiceProfile();
  String? _message;
  bool _loading = true;
  bool _saving = false;
  bool _playing = false;

  bool get _ar => widget.arabic;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _service.loadVoices(),
        _service.loadProfile(),
      ]);
      if (!mounted) return;
      setState(() {
        _catalog = results[0] as NaturalVoiceCatalog;
        _profile = results[1] as AssistantVoiceProfile;
        _message = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _message = _ar
            ? 'تعذّر تحميل إعدادات الصوت. سيُستخدم صوت الهاتف.'
            : 'Voice settings could not be loaded. Phone speech will be used.',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(AssistantVoiceProfile next) async {
    final previous = _profile;
    setState(() {
      _profile = next;
      _saving = true;
    });
    try {
      final saved = await _service.saveProfile(next);
      if (!mounted) return;
      setState(() {
        _profile = saved;
        _message = _ar
            ? 'تم حفظ الصوت لحسابك.'
            : 'Voice saved to your account.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _profile = previous;
        _message = _ar
            ? 'لم يُحفظ التغيير. حاول مجدداً.'
            : 'The change was not saved. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _playSample() async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      await widget.onPlaySample(
        _ar
            ? 'مرحباً، أنا مساعدك. أمامك كرسي وطاولة.'
            : 'Hello, I am your assistant. There is a chair ahead of you.',
        _ar ? 'ar' : 'en',
      );
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  String _genderLabel(String gender) => switch (gender) {
    'female' => _ar ? 'صوت أنثوي' : 'female voice',
    'male' => _ar ? 'صوت ذكوري' : 'male voice',
    _ => _ar ? 'صوت محايد' : 'neutral voice',
  };

  // Unselected segments used the theme's dark text on the dark card and were
  // nearly invisible on the TECNO; keep both states at readable contrast.
  static final ButtonStyle _segmentStyle = ButtonStyle(
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? AppColors.panel
          : states.contains(WidgetState.disabled)
          ? AppColors.muted
          : Colors.white,
    ),
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? AppColors.accent
          : Colors.transparent,
    ),
    side: WidgetStateProperty.all(const BorderSide(color: AppColors.muted)),
  );

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(color: Colors.white);
    const hint = TextStyle(color: AppColors.muted);
    final catalog = _catalog;
    final voices = catalog?.voices ?? const <NaturalVoiceOption>[];
    final available = catalog?.enabled == true && voices.isNotEmpty;
    final effective = effectiveNaturalVoice(_profile, voices);
    final busy = _loading || _saving;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(
            _ar ? 'الصوت الطبيعي (ElevenLabs)' : 'Natural voice (ElevenLabs)',
            style: label,
          ),
          subtitle: Text(
            available
                ? (_ar
                      ? 'للإجابات المطلوبة فقط. تبقى التنبيهات بصوت الهاتف الفوري.'
                      : 'For requested answers only. Alerts keep the immediate phone voice.')
                : (_ar
                      ? 'غير متاح على الخادم الآن؛ يُستخدم صوت الهاتف.'
                      : 'Not available on the server right now; phone speech is used.'),
            style: hint,
          ),
          value: widget.naturalVoiceEnabled,
          onChanged: widget.onNaturalVoiceChanged,
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (available) ...[
          const SizedBox(height: 8),
          Text(_ar ? 'عنك (اختياري)' : 'About you (optional)', style: label),
          Text(
            _ar
                ? 'يُستخدم فقط لاختيار الصوت الافتراضي، ولا يُستنتج من الكاميرا أو الصوت.'
                : 'Only used to choose the default voice. Never inferred from the camera or your voice.',
            style: hint,
          ),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'male', label: Text(_ar ? 'ذكر' : 'Male')),
              ButtonSegment(
                value: 'female',
                label: Text(_ar ? 'أنثى' : 'Female'),
              ),
              ButtonSegment(
                value: 'unspecified',
                label: Text(_ar ? 'أفضّل عدم القول' : 'Prefer not to say'),
              ),
            ],
            selected: {_profile.genderPreference},
            showSelectedIcon: false,
            style: _segmentStyle,
            onSelectionChanged: busy
                ? null
                : (value) => unawaited(
                    _save(_profile.copyWith(genderPreference: value.first)),
                  ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('assistant-voice-selector'),
            initialValue: _profile.voiceId,
            dropdownColor: AppColors.panelRaised,
            style: label,
            decoration: InputDecoration(
              labelText: _ar ? 'صوت المساعد' : 'Assistant voice',
              labelStyle: hint,
            ),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(
                  _ar
                      ? 'تلقائي (${effective?.name ?? '—'})'
                      : 'Automatic (${effective?.name ?? '—'})',
                ),
              ),
              for (final voice in voices)
                DropdownMenuItem(
                  value: voice.id,
                  child: Text('${voice.name} · ${_genderLabel(voice.gender)}'),
                ),
            ],
            onChanged: busy
                ? null
                : (value) =>
                      unawaited(_save(_profile.copyWith(voiceId: value ?? ''))),
          ),
          const SizedBox(height: 12),
          Text(
            _ar
                ? 'سرعة الكلام: ${_profile.speechRate.toStringAsFixed(2)}'
                : 'Speech speed: ${_profile.speechRate.toStringAsFixed(2)}',
            style: label,
          ),
          Slider(
            value: _profile.speechRate,
            min: 0.7,
            max: 1.2,
            divisions: 10,
            label: _profile.speechRate.toStringAsFixed(2),
            semanticFormatterCallback: (value) => value.toStringAsFixed(2),
            onChanged: busy
                ? null
                : (value) => setState(
                    () => _profile = _profile.copyWith(speechRate: value),
                  ),
            onChangeEnd: busy ? null : (value) => unawaited(_save(_profile)),
          ),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: 'natural',
                label: Text(_ar ? 'طبيعي' : 'Natural'),
              ),
              ButtonSegment(value: 'calm', label: Text(_ar ? 'هادئ' : 'Calm')),
              ButtonSegment(
                value: 'expressive',
                label: Text(_ar ? 'معبّر' : 'Expressive'),
              ),
            ],
            selected: {_profile.voiceStyle},
            showSelectedIcon: false,
            style: _segmentStyle,
            onSelectionChanged: busy
                ? null
                : (value) => unawaited(
                    _save(_profile.copyWith(voiceStyle: value.first)),
                  ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: busy || _playing || !widget.naturalVoiceEnabled
                ? null
                : _playSample,
            icon: const Icon(Icons.volume_up),
            label: Text(_ar ? 'استمع إلى عيّنة' : 'Play a sample'),
          ),
        ],
        if (_message != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, style: hint),
            ),
          ),
      ],
    );
  }
}
