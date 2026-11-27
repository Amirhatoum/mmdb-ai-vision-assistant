import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../services/account_service.dart';
import '../services/development_config_service.dart';

/// Sign in, create an account, or reset a forgotten password with the
/// recovery code. Arabic first, large controls, every field labelled for
/// TalkBack. Shown before the assistant whenever nobody is signed in.
class AccountScreen extends StatefulWidget {
  final AccountService accounts;
  final VoidCallback onSignedIn;

  const AccountScreen({
    super.key,
    required this.accounts,
    required this.onSignedIn,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

enum _Mode { signIn, signUp, recover }

class _AccountScreenState extends State<AccountScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  var _mode = _Mode.signIn;
  var _arabic = true;
  var _busy = false;
  String? _error;
  String? _recoveryCode;

  String t(String ar, String en) => _arabic ? ar : en;

  @override
  void dispose() {
    for (final controller in [_email, _password, _confirm, _name, _code]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _announce(String message) {
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      _arabic ? TextDirection.rtl : TextDirection.ltr,
    );
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (_mode != _Mode.signIn && _password.text != _confirm.text) {
      setState(
        () => _error = t(
          'كلمتي السر مش متطابقتين.',
          'The passwords do not match.',
        ),
      );
      _announce(_error!);
      return;
    }
    setState(() => _busy = true);
    try {
      final outcome = switch (_mode) {
        _Mode.signIn => await widget.accounts.signIn(
          _email.text,
          _password.text,
        ),
        _Mode.signUp => await widget.accounts.signUp(
          email: _email.text,
          password: _password.text,
          displayName: _name.text,
          language: _arabic ? 'ar' : 'en',
        ),
        _Mode.recover => await widget.accounts.recover(
          _email.text,
          _code.text,
          _password.text,
        ),
      };
      if (!mounted) return;
      if (outcome.recoveryCode != null) {
        setState(() => _recoveryCode = outcome.recoveryCode);
        _announce(
          t(
            'احفظ رمز الاسترجاع: ${_spell(outcome.recoveryCode!)}',
            'Save your recovery code: ${_spell(outcome.recoveryCode!)}',
          ),
        );
      } else {
        widget.onSignedIn();
      }
    } on AccountException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
      _announce(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = t('ما قدرت أوصل للخادم.', 'Could not reach the server.'),
      );
      _announce(_error!);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _spell(String code) =>
      code.split('').where((c) => c != '-').join(' ');

  Widget _field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    TextInputType? keyboard,
    List<String>? hints,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        obscureText: secret,
        keyboardType: keyboard,
        autofillHints: hints,
        enableSuggestions: !secret,
        autocorrect: false,
        style: const TextStyle(fontSize: 20, color: Colors.white),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 18, color: Color(0xFFB6C6D4)),
          filled: true,
          fillColor: const Color(0xFF0F1D2C),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 18,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recovery = _recoveryCode;
    return Directionality(
      textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: const Color(0xFF07111F),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        t('تسجيل الدخول', 'Sign in'),
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _arabic = !_arabic),
                    child: Text(
                      _arabic ? 'English' : 'العربية',
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (recovery != null) ...[
                Text(
                  t(
                    'هيدا رمز الاسترجاع. هو الطريقة الوحيدة لترجع كلمة السر إذا نسيتها. اكتبه أو خلي حدا تثق فيه يحفظه.',
                    'This is your recovery code. It is the only way to reset a forgotten password. Write it down or ask someone you trust to keep it.',
                  ),
                  style: const TextStyle(
                    fontSize: 18,
                    color: Color(0xFFDDE7EF),
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  label: t('رمز الاسترجاع', 'Recovery code'),
                  value: _spell(recovery),
                  child: SelectableText(
                    recovery,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 30,
                      letterSpacing: 3,
                      color: Color(0xFF46E6B0),
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 64,
                  child: FilledButton(
                    onPressed: widget.onSignedIn,
                    child: Text(
                      t('حفظته، كمّل', 'I saved it — continue'),
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
                ),
              ] else ...[
                SegmentedButton<_Mode>(
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    minimumSize: const WidgetStatePropertyAll(Size(0, 56)),
                    textStyle: const WidgetStatePropertyAll(
                      TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? const Color(0xFF04150F)
                          : Colors.white,
                    ),
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? const Color(0xFF46E6B0)
                          : const Color(0xFF0F1D2C),
                    ),
                  ),
                  segments: [
                    ButtonSegment(
                      value: _Mode.signIn,
                      label: Text(t('دخول', 'Sign in')),
                    ),
                    ButtonSegment(
                      value: _Mode.signUp,
                      label: Text(t('حساب جديد', 'New account')),
                    ),
                    ButtonSegment(
                      value: _Mode.recover,
                      label: Text(t('نسيت كلمة السر', 'Forgot')),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (value) => setState(() {
                    _mode = value.first;
                    _error = null;
                  }),
                ),
                const SizedBox(height: 20),
                if (_error != null)
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF4B1B27),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 18,
                          color: Color(0xFFFFC7CD),
                        ),
                      ),
                    ),
                  ),
                if (_mode == _Mode.signUp)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      t(
                        'هيدا حساب الشخص اللي بيستعمل المساعد على هالتلفون. استعمل إيميل غير إيميل المرافق.',
                        'This is the account of the person who uses the assistant on this phone. Use a different email from the caregiver\'s.',
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        color: Color(0xFFFFF7B8),
                      ),
                    ),
                  ),
                _field(
                  _email,
                  t('البريد الإلكتروني', 'Email'),
                  keyboard: TextInputType.emailAddress,
                  hints: const [AutofillHints.email],
                ),
                if (_mode == _Mode.signUp)
                  _field(
                    _name,
                    t('اسمك', 'Your name'),
                    hints: const [AutofillHints.name],
                  ),
                if (_mode == _Mode.recover)
                  _field(_code, t('رمز الاسترجاع', 'Recovery code')),
                _field(
                  _password,
                  _mode == _Mode.recover
                      ? t('كلمة سر جديدة', 'New password')
                      : t('كلمة السر', 'Password'),
                  secret: true,
                  hints: [
                    _mode == _Mode.signIn
                        ? AutofillHints.password
                        : AutofillHints.newPassword,
                  ],
                ),
                if (_mode != _Mode.signIn)
                  _field(
                    _confirm,
                    t('عيد كلمة السر', 'Repeat password'),
                    secret: true,
                    hints: const [AutofillHints.newPassword],
                  ),
                if (_mode != _Mode.signIn)
                  Text(
                    t('٨ أحرف على الأقل.', 'At least 8 characters.'),
                    style: const TextStyle(
                      fontSize: 16,
                      color: Color(0xFF91A7BA),
                    ),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 64,
                  child: FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _busy
                          ? t('لحظة...', 'Please wait...')
                          : switch (_mode) {
                              _Mode.signIn => t('دخول', 'Sign in'),
                              _Mode.signUp => t(
                                'أنشئ الحساب',
                                'Create account',
                              ),
                              _Mode.recover => t(
                                'غيّر كلمة السر',
                                'Reset password',
                              ),
                            },
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
                ),
                if (localDevelopmentBuild) ...[
                  const SizedBox(height: 32),
                  const Divider(color: Color(0xFF20364B)),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            await widget.accounts.useDevelopmentSession();
                            widget.onSignedIn();
                          },
                    child: Text(
                      t(
                        'جلسة المطوّر (للتجربة فقط)',
                        'Developer session (testing only)',
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        color: Color(0xFF91A7BA),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Decides between the sign-in screen and the assistant.
class AccountGate extends StatefulWidget {
  final Widget Function() assistant;

  const AccountGate({super.key, required this.assistant});

  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> {
  final _accounts = AccountService.instance;
  var _loaded = false;

  @override
  void initState() {
    super.initState();
    _accounts.load().whenComplete(() {
      if (mounted) setState(() => _loaded = true);
    });
    _accounts.modeNotifier.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _accounts.modeNotifier.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(
        backgroundColor: Color(0xFF07111F),
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_accounts.mode == AuthMode.none) {
      return AccountScreen(
        accounts: _accounts,
        onSignedIn: () => setState(() {}),
      );
    }
    final account = _accounts.account;
    if (_accounts.mode == AuthMode.account &&
        account != null &&
        !account.isUser) {
      return _CaregiverAccountOnPhone(
        accounts: _accounts,
        email: account.email,
      );
    }
    return widget.assistant();
  }
}

/// The phone is for the person who uses the assistant. A caregiver account
/// signed in here could not create codes or share anything, so explain that
/// instead of silently showing an assistant that cannot link.
class _CaregiverAccountOnPhone extends StatelessWidget {
  const _CaregiverAccountOnPhone({required this.accounts, required this.email});

  final AccountService accounts;
  final String email;

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(fontSize: 18, color: Colors.white, height: 1.4);
    return Scaffold(
      backgroundColor: const Color(0xFF07111F),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            Semantics(
              header: true,
              liveRegion: true,
              child: const Text(
                'This is a caregiver account\nهيدا حساب مرافق',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Signed in as $email (caregiver). Caregivers use the dashboard on the computer.\n\n'
              'On this phone, create the account of the person who uses the assistant, with a DIFFERENT email. Then press Link a caregiver to get the code, and type it on the dashboard with the caregiver account.',
              style: text,
            ),
            const SizedBox(height: 12),
            const Text(
              'التلفون مفتوح بحساب مرافق. المرافق بيستعمل اللوحة عالكمبيوتر. على هالتلفون اعمل حساب الشخص اللي بيستعمل المساعد، بإيميل تاني، وبعدين اضغط ربط مرافق لتاخد الرمز.',
              style: text,
              textDirection: TextDirection.rtl,
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: 62,
              child: FilledButton.icon(
                icon: const Icon(Icons.person_add),
                label: const Text(
                  'Sign out and create the user account',
                  style: TextStyle(fontSize: 18),
                ),
                onPressed: () async {
                  accounts.openLinkAfterSignIn = true;
                  await accounts.signOut();
                },
              ),
            ),
            if (localDevelopmentBuild) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 56,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    await accounts.signOut();
                    await accounts.useDevelopmentSession();
                  },
                  child: const Text('Developer session (testing only)'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
