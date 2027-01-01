import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';

/// Redesigned auth — dark glass card, clear visual identity (v30).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen>
    with SingleTickerProviderStateMixin {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _user = TextEditingController();
  final _nick = TextEditingController();
  final _pin = TextEditingController();
  bool _register = false;
  bool _loading = false;
  bool _obscure = true;
  bool _needPin = false;
  bool _acceptedTerms = false;
  String? _error;
  late AnimationController _ctrl;
  late Animation<double> _slide;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..forward();
    _slide = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    _user.dispose();
    _nick.dispose();
    _pin.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final email = _email.text.trim();
      if (_register) {
        if (!_acceptedTerms) {
          throw Exception(t('Debes aceptar los términos y condiciones.', 'You must accept the terms and conditions.'));
        }
        final u = _user.text.trim();
        final n = _nick.text.trim();
        if (u.length < 3 || u.length > 4) {
          throw Exception(t('Usuario: 3 a 4 caracteres', 'Username: 3–4 chars'));
        }
        if (n.length != 3) {
          throw Exception(t('El nombre debe tener exactamente 3 caracteres.', 'Name must be exactly 3 characters.'));
        }
        if (_pass.text.length < 8) {
          throw Exception(t('Contraseña mín. 8', 'Password min 8'));
        }
        await SupabaseService.signUp(
          email: email,
          password: _pass.text,
          username: u,
          nickname: n,
        );
      } else {
        String? pin;
        if (email.toLowerCase() == 'lunethos.dev@gmail.com') {
          pin = _pin.text.trim();
          if (pin.isEmpty) {
            setState(() {
              _needPin = true;
              _loading = false;
            });
            return;
          }
        }
        await SupabaseService.signIn(
          email: email,
          password: _pass.text,
          pin: pin,
        );
      }
      if (!mounted) return;
      Navigator.pushReplacementNamed(context, '/firstpage');
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendRecoveryLink() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = t('Escribe tu correo para recibir el enlace de recuperación.', 'Enter your email to receive a recovery link.'));
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      await SupabaseService.sendPasswordRecovery(email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t('Si la cuenta existe, recibirás un enlace seguro por correo.', 'If the account exists, you will receive a secure link by email.')),
          backgroundColor: const Color(0xFF202020),
        ));
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String hint, {bool secret = false, TextInputType? type}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            keyboardType: type,
            obscureText: secret && _obscure,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: Colors.white38),
              filled: true,
              fillColor: Colors.white.withValues(alpha: .08),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              suffixIcon: secret
                  ? IconButton(onPressed: () => setState(() => _obscure = !_obscure), icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility, color: Colors.white38))
                  : null,
            ),
          ),
        );
    Future<void> google() async {
      setState(() {
        _loading = true;
        _error = null;
      });
      try {
        await SupabaseService.signInWithOAuthProvider('google');
      } catch (e) {
        if (mounted) setState(() => _error = '$e');
      }
      if (mounted) setState(() => _loading = false);
    }

    return Scaffold(
      backgroundColor: const Color(0xff09090d),
      body: Container(
        decoration: const BoxDecoration(gradient: RadialGradient(center: Alignment(0, -1), radius: 1.3, colors: [Color(0xff3a1730), Color(0xff09090d)])),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 800),
                curve: Curves.easeOutCubic,
                builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 30 * (1 - v)), child: child)),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 300),
                    alignment: Alignment.topCenter,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 52),
                      const SizedBox(height: 16),
                      Text(_register ? t('Crea tu cuenta', 'Create your account') : t('Hola de nuevo', 'Welcome back'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -1)),
                      const SizedBox(height: 28),
                      SizedBox(
                        height: 54,
                        child: FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
                          onPressed: _loading ? null : google,
                          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            const Text('G', style: TextStyle(color: Color(0xff4285f4), fontSize: 22, fontWeight: FontWeight.w900)),
                            const SizedBox(width: 12),
                            Text(t('Continuar con Google', 'Continue with Google'), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                      Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Text(t('o con tu correo', 'or with email'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38))),
                      field(_email, t('Correo', 'Email'), type: TextInputType.emailAddress),
                      field(_pass, t('Contraseña', 'Password'), secret: true),
                      if (_register) ...[
                        field(_user, t('Usuario', 'Username')),
                        field(_nick, 'Nickname'),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _acceptedTerms,
                          onChanged: (v) => setState(() => _acceptedTerms = v ?? false),
                          title: Text(t('Acepto los términos y condiciones', 'I accept the terms and conditions'), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                        ),
                      ],
                      if (_needPin) field(_pin, 'PIN', type: TextInputType.number),
                      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
                      SizedBox(
                        height: 54,
                        child: FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xfffc3c44), shape: const StadiumBorder()),
                          onPressed: _loading ? null : _submit,
                          child: _loading
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(_register ? t('Crear cuenta', 'Sign up') : t('Entrar', 'Sign in')),
                        ),
                      ),
                      if (!_register) TextButton(onPressed: _sendRecoveryLink, child: Text(t('¿Olvidaste tu contraseña?', 'Forgot your password?'))),
                      TextButton(
                        onPressed: () => setState(() {
                          _register = !_register;
                          _needPin = false;
                          _error = null;
                        }),
                        child: Text(_register ? t('Ya tengo cuenta', 'I have an account') : t('Crear cuenta', 'Create account')),
                      ),
                      TextButton(onPressed: () => Navigator.pushReplacementNamed(context, '/firstpage'), child: Text(t('Continuar sin cuenta', 'Continue as guest'), style: const TextStyle(color: Colors.white38))),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _blob(double s, Color c) => Container(
        width: s,
        height: s,
        decoration: BoxDecoration(shape: BoxShape.circle, color: c),
      );

  Widget _field(TextEditingController c, String hint, IconData icon,
      {bool obscure = false, Widget? suffix}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.07)),
      ),
      child: TextField(
        controller: c,
        obscureText: obscure,
        style: const TextStyle(color: Colors.white, fontSize: 15),
        cursorColor: const Color(0xfffa3545),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle:
              TextStyle(color: Colors.white.withOpacity(0.32), fontSize: 14),
          prefixIcon: Icon(icon, color: Colors.white38, size: 20),
          suffixIcon: suffix,
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
        ),
      ),
    );
  }
}
