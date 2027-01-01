import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/services/supabase_service.dart';

class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});
  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _c = List.generate(4, (_) => TextEditingController()); // nickname, usuario, correo, contraseña
  final _confirm = TextEditingController();
  int _step = 0;
  bool _busy = false, _hidden = true, _terms = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [..._c, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _next() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final v = _c[_step].text.trim();
    try {
      if (_step == 0 && v.isEmpty) throw 'Escribe un nickname.';
      if (_step == 1) {
        if (!RegExp(r'^[a-zA-Z0-9_.]{3,20}$').hasMatch(v)) throw 'De 3 a 20 letras, números, punto o guion bajo.';
        if (!await SupabaseService.isUsernameAvailable(v.toLowerCase())) throw 'Ese usuario ya está ocupado.';
      }
      if (_step == 2 && !RegExp(r'^\S+@\S+\.\S+$').hasMatch(v)) throw 'Escribe un correo válido.';
      if (_step == 3) {
        final pass = _c[3].text;
        if (pass.length < 8) throw 'Mínimo 8 caracteres.';
        if (pass != _confirm.text) throw 'Las contraseñas no coinciden.';
        if (!_terms) throw 'Debes aceptar los términos.';
        final res = await SupabaseService.signUp(
          email: _c[2].text.trim(),
          password: pass,
          username: _c[1].text.trim().toLowerCase(),
          nickname: _c[0].text.trim(),
        );
        if (res.session == null) throw 'Cuenta creada. Confirma tu correo y luego inicia sesión.';
        await SupabaseService.kokoro.auth.updateUser(UserAttributes(data: {'basics': true}));
        if (mounted) Navigator.pushNamedAndRemoveUntil(context, '/firstpage', (_) => false);
        return;
      }
      _step++;
    } catch (e) {
      _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _field(TextEditingController c, String hint, {bool secret = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          autofocus: c != _confirm,
          obscureText: secret && _hidden,
          keyboardType: hint == 'Correo' ? TextInputType.emailAddress : null,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(color: Colors.white, fontSize: 18),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Colors.white38),
            filled: true,
            fillColor: Colors.white10,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
            suffixIcon: secret ? IconButton(icon: Icon(_hidden ? Icons.visibility_off : Icons.visibility, color: Colors.white38), onPressed: () => setState(() => _hidden = !_hidden)) : null,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const titles = ['¿Cómo te llamas?', 'Elige tu usuario', '¿Cuál es tu correo?', 'Crea tu contraseña'];
    const hints = ['Nickname', 'usuario', 'Correo', 'Contraseña'];
    final base = _c[0].text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return Scaffold(
      backgroundColor: const Color(0xff09090d),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        leading: BackButton(onPressed: () => _step == 0 ? Navigator.pop(context) : setState(() { _step--; _error = null; })),
        title: LinearProgressIndicator(value: (_step + 1) / 4, color: Colors.white, backgroundColor: Colors.white12),
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          transitionBuilder: (child, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(.15, 0), end: Offset.zero).animate(a), child: child)),
          child: ListView(key: ValueKey(_step), padding: const EdgeInsets.all(28), children: [
            Text(titles[_step], style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1)),
            const SizedBox(height: 24),
            _field(_c[_step], hints[_step], secret: _step == 3),
            if (_step == 1 && base.length >= 2)
              Wrap(spacing: 8, children: [
                for (final s in [base, '${base}_nali', '$base.music'])
                  ActionChip(label: Text('@$s'), onPressed: () => setState(() => _c[1].text = s)),
              ]),
            if (_step == 3) ...[
              _field(_confirm, 'Repite la contraseña', secret: true),
              CheckboxListTile(
                value: _terms,
                onChanged: (v) => setState(() => _terms = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Acepto los términos y condiciones', style: TextStyle(color: Colors.white70, fontSize: 13)),
              ),
            ],
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
            const SizedBox(height: 20),
            SizedBox(
              height: 54,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
                onPressed: _busy ? null : _next,
                child: Text(_step == 3 ? 'Crear cuenta' : 'Continuar'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
