import 'dart:async';

import 'package:flutter/material.dart';

import '../services/account_service.dart';

/// Account and caregiver controls for the blind user: invite, approve,
/// choose what each caregiver may do, remove, change password, sign out.
class CaregiversScreen extends StatefulWidget {
  final bool arabic;
  final Future<void> Function(String message) speak;
  final VoidCallback onLinksChanged;
  final AccountService? accounts;

  const CaregiversScreen({
    super.key,
    required this.arabic,
    required this.speak,
    required this.onLinksChanged,
    this.accounts,
  });

  @override
  State<CaregiversScreen> createState() => _CaregiversScreenState();
}

class _CaregiversScreenState extends State<CaregiversScreen> {
  late final AccountService _accounts =
      widget.accounts ?? AccountService.instance;
  List<CaregiverLinkInfo> _links = const [];
  ({String code, DateTime expiresAt})? _invite;
  String? _message;
  bool _busy = false;
  final _current = TextEditingController();
  final _next = TextEditingController();

  String t(String ar, String en) => widget.arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final links = await _accounts.links();
      if (!mounted) return;
      setState(() => _links = links);
      final pending = links.where((link) => link.status == 'pending').toList();
      if (pending.isNotEmpty) {
        unawaited(
          widget.speak(
            t(
              '${pending.first.caregiverName.isEmpty ? 'في شخص' : pending.first.caregiverName} طالب يكون مسؤول عنك. وافق أو ارفض من الشاشة.',
              '${pending.first.caregiverName.isEmpty ? 'Someone' : pending.first.caregiverName} asked to be your caregiver. Approve or remove them on screen.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _message = '$error');
    }
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      widget.onLinksChanged();
      if (!mounted) return;
      setState(() => _message = success);
      unawaited(widget.speak(success));
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = '$error');
      unawaited(widget.speak('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _spell(String code) =>
      code.replaceAll('-', '').split('').join(' ');

  Widget _bigButton(
    String label,
    IconData icon,
    VoidCallback? onPressed, {
    Color? color,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SizedBox(
      height: 60,
      child: FilledButton.icon(
        style: color == null
            ? null
            : FilledButton.styleFrom(backgroundColor: color),
        onPressed: _busy ? null : onPressed,
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontSize: 19)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final account = _accounts.account;
    const text = TextStyle(fontSize: 18, color: Colors.white);
    return Directionality(
      textDirection: widget.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: const Color(0xFF07111F),
        appBar: AppBar(
          title: Text(t('الحساب والمسؤولين عني', 'Account and caregivers')),
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            if (account != null)
              Text(
                '${account.displayName.isEmpty ? '' : '${account.displayName} · '}${account.email}',
                style: const TextStyle(fontSize: 16, color: Color(0xFF91A7BA)),
              ),
            const SizedBox(height: 12),
            if (_message != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _message!,
                    style: const TextStyle(
                      fontSize: 17,
                      color: Color(0xFFBAFFEA),
                    ),
                  ),
                ),
              ),
            Semantics(
              header: true,
              child: Text(
                t('المسؤولين عني', 'Caregivers'),
                style: text.copyWith(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 10),
            _bigButton(
              t('اعمل رمز دعوة', 'Create invitation code'),
              Icons.person_add,
              () => _run(
                () async {
                  final invite = await _accounts.createInvite();
                  if (mounted) setState(() => _invite = invite);
                  await widget.speak(
                    t(
                      'رمز الدعوة: ${_spell(invite.code)}. صالح لنص ساعة.',
                      'Invitation code: ${_spell(invite.code)}. Valid for 30 minutes.',
                    ),
                  );
                },
                t(
                  'اعطِ الرمز للشخص المسؤول عنك.',
                  'Give the code to your caregiver.',
                ),
              ),
            ),
            if (_invite != null)
              Semantics(
                label: t('رمز الدعوة', 'Invitation code'),
                value: _spell(_invite!.code),
                child: SelectableText(
                  _invite!.code,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 34,
                    letterSpacing: 4,
                    color: Color(0xFF46E6B0),
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            if (_links.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  t('ما في حدا مربوط بحسابك.', 'No caregiver is linked.'),
                  style: text,
                ),
              ),
            for (final link in _links)
              Card(
                color: const Color(0xFF0D1A29),
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${link.caregiverName.isEmpty ? t('مسؤول', 'Caregiver') : link.caregiverName} — '
                        '${link.status == 'pending' ? t('ناطر موافقتك', 'waiting for your approval') : t('مفعّل', 'active')}',
                        style: text.copyWith(fontWeight: FontWeight.w700),
                      ),
                      SwitchListTile(
                        title: Text(
                          t('يشوف موقعي', 'May see my location'),
                          style: text,
                        ),
                        value: link.shareLocation,
                        onChanged: _busy
                            ? null
                            : (value) => _run(
                                () => _accounts.approveLink(
                                  link.id,
                                  shareLocation: value,
                                  allowCalls: link.allowCalls,
                                ),
                                value
                                    ? t(
                                        'صار فيه يشوف موقعك.',
                                        'Location shared.',
                                      )
                                    : t(
                                        'وقفت مشاركة الموقع.',
                                        'Location sharing stopped.',
                                      ),
                              ),
                      ),
                      SwitchListTile(
                        title: Text(
                          t('فيه يتصل فيي', 'May call me'),
                          style: text,
                        ),
                        value: link.allowCalls,
                        onChanged: _busy
                            ? null
                            : (value) => _run(
                                () => _accounts.approveLink(
                                  link.id,
                                  shareLocation: link.shareLocation,
                                  allowCalls: value,
                                ),
                                value
                                    ? t('صار فيه يتصل فيك.', 'Calls allowed.')
                                    : t(
                                        'المكالمات موقفة.',
                                        'Calls turned off.',
                                      ),
                              ),
                      ),
                      if (link.status == 'pending')
                        _bigButton(
                          t('وافق', 'Approve'),
                          Icons.check,
                          () => _run(
                            () => _accounts.approveLink(
                              link.id,
                              shareLocation: link.shareLocation,
                              allowCalls: link.allowCalls,
                            ),
                            t('وافقت.', 'Approved.'),
                          ),
                        ),
                      _bigButton(
                        t('شيل هالشخص', 'Remove this caregiver'),
                        Icons.link_off,
                        () => _run(
                          () => _accounts.revokeLink(link.id),
                          t(
                            'انشال. ما عاد فيه يشوف شي.',
                            'Removed. They can no longer see anything.',
                          ),
                        ),
                        color: const Color(0xFF9F1D2C),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 20),
            Semantics(
              header: true,
              child: Text(
                t('كلمة السر', 'Password'),
                style: text.copyWith(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _current,
              obscureText: true,
              style: text,
              decoration: InputDecoration(
                labelText: t('كلمة السر الحالية', 'Current password'),
              ),
            ),
            TextField(
              controller: _next,
              obscureText: true,
              style: text,
              decoration: InputDecoration(
                labelText: t('كلمة السر الجديدة', 'New password'),
              ),
            ),
            const SizedBox(height: 12),
            _bigButton(
              t('غيّر كلمة السر', 'Change password'),
              Icons.password,
              () => _run(
                () async {
                  await _accounts.changePassword(_current.text, _next.text);
                  _current.clear();
                  _next.clear();
                },
                t(
                  'تغيّرت كلمة السر. الأجهزة التانية طلعت من الحساب.',
                  'Password changed. Other devices were signed out.',
                ),
              ),
            ),
            const SizedBox(height: 20),
            _bigButton(t('تسجيل الخروج', 'Sign out'), Icons.logout, () async {
              await _accounts.signOut();
              if (context.mounted) {
                Navigator.of(context).popUntil((route) => route.isFirst);
              }
            }, color: const Color(0xFF334155)),
          ],
        ),
      ),
    );
  }
}
