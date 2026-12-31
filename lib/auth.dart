import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'core.dart';
import 'shared.dart';

class AuthService {
  static FirebaseAuth get _auth => FirebaseAuth.instance;

  static User? get user => _auth.currentUser;

  static String get displayName {
    final u = user;
    if (u == null) return 'Daily Task';
    final n = u.displayName;
    if (n != null && n.trim().isNotEmpty) return n;
    return u.email?.split('@').first ?? 'Daily Task';
  }

  static String get subtitle => user?.email ?? '';

  static Future<void> signIn(String email, String password) =>
      _auth.signInWithEmailAndPassword(email: email, password: password);

  static Future<void> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    final created = (await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    )).user;
    if (created != null && name.trim().isNotEmpty) {
      await created.updateDisplayName(name.trim());
      await created.reload();
    }
  }

  static Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: email);

  static Future<void> signOut() => _auth.signOut();

  static String message(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'That email address does not look right.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Wrong email or password.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'email-already-in-use':
      case 'credential-already-in-use':
        return 'An account with this email already exists. Try logging in.';
      case 'weak-password':
        return 'Choose a stronger password (at least 6 characters).';
      case 'network-request-failed':
        return 'No internet connection. Check it and try again.';
      case 'too-many-requests':
        return 'Too many attempts. Wait a little and try again.';
      case 'operation-not-allowed':
        return 'This sign-in method is turned off in Firebase. Open the Firebase console, go to Authentication > Sign-in method, and enable it.';
      default:
        return 'Something went wrong (${e.code}). Please try again.';
    }
  }
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  static const _lav = Color(0xFFA5A0FF);

  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  bool _signup = false;
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  static final _emailRx = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  String? _vName(String? v) =>
      (v == null || v.trim().length < 2) ? 'Enter your name' : null;
  String? _vEmail(String? v) =>
      _emailRx.hasMatch((v ?? '').trim()) ? null : 'Enter a valid email';
  String? _vPass(String? v) {
    if (v == null || v.isEmpty) return 'Enter your password';
    if (_signup && v.length < 6) return 'Use at least 6 characters';
    return null;
  }

  String? _vConfirm(String? v) =>
      v != _password.text ? 'Passwords do not match' : null;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? problem;
    try {
      await action();
    } on FirebaseAuthException catch (e) {
      debugPrint('Auth error: ${e.code} - ${e.message}');
      problem = AuthService.message(e);
    } on FirebaseException catch (e) {
      debugPrint('Firebase error: ${e.code} - ${e.message}');
      problem =
          'Firebase error (${e.code}). Is Firebase set up correctly in this app?';
    } catch (e) {
      debugPrint('Auth error: $e');
      problem = 'Something went wrong: $e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = problem;
    });
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(problem), duration: const Duration(seconds: 8)),
      );
    }
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final email = _email.text.trim();
    await _run(() async {
      if (_signup) {
        await AuthService.signUp(
          name: _name.text,
          email: email,
          password: _password.text,
        );
      } else {
        await AuthService.signIn(email, _password.text);
      }
    });
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (!_emailRx.hasMatch(email)) {
      setState(
        () => _error =
            'Type your email above first, then tap "Forgot password?".',
      );
      return;
    }
    await _run(() async {
      await AuthService.sendPasswordReset(email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password reset email sent to $email')),
        );
      }
    });
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required String? Function(String?) validator,
    bool password = false,
    TextInputType? type,
    Iterable<String>? autofill,
    TextInputAction? action,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          obscureText: password && _hide,
          keyboardType: type,
          autofillHints: autofill,
          textInputAction: action,
          validator: validator,
          enabled: !_busy,
          style: const TextStyle(fontSize: 14),
          decoration: fieldDec('').copyWith(
            suffixIcon: password
                ? IconButton(
                    tooltip: _hide ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _hide = !_hide),
                    icon: Icon(
                      _hide
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                      color: AppColors.muted,
                    ),
                  )
                : null,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 36,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Center(
                      child: Text(
                        'Daily Task',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Center(
                      child: Text(
                        'Build better habits, one day at a time.',
                        style: TextStyle(fontSize: 13, color: AppColors.muted),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AppColors.field,
                        border: Border.all(color: AppColors.line),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          for (var i = 0; i < 2; i++)
                            Expanded(
                              child: GestureDetector(
                                onTap: _busy
                                    ? null
                                    : () => setState(() {
                                        _signup = i == 1;
                                        _error = null;
                                      }),
                                child: Container(
                                  height: 40,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: (i == 1) == _signup
                                        ? AppColors.primary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Text(
                                    i == 0 ? 'Log in' : 'Sign up',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: (i == 1) == _signup
                                          ? Colors.white
                                          : AppColors.text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    if (_signup)
                      _field(
                        label: 'Name',
                        controller: _name,
                        validator: _vName,
                        autofill: const [AutofillHints.name],
                        action: TextInputAction.next,
                      ),
                    _field(
                      label: 'Email',
                      controller: _email,
                      validator: _vEmail,
                      type: TextInputType.emailAddress,
                      autofill: const [AutofillHints.email],
                      action: TextInputAction.next,
                    ),
                    _field(
                      label: 'Password',
                      controller: _password,
                      validator: _vPass,
                      password: true,
                      autofill: [
                        _signup
                            ? AutofillHints.newPassword
                            : AutofillHints.password,
                      ],
                      action: _signup
                          ? TextInputAction.next
                          : TextInputAction.done,
                    ),
                    if (_signup)
                      _field(
                        label: 'Confirm password',
                        controller: _confirm,
                        validator: _vConfirm,
                        password: true,
                        action: TextInputAction.done,
                      ),
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A1519),
                          border: Border.all(color: const Color(0xFF6B2B33)),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 18,
                              color: AppColors.red,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _error!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.red,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.green,
                          foregroundColor: const Color(0xFF06210F),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Text(_signup ? 'Create account' : 'Log in'),
                      ),
                    ),
                    if (!_signup)
                      Align(
                        alignment: Alignment.center,
                        child: TextButton(
                          onPressed: _busy ? null : _forgot,
                          style: TextButton.styleFrom(foregroundColor: _lav),
                          child: const Text('Forgot password?'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
