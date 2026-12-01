import '../theme/app_theme.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/account_service.dart';
import 'link_caregiver_screen.dart';

/// Account controls for the blind user: link a caregiver, change password,
/// sign out.
class CaregiversScreen extends StatefulWidget {
  final bool arabic;
  final Future<void> Function(String message) speak;
  final VoidCallback onLinksChanged;
  final AccountService? accounts;
  final Future<String?> Function()? listenForCode;

  const CaregiversScreen({
    super.key,
    required this.arabic,
    required this.speak,
    required this.onLinksChanged,
    this.accounts,
    this.listenForCode,
  });

  @override
  State<CaregiversScreen> createState() => _CaregiversScreenState();
}

class _CaregiversScreenState extends State<CaregiversScreen> {
  late final AccountService _accounts =
      widget.accounts ?? AccountService.instance;
  String? _message;
  bool _busy = false;
  final _current = TextEditingController();
  final _next = TextEditingController();

  String t(String ar, String en) => widget.arabic ? ar : en;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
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
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = '$error');
      unawaited(widget.speak('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
        backgroundColor: AppColors.background,
        appBar: AppBar(title: Text(t('الحساب', 'Account'))),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            if (account != null)
              Text(
                '${account.displayName.isEmpty ? '' : '${account.displayName} · '}${account.email}',
                style: const TextStyle(fontSize: 16, color: AppColors.muted),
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
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ),
            _bigButton(
              t('ربط مرافق', 'Link a caregiver'),
              Icons.family_restroom,
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LinkCaregiverScreen(
                    arabic: widget.arabic,
                    speak: widget.speak,
                    onLinksChanged: widget.onLinksChanged,
                    listenForCode: widget.listenForCode,
                    accounts: _accounts,
                  ),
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
            }, color: AppColors.panelRaised),
          ],
        ),
      ),
    );
  }
}
