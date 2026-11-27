import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/account_service.dart';

/// Reads a spoken or typed invitation code: letters and digits, English
/// number words ("two"), "dash"/"space" ignored, Arabic-Indic digits.
/// Returns XXXX-XXXX, or null when it is not 8 characters.
String? parseInvitationCode(String input) {
  const words = {
    'zero': '0',
    'oh': '0',
    'one': '1',
    'two': '2',
    'to': '2',
    'too': '2',
    'three': '3',
    'four': '4',
    'for': '4',
    'five': '5',
    'six': '6',
    'seven': '7',
    'eight': '8',
    'nine': '9',
    'bee': 'B',
    'see': 'C',
    'sea': 'C',
    'dee': 'D',
    'gee': 'G',
    'jay': 'J',
    'kay': 'K',
    'pea': 'P',
    'pee': 'P',
    'queue': 'Q',
    'are': 'R',
    'tea': 'T',
    'tee': 'T',
    'you': 'U',
    'vee': 'V',
    'ex': 'X',
    'why': 'Y',
    'zed': 'Z',
    'zee': 'Z',
    'double': '',
  };
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  final buffer = StringBuffer();
  for (final raw in input.toLowerCase().split(RegExp(r'[\s,.\-–_]+'))) {
    if (raw.isEmpty || raw == 'dash' || raw == 'space') continue;
    final word = words[raw];
    if (word != null) {
      buffer.write(word);
      continue;
    }
    for (final char in raw.split('')) {
      final arabic = arabicDigits.indexOf(char);
      if (arabic >= 0) {
        buffer.write(arabic);
      } else if (RegExp(r'[a-z0-9]').hasMatch(char)) {
        buffer.write(char.toUpperCase());
      }
    }
  }
  final code = buffer.toString();
  if (code.length != 8) return null;
  return '${code.substring(0, 4)}-${code.substring(4)}';
}

/// "A B C D, 2 3 4 5" for TalkBack and speech.
String spellInvitationCode(String code) {
  final clean = code.replaceAll('-', '');
  if (clean.length != 8) return clean.split('').join(' ');
  return '${clean.substring(0, 4).split('').join(' ')}، '
      '${clean.substring(4).split('').join(' ')}';
}

class _ShareChannel {
  static const _channel = MethodChannel('com.mmdbvision.mobile/share');

  static Future<bool> shareText(String text, String title) async {
    try {
      return await _channel.invokeMethod<bool>('shareText', {
            'text': text,
            'title': title,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// Link a caregiver (ربط مرافق): both directions.
///  * Give my code: the user creates a code, the caregiver types it on the
///    dashboard, the user approves the request here.
///  * Enter a caregiver's code: the caregiver created a code on the
///    dashboard, the user types or says it here, then approves.
/// Nothing is shared until the user approves and picks permissions, and
/// nobody is approved automatically.
class LinkCaregiverScreen extends StatefulWidget {
  final bool arabic;
  final Future<void> Function(String message) speak;
  final VoidCallback onLinksChanged;
  final Future<String?> Function()? listenForCode;
  final AccountService? accounts;

  const LinkCaregiverScreen({
    super.key,
    required this.arabic,
    required this.speak,
    required this.onLinksChanged,
    this.listenForCode,
    this.accounts,
  });

  @override
  State<LinkCaregiverScreen> createState() => _LinkCaregiverScreenState();
}

class _LinkCaregiverScreenState extends State<LinkCaregiverScreen> {
  late final AccountService _accounts =
      widget.accounts ?? AccountService.instance;
  final _codeInput = TextEditingController();
  List<CaregiverLinkInfo> _links = const [];
  ({String code, DateTime expiresAt})? _invite;
  String? _message;
  bool _busy = false;
  bool _loaded = false;
  Timer? _poll;
  final Set<String> _announced = {};

  String t(String ar, String en) => widget.arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    // A caregiver may redeem the code while this screen is open.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_busy) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _codeInput.dispose();
    super.dispose();
  }

  String _name(CaregiverLinkInfo link) => link.caregiverName.trim().isEmpty
      ? t('مرافق', 'A caregiver')
      : link.caregiverName.trim();

  Future<void> _refresh() async {
    try {
      final links = await _accounts.links();
      if (!mounted) return;
      setState(() {
        _links = links;
        _loaded = true;
      });
      for (final link in links.where((link) => link.status == 'pending')) {
        if (_announced.add(link.id)) {
          unawaited(
            widget.speak(
              t(
                '${_name(link)} طالب يصير مرافقك. افتح الطلب لتوافق أو ترفض.',
                '${_name(link)} asked to be your caregiver. Open the request to approve or reject.',
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) setState(() => _message = _friendly(error));
    }
  }

  String _friendly(Object error) {
    final text = '$error';
    if (text.contains('not right')) {
      return t(
        'الرمز مش صح. تأكد من الأحرف والأرقام وجرب مرة تانية.',
        'This code is not right. Check the letters and numbers and try again.',
      );
    }
    if (text.contains('has expired')) {
      return t(
        'انتهت صلاحية الرمز. اطلب من المرافق رمز جديد.',
        'This code has expired. Ask your caregiver for a new code.',
      );
    }
    if (text.contains('already used')) {
      return t(
        'هالرمز انستعمل قبل. كل رمز بيشتغل مرة وحدة.',
        'This code was already used. Each code works once.',
      );
    }
    if (text.contains('your own code')) {
      return t(
        'هيدا رمزك إنت. اعطيه لمرافقك ليكتبه باللوحة.',
        'This is your own code. Give it to your caregiver to type on the dashboard.',
      );
    }
    if (text.contains('other screen')) {
      return t(
        'هالرمز لازم ينكتب باللوحة مش هون.',
        'This code must be typed on the dashboard, not here.',
      );
    }
    if (text.contains('already linked')) {
      return t(
        'إنت مربوط بهالمرافق من قبل، أو في طلب ناطر موافقتك.',
        'You are already linked to this caregiver, or a request is waiting for you.',
      );
    }
    if (text.contains('invalid or expired')) {
      return t(
        'الرمز غلط أو انتهت صلاحيته. اطلب رمز جديد.',
        'That code is wrong or has expired. Ask for a new one.',
      );
    }
    if (text.contains('too many wrong codes')) {
      return t(
        'جربت رموز غلط كتير. استنى ربع ساعة وجرب مرة تانية.',
        'Too many wrong codes. Wait 15 minutes and try again.',
      );
    }
    if (text.contains('8 characters')) {
      return t(
        'الرمز لازم يكون ٨ أحرف وأرقام.',
        'The code must have 8 letters and digits.',
      );
    }
    return text;
  }

  Future<void> _run(Future<void> Function() action, String? success) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      widget.onLinksChanged();
      if (!mounted) return;
      if (success != null) {
        setState(() => _message = success);
        unawaited(widget.speak(success));
      }
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      final message = _friendly(error);
      setState(() => _message = message);
      unawaited(widget.speak(message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createCode() => _run(() async {
    final invite = await _accounts.createInvite();
    if (mounted) setState(() => _invite = invite);
    await widget.speak(
      t(
        'رمز الربط: ${spellInvitationCode(invite.code)}. صالح لنص ساعة. اعطيه لمرافقك ليكتبه بلوحة المرافقين.',
        'Link code: ${spellInvitationCode(invite.code)}. Valid for 30 minutes. Give it to your caregiver to type in the caregiver dashboard.',
      ),
    );
  }, null);

  Future<void> _redeem(String raw) async {
    final code = parseInvitationCode(raw);
    if (code == null) {
      final message = t(
        'الرمز لازم يكون ٨ أحرف وأرقام.',
        'The code must have 8 letters and digits.',
      );
      setState(() => _message = message);
      unawaited(widget.speak(message));
      return;
    }
    String? linkId;
    await _run(() async {
      linkId = await _accounts.redeemCaregiverCode(code);
      _codeInput.clear();
    }, null);
    final id = linkId;
    if (id == null || !mounted) return;
    final link = _links.where((link) => link.id == id).firstOrNull;
    if (link != null) await _review(link);
  }

  Future<void> _listenForCode() async {
    final listen = widget.listenForCode;
    if (listen == null) return;
    await widget.speak(
      t('قول الرمز حرف حرف، بالإنكليزي.', 'Say the code letter by letter.'),
    );
    final heard = await listen();
    if (!mounted || heard == null) return;
    final code = parseInvitationCode(heard);
    if (code == null) {
      final message = t(
        'ما فهمت الرمز. جرب مرة تانية أو اكتبه.',
        'I did not catch the code. Try again or type it.',
      );
      setState(() => _message = message);
      unawaited(widget.speak(message));
      return;
    }
    _codeInput.text = code;
    await widget.speak(
      t(
        'سمعت ${spellInvitationCode(code)}. إذا صح، اضغط اربط.',
        'I heard ${spellInvitationCode(code)}. If that is right, press Link.',
      ),
    );
  }

  /// Approval page: who is asking, and what they may do. Never automatic.
  Future<void> _review(CaregiverLinkInfo link) async {
    final result = await Navigator.of(context).push<LinkPermissions?>(
      MaterialPageRoute(
        builder: (_) => _PermissionsPage(
          arabic: widget.arabic,
          link: link,
          approving: link.status == 'pending',
          speak: widget.speak,
        ),
      ),
    );
    if (!mounted) return;
    if (result == null) return;
    if (identical(result, _PermissionsPage.rejected)) {
      await _run(
        () => _accounts.rejectLink(link.id),
        t(
          'رفضت طلب ${_name(link)}. ما رح يشوف شي.',
          'You rejected ${_name(link)}. They will not see anything.',
        ),
      );
      return;
    }
    await _run(
      () => _accounts.setPermissions(link.id, result),
      link.status == 'pending'
          ? t(
              'تم الربط. ${_name(link)} صار مرافقك.',
              'Linked. ${_name(link)} is now your caregiver.',
            )
          : t('انحفظت الأذونات.', 'Permissions saved.'),
    );
  }

  Widget _bigButton(
    String label,
    IconData icon,
    VoidCallback? onPressed, {
    Color? color,
    bool outlined = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SizedBox(
      height: 60,
      width: double.infinity,
      child: outlined
          ? OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFF46E6B0)),
              ),
              onPressed: _busy ? null : onPressed,
              icon: Icon(icon),
              label: Text(label, style: const TextStyle(fontSize: 19)),
            )
          : FilledButton.icon(
              style: color == null
                  ? null
                  : FilledButton.styleFrom(backgroundColor: color),
              onPressed: _busy ? null : onPressed,
              icon: Icon(icon),
              label: Text(label, style: const TextStyle(fontSize: 19)),
            ),
    ),
  );

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(fontSize: 18, color: Colors.white);
    final pending = _links.where((link) => link.status == 'pending').toList();
    final active = _links.where((link) => link.status == 'active').toList();
    final invite = _invite;
    final inviteValid =
        invite != null && invite.expiresAt.isAfter(DateTime.now());
    return Directionality(
      textDirection: widget.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: const Color(0xFF07111F),
        appBar: AppBar(title: Text(t('ربط مرافق', 'Link a caregiver'))),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Text(
              t(
                'المرافق شخص بتثق فيه، متل حدا من العيلة. بس تربطه، بيوصله تنبيه الطوارئ، وإذا سمحت، بيشوف موقعك أو بيتصل فيك. إنت بتختار شو بيشوف، وفيك تشيله بأي وقت.',
                'A caregiver is someone you trust, like a family member. Once linked they receive your emergency alerts and, only if you allow it, can see your location or call you. You choose what they see and can remove them at any time.',
              ),
              style: const TextStyle(fontSize: 17, color: Color(0xFFC9D6E2)),
            ),
            if (_message != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(
                    _message!,
                    style: const TextStyle(
                      fontSize: 18,
                      color: Color(0xFFBAFFEA),
                    ),
                  ),
                ),
              ),
            if (pending.isNotEmpty) ...[
              _section(t('طلبات ناطرة موافقتك', 'Requests waiting for you')),
              for (final link in pending)
                Card(
                  color: const Color(0xFF1B2A12),
                  margin: const EdgeInsets.only(bottom: 14),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _name(link),
                          style: text.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (link.caregiverEmail.isNotEmpty)
                          Text(
                            link.caregiverEmail,
                            style: const TextStyle(
                              fontSize: 16,
                              color: Color(0xFF91A7BA),
                            ),
                          ),
                        const SizedBox(height: 10),
                        _bigButton(
                          t('افتح الطلب', 'Review request'),
                          Icons.how_to_reg,
                          () => _review(link),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            _section(t('ربط مرافق جديد', 'Link a new caregiver')),
            Text(
              t(
                '١. اضغط "اعمل رمز دعوة". ٢. اعطي الرمز لمرافقك، بيكتبه بلوحة المرافقين تحت "Link a person". ٣. بتسمع اسمه هون، وبتوافق أو بترفض.',
                '1. Press "Create invitation code". 2. Give the code to your caregiver; they type it in the caregiver dashboard under "Link a person". 3. You will hear their name here and approve or reject.',
              ),
              style: const TextStyle(fontSize: 17, color: Color(0xFFC9D6E2)),
            ),
            const SizedBox(height: 12),
            _bigButton(
              t('اعمل رمز دعوة', 'Create invitation code'),
              Icons.vpn_key,
              _createCode,
            ),
            if (invite != null && inviteValid) ...[
              Semantics(
                label: t('رمز الربط', 'Invitation code'),
                value: spellInvitationCode(invite.code),
                child: ExcludeSemantics(
                  child: SelectableText(
                    invite.code,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 38,
                      letterSpacing: 4,
                      color: Color(0xFF46E6B0),
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
              Text(
                t(
                  'صالح لحد الساعة ${TimeOfDay.fromDateTime(invite.expiresAt.toLocal()).format(context)}. بينستعمل مرة وحدة.',
                  'Valid until ${TimeOfDay.fromDateTime(invite.expiresAt.toLocal()).format(context)}. Works once.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, color: Color(0xFF91A7BA)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _bigButton(
                      t('انسخ', 'Copy code'),
                      Icons.copy,
                      () async {
                        await Clipboard.setData(
                          ClipboardData(text: invite.code),
                        );
                        unawaited(
                          widget.speak(t('انتسخ الرمز.', 'Code copied.')),
                        );
                      },
                      outlined: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _bigButton(t('شارك', 'Share code'), Icons.share, () async {
                      final shared = await _ShareChannel.shareText(
                        t(
                          'رمز الربط بـ MMDB Vision: ${invite.code} (صالح ٣٠ دقيقة)',
                          'My MMDB Vision link code: ${invite.code} (valid 30 minutes)',
                        ),
                        t('شارك الرمز', 'Share code'),
                      );
                      if (!shared) {
                        unawaited(
                          widget.speak(
                            t(
                              'ما قدرت افتح المشاركة.',
                              'Sharing is unavailable.',
                            ),
                          ),
                        );
                      }
                    }, outlined: true),
                  ),
                ],
              ),
              _bigButton(
                t('اقرا الرمز مرة تانية', 'Read the code again'),
                Icons.volume_up,
                () => widget.speak(spellInvitationCode(invite.code)),
                outlined: true,
              ),
              if (pending.isEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    t(
                      'ناطر مرافقك يكتب الرمز… بس يكتبه بتسمع اسمه.',
                      'Waiting for your caregiver to type the code… You will hear their name when they do.',
                    ),
                    style: const TextStyle(
                      fontSize: 17,
                      color: Color(0xFFFFF7B8),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Theme(
              // Keyed so the option stays open when a message appears above it.
              key: const ValueKey('caregiver-code-option'),
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                maintainState: true,
                tilePadding: EdgeInsets.zero,
                collapsedIconColor: Colors.white,
                iconColor: Colors.white,
                title: Text(
                  t(
                    'خيار تاني: عندي رمز من مرافق',
                    "Other option: I have a caregiver's code",
                  ),
                  style: const TextStyle(fontSize: 18, color: Colors.white),
                ),
                subtitle: Text(
                  t(
                    'بس إذا المرافق عمل رمز من اللوحة وقرالك ياه.',
                    'Only if your caregiver made a code on the dashboard and read it to you.',
                  ),
                  style: const TextStyle(
                    fontSize: 15,
                    color: Color(0xFF91A7BA),
                  ),
                ),
                children: [
                  Semantics(
                    textField: true,
                    label: t('رمز المرافق', 'Caregiver code'),
                    child: TextField(
                      controller: _codeInput,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      maxLength: 9,
                      style: const TextStyle(
                        fontSize: 26,
                        letterSpacing: 3,
                        color: Colors.white,
                        fontFamily: 'monospace',
                      ),
                      decoration: InputDecoration(
                        labelText: t('رمز المرافق', 'Caregiver code'),
                        hintText: 'XXXX-XXXX',
                        counterText: '',
                      ),
                      onSubmitted: _redeem,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (widget.listenForCode != null)
                    _bigButton(
                      t('قول الرمز بصوتك', 'Say the code'),
                      Icons.mic,
                      _listenForCode,
                      outlined: true,
                    ),
                  _bigButton(
                    t('اربط', 'Link'),
                    Icons.link,
                    () => _redeem(_codeInput.text),
                  ),
                ],
              ),
            ),
            _section(t('المرافقين المربوطين', 'Linked caregivers')),
            if (_loaded && active.isEmpty)
              Text(
                t('ما في مرافق مربوط بعد.', 'No caregiver is linked yet.'),
                style: text,
              ),
            for (final link in active)
              Card(
                color: const Color(0xFF0D1A29),
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _name(link),
                        style: text.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (link.caregiverEmail.isNotEmpty)
                        Text(
                          link.caregiverEmail,
                          style: const TextStyle(
                            fontSize: 16,
                            color: Color(0xFF91A7BA),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        _permissionSummary(link.permissions),
                        style: const TextStyle(
                          fontSize: 16,
                          color: Color(0xFFC9D6E2),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _bigButton(
                        t('غيّر الأذونات', 'Manage permissions'),
                        Icons.tune,
                        () => _review(link),
                        outlined: true,
                      ),
                      _bigButton(
                        t('شيل هالمرافق', 'Revoke access'),
                        Icons.link_off,
                        () => _confirmRevoke(link),
                        color: const Color(0xFF9F1D2C),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _permissionSummary(LinkPermissions p) {
    final items = <String>[
      if (p.sosAlerts) t('الطوارئ', 'emergency alerts'),
      if (p.liveLocation)
        t('الموقع المباشر', 'live location')
      else if (p.shareLocation)
        t('آخر موقع تقريبي', 'approximate last location'),
      if (p.allowCalls) t('المكالمات', 'calls'),
      if (p.shareMemories) t('الذكريات', 'memories'),
      if (p.sharePhotos) t('الصور', 'photos'),
      if (p.showActivity) t('إذا التطبيق شغال', 'activity'),
      if (p.shareCamera) t('الكاميرا المباشرة', 'live camera'),
    ];
    if (items.isEmpty) {
      return t('ما بيشوف شي حالياً.', 'Sees nothing right now.');
    }
    return t('بيشوف: ', 'Can see: ') + items.join(t('، ', ', '));
  }

  Future<void> _confirmRevoke(CaregiverLinkInfo link) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('تشيل ${_name(link)}؟', 'Remove ${_name(link)}?')),
        content: Text(
          t(
            'رح يوقف كل شي فوراً: الموقع والتنبيهات والمكالمات.',
            'Everything stops immediately: location, alerts and calls.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(t('لا', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF9F1D2C),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(t('شيله', 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(
      () => _accounts.revokeLink(link.id),
      t(
        'انشال ${_name(link)}. ما عاد فيه يشوف شي.',
        '${_name(link)} was removed and can no longer see anything.',
      ),
    );
  }
}

class _PermissionsPage extends StatefulWidget {
  /// Sentinel result for "Reject".
  static const rejected = LinkPermissions(
    shareLocation: true,
    liveLocation: true,
    sosAlerts: true,
    allowCalls: true,
    shareMemories: true,
    sharePhotos: true,
    showActivity: true,
  );

  final bool arabic;
  final CaregiverLinkInfo link;
  final bool approving;
  final Future<void> Function(String message) speak;

  const _PermissionsPage({
    required this.arabic,
    required this.link,
    required this.approving,
    required this.speak,
  });

  @override
  State<_PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<_PermissionsPage> {
  late LinkPermissions _value = widget.approving
      ? LinkPermissions.suggested
      : widget.link.permissions;

  String t(String ar, String en) => widget.arabic ? ar : en;

  String get _name => widget.link.caregiverName.trim().isEmpty
      ? t('مرافق', 'A caregiver')
      : widget.link.caregiverName.trim();

  @override
  void initState() {
    super.initState();
    if (widget.approving) {
      final email = widget.link.caregiverEmail;
      unawaited(
        widget.speak(
          t(
            '$_name${email.isEmpty ? '' : '، $email'}، طالب يصير مرافقك. اختار شو مسموح يشوف، بعدين اضغط وافق، أو اضغط ارفض.',
            '$_name${email.isEmpty ? '' : ', $email,'} asked to be your caregiver. Choose what they may see, then press Approve, or press Reject.',
          ),
        ),
      );
    }
  }

  Widget _switch(
    String title,
    String subtitle,
    bool value,
    void Function(bool) onChanged, {
    bool enabled = true,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      title,
      style: const TextStyle(fontSize: 19, color: Colors.white),
    ),
    subtitle: Text(
      subtitle,
      style: const TextStyle(fontSize: 15, color: Color(0xFF91A7BA)),
    ),
    value: value,
    onChanged: enabled ? onChanged : null,
  );

  @override
  Widget build(BuildContext context) {
    final email = widget.link.caregiverEmail;
    return Directionality(
      textDirection: widget.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: const Color(0xFF07111F),
        appBar: AppBar(
          title: Text(
            widget.approving
                ? t('طلب ربط', 'Link request')
                : t('أذونات $_name', '$_name permissions'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Semantics(
              header: true,
              child: Text(
                _name,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            if (email.isNotEmpty)
              Text(
                email,
                style: const TextStyle(fontSize: 17, color: Color(0xFF91A7BA)),
              ),
            const SizedBox(height: 14),
            _switch(
              t('تنبيهات الطوارئ', 'Emergency alerts'),
              t('بيوصله تنبيه لما تضغط طوارئ.', 'Receives your SOS alerts.'),
              _value.sosAlerts,
              (v) => setState(() => _value = _value.copyWith(sosAlerts: v)),
            ),
            _switch(
              t('آخر موقع تقريبي', 'Last-known location (approximate)'),
              t(
                'حوالي كيلومتر، بيتحدّث كل عشر دقايق.',
                'About 1 km, updated every 10 minutes.',
              ),
              _value.shareLocation,
              (v) => setState(() => _value = _value.copyWith(shareLocation: v)),
            ),
            _switch(
              t('الموقع المباشر', 'Live location'),
              t(
                'موقعك الدقيق كل ٣٠ ثانية والتطبيق مفتوح.',
                'Your precise position every 30 seconds while the app is open.',
              ),
              _value.liveLocation,
              (v) => setState(() => _value = _value.copyWith(liveLocation: v)),
            ),
            _switch(
              t('مكالمات صوتية', 'Voice calls'),
              t(
                'بيقدر يحكيك. بتسمع مين عم يحكي، والمكالمة بتشتغل لحالها، وفيك تسكّرها.',
                'They can talk to you. You hear who is calling, the call connects by itself, and you can end it.',
              ),
              _value.allowCalls,
              (v) => setState(() => _value = _value.copyWith(allowCalls: v)),
            ),
            _switch(
              t('إذا التطبيق شغال', 'Activity'),
              t(
                'بيعرف إذا تلفونك متصل والمساعد شغال.',
                'Sees whether your phone is online and the assistant is on.',
              ),
              _value.showActivity,
              (v) => setState(() => _value = _value.copyWith(showActivity: v)),
            ),
            _switch(
              t('الذكريات المحفوظة', 'Saved memories'),
              t(
                'وصف الأشيا اللي حفظتها، بلا صور.',
                'Descriptions of what you saved, without photos.',
              ),
              _value.shareMemories,
              (v) => setState(
                () => _value = _value.copyWith(
                  shareMemories: v,
                  sharePhotos: v ? _value.sharePhotos : false,
                ),
              ),
            ),
            _switch(
              t('الصور المحفوظة', 'Saved photographs'),
              t(
                'الصور اللي حفظتها، والوجوه مخفية.',
                'Photos you saved, with faces blurred.',
              ),
              _value.sharePhotos,
              (v) => setState(() => _value = _value.copyWith(sharePhotos: v)),
              enabled: _value.shareMemories,
            ),
            _switch(
              t('الكاميرا المباشرة', 'Live camera'),
              t(
                'بيقدر يشوف الكاميرا بلا ما يسألك. بتسمع إنو عم يشوف، وفيك توقّف بأي وقت.',
                'They can watch your camera without asking. You will hear when they start, and you can stop it at any time.',
              ),
              _value.shareCamera,
              (v) => setState(() => _value = _value.copyWith(shareCamera: v)),
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 62,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(_value),
                icon: const Icon(Icons.check),
                label: Text(
                  widget.approving ? t('وافق', 'Approve') : t('احفظ', 'Save'),
                  style: const TextStyle(fontSize: 20),
                ),
              ),
            ),
            if (widget.approving) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 62,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF9F1D2C),
                  ),
                  onPressed: () =>
                      Navigator.of(context).pop(_PermissionsPage.rejected),
                  icon: const Icon(Icons.block),
                  label: Text(
                    t('ارفض', 'Reject'),
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
