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
    return Scaffold(
      backgroundColor: const Color(0xFF080808),
      body: Stack(
        children: [
          // Ambient blobs
          Positioned(
            top: -100,
            left: -80,
            child: _blob(220, const Color(0xfffa3545).withOpacity(0.10)),
          ),
          Positioned(
            bottom: 80,
            right: -60,
            child: _blob(180, const Color(0xfffa3545).withOpacity(0.05)),
          ),
          SafeArea(
            child: FadeTransition(
              opacity: _slide,
              child: SlideTransition(
                position: Tween<Offset>(
                        begin: const Offset(0, 0.06), end: Offset.zero)
                    .animate(_slide),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 400),
                      child: Column(
                        children: [
                          const SizedBox(height: 24),
                          Image.asset('assets/logo/nali_mark.png', width: 48, height: 48, fit: BoxFit.contain),
                          const SizedBox(height: 7),
                          const Text('NALI', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 3.4)),
                          const SizedBox(height: 18),
                          Text(
                            _register
                                ? t('Empieza tu experiencia musical', 'Start your music experience')
                                : t('Qué bueno verte de nuevo', 'Good to see you again'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 28, height: 1.12, fontWeight: FontWeight.w800, letterSpacing: -0.7),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _register
                                ? t('Crea tu cuenta y haz Nali tuyo.', 'Create your account and make Nali yours.')
                                : t('Tu música te está esperando.', 'Your music is waiting for you.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 14, height: 1.4),
                          ),
                          const SizedBox(height: 28),
                          // Glass card
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: const Color(0xFF171717),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: Colors.white.withOpacity(0.07)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_register) ...[
                                  _field(
                                      _user,
                                      t('Usuario (3–4)', 'Username (3–4)'),
                                      Icons.alternate_email_rounded),
                                  const SizedBox(height: 12),
                                  _field(
                                      _nick,
                                      t('Nombre (3 caracteres)',
                                          'Name (3 characters)'),
                                      Icons.badge_outlined),
                                  const SizedBox(height: 12),
                                ],
                                _field(
                                    _email,
                                    t('Correo electrónico', 'Email'),
                                    Icons.mail_outline_rounded),
                                const SizedBox(height: 12),
                                _field(
                                  _pass,
                                  t('Contraseña (mín. 8)', 'Password (min 8)'),
                                  Icons.lock_outline_rounded,
                                  obscure: _obscure,
                                  suffix: IconButton(
                                    onPressed: () =>
                                        setState(() => _obscure = !_obscure),
                                    icon: Icon(
                                      _obscure
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      color: Colors.white38,
                                      size: 20,
                                    ),
                                  ),
                                ),
                                if (_register) ...[
                                  const SizedBox(height: 8),
                                  CheckboxListTile(
                                    value: _acceptedTerms,
                                    onChanged: _loading ? null : (value) => setState(() => _acceptedTerms = value ?? false),
                                    activeColor: const Color(0xfffa3545),
                                    controlAffinity: ListTileControlAffinity.leading,
                                    contentPadding: EdgeInsets.zero,
                                    dense: true,
                                    title: Text(t('Acepto los términos y condiciones', 'I accept the terms and conditions'), style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 12)),
                                  ),
                                ],
                                if (_needPin) ...[
                                  const SizedBox(height: 12),
                                  _field(
                                      _pin,
                                      t('PIN de cuenta', 'Account PIN'),
                                      Icons.pin_outlined,
                                      obscure: true),
                                ],
                                if (_error != null) ...[
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xfffa3545)
                                          .withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(_error!,
                                        style: const TextStyle(
                                            color: Color(0xffff9a9e),
                                            fontSize: 12.5)),
                                  ),
                                ],
                                const SizedBox(height: 18),
                                SizedBox(
                                  height: 52,
                                  child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor:
                                          const Color(0xfffa3545),
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14)),
                                    ),
                                    onPressed: _loading ? null : _submit,
                                    child: _loading
                                        ? const SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2.2,
                                                color: Colors.white),
                                          )
                                        : Text(
                                            _register
                                                ? t('Crear cuenta',
                                                    'Create account')
                                                : t('Iniciar sesión',
                                                    'Sign in'),
                                            style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800,
                                                fontSize: 15.5),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!_register) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _loading ? null : _sendRecoveryLink,
                                child: Text(t('¿Olvidaste tu contraseña?', 'Forgot your password?'), style: const TextStyle(color: Color(0xfffa6570), fontSize: 12.5)),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Text(
                            t('O continúa con', 'Or continue with'),
                            style: TextStyle(
                                color: Colors.white.withOpacity(0.4),
                                fontSize: 12),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final e in [
                                ('google', 'Google'),
                                ('apple', 'Apple'),
                                ('microsoft', 'Microsoft'),
                                ('discord', 'Discord'),
                              ])
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    side: BorderSide(
                                        color: Colors.white.withOpacity(0.14)),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 10),
                                  ),
                                  onPressed: _loading
                                      ? null
                                      : () async {
                                          setState(() {
                                            _loading = true;
                                            _error = null;
                                          });
                                          try {
                                            await SupabaseService
                                                .signInWithOAuthProvider(e.$1);
                                            if (mounted &&
                                                SupabaseService.isLoggedIn) {
                                              Navigator.pushReplacementNamed(
                                                  context, '/firstpage');
                                            }
                                          } catch (err) {
                                            if (mounted) {
                                              setState(() => _error = err
                                                  .toString()
                                                  .replaceFirst(
                                                      'Exception: ', ''));
                                            }
                                          } finally {
                                            if (mounted) {
                                              setState(() => _loading = false);
                                            }
                                          }
                                        },
                                  child: Text(e.$2, style: const TextStyle(fontSize: 12.5)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: () => Navigator.pushReplacementNamed(
                                context, '/firstpage'),
                            child: Text(
                              t('Saltar por ahora', 'Skip for now'),
                              style: TextStyle(
                                  color: Colors.white.withOpacity(0.42),
                                  fontSize: 13),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () => setState(() {
                              _register = !_register;
                              _error = null;
                              _needPin = false;
                              _acceptedTerms = false;
                            }),
                            child: Text(
                              _register
                                  ? t('¿Ya tienes cuenta? Inicia sesión',
                                      'Already have an account? Sign in')
                                  : t('¿No tienes cuenta? Regístrate',
                                      'No account? Sign up'),
                              style: TextStyle(
                                  color: Colors.white.withOpacity(0.5),
                                  fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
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
