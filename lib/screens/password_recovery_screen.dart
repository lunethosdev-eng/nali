import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';

class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({super.key});

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _showPassword = false;
  bool _showConfirm = false;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.length < 8) {
      _show(t('La contraseña debe tener al menos 8 caracteres.',
          'Password must be at least 8 characters.'));
      return;
    }
    if (_password.text != _confirm.text) {
      _show(t('Las contraseñas no coinciden.', 'Passwords do not match.'));
      return;
    }
    setState(() => _saving = true);
    try {
      await SupabaseService.kokoro.auth
          .updateUser(UserAttributes(password: _password.text));
      if (mounted) {
        _show(t('Contraseña actualizada.', 'Password updated.'));
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        _show(t('No se pudo actualizar la contraseña: $e',
            'Could not update password: $e'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: const Color(0xFF202020),
      behavior: SnackBarBehavior.floating,
    ));
  }

  InputDecoration _decoration(String label, bool visible, VoidCallback toggle) =>
      InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white54),
        filled: true,
        fillColor: const Color(0xFF171717),
        prefixIcon: const Icon(Icons.lock_outline_rounded, color: Colors.white38),
        suffixIcon: IconButton(
          onPressed: toggle,
          icon: Icon(visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: Colors.white38, size: 20),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFFFA3545), width: 1.2),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF080808),
        appBar: AppBar(
          backgroundColor: const Color(0xFF080808),
          foregroundColor: Colors.white,
          elevation: 0,
          title: Text(t('Recuperar acceso', 'Recover access')),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Image.asset('assets/logo/nali_mark.png',
                          width: 52, height: 52, fit: BoxFit.contain),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      t('Una nueva contraseña.', 'A new password.'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 29,
                        height: 1.12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.7,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      t('Elige una contraseña segura para volver a tu música.',
                          'Choose a secure password to get back to your music.'),
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 14, height: 1.5),
                    ),
                    const SizedBox(height: 28),
                    TextField(
                      controller: _password,
                      obscureText: !_showPassword,
                      style: const TextStyle(color: Colors.white),
                      decoration: _decoration(
                        t('Nueva contraseña', 'New password'),
                        _showPassword,
                        () => setState(() => _showPassword = !_showPassword),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _confirm,
                      obscureText: !_showConfirm,
                      style: const TextStyle(color: Colors.white),
                      decoration: _decoration(
                        t('Confirmar contraseña', 'Confirm password'),
                        _showConfirm,
                        () => setState(() => _showConfirm = !_showConfirm),
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      height: 54,
                      child: ElevatedButton(
                        onPressed: _saving ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFA3545),
                          disabledBackgroundColor: const Color(0xFF713039),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: _saving
                            ? const SizedBox(
                                width: 21,
                                height: 21,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : Text(
                                t('Actualizar contraseña', 'Update password'),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
