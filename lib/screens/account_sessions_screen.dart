import 'package:flutter/material.dart';
import 'package:nali/services/account_sessions_service.dart';
import 'package:nali/services/supabase_service.dart';

class AccountSessionsScreen extends StatefulWidget {
  const AccountSessionsScreen({super.key});
  @override
  State<AccountSessionsScreen> createState() => _AccountSessionsScreenState();
}
class _AccountSessionsScreenState extends State<AccountSessionsScreen> {
  List<Map<String, String>> _accounts = [];
  bool _loading = true;
  @override
  void initState() { super.initState(); _refresh(); }
  Future<void> _refresh() async {
    await AccountSessionsService.instance.saveCurrent();
    final data = await AccountSessionsService.instance.list();
    if (mounted) setState(() { _accounts = data; _loading = false; });
  }
  Future<void> _addAccount() async {
    final email = TextEditingController(), password = TextEditingController(), pin = TextEditingController();
    final values = await showDialog<List<String>>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Agregar cuenta Nali'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Correo')),
        TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Contraseña')),
        TextField(controller: pin, obscureText: true, decoration: const InputDecoration(labelText: 'PIN (si aplica)')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, [email.text.trim(), password.text, pin.text]), child: const Text('Iniciar sesión'))],
    ));
    if (values == null) { email.dispose(); password.dispose(); pin.dispose(); return; }
    try {
      await SupabaseService.signIn(email: values[0], password: values[1], pin: values[2].isEmpty ? null : values[2]);
      await AccountSessionsService.instance.saveCurrent();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sesión agregada y guardada en almacenamiento seguro.')));
      await _refresh();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo agregar: $e'))); }
    email.dispose(); password.dispose(); pin.dispose();
  }
  static const _blue = Color(0xff0a84ff);

  // Una fila por correo; si hay sesiones repetidas gana la cuenta actual.
  List<Map<String, String>> get _unique {
    final byEmail = <String, Map<String, String>>{};
    for (final a in _accounts) {
      final key = (a['email'] ?? a['userId'] ?? '').toLowerCase();
      if (!byEmail.containsKey(key) || a['userId'] == SupabaseService.currentUser?.id) byEmail[key] = a;
    }
    return byEmail.values.toList();
  }

  Future<void> _switch(Map<String, String> account) async {
    try {
      await AccountSessionsService.instance.switchTo(account['refreshToken'] ?? '');
      await _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al cambiar cuenta: $error')));
    }
  }

  Future<void> _remove(String email) async {
    for (final a in _accounts.where((a) => a['email'] == email).toList()) {
      await AccountSessionsService.instance.remove(a['userId'] ?? '');
    }
    await _refresh();
  }

  Widget _group(List<Widget> children) => Material(
        color: const Color(0xff1c1c1e),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      );

  Widget _accountTile(Map<String, String> account) {
    final isCurrent = account['userId'] == SupabaseService.currentUser?.id;
    final email = account['email'] ?? 'Cuenta';
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: CircleAvatar(
        radius: 23,
        backgroundColor: Colors.primaries[email.hashCode % Colors.primaries.length].shade700,
        child: Text(email.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ),
      title: Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15)),
      subtitle: Text(isCurrent ? 'Activa' : 'Toca para cambiar', style: TextStyle(color: isCurrent ? _blue : Colors.white38, fontSize: 12)),
      trailing: isCurrent
          ? const Icon(Icons.check_rounded, color: _blue)
          : IconButton(
              tooltip: 'Quitar cuenta guardada',
              icon: const Icon(Icons.remove_circle_outline_rounded, color: Color(0xffff453a)),
              onPressed: () => _remove(email),
            ),
      onTap: isCurrent ? null : () => _switch(account),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _unique;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Cuentas')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _group([
                  for (var i = 0; i < accounts.length; i++) ...[
                    if (i > 0) const Divider(height: 1, indent: 78, color: Colors.white12),
                    _accountTile(accounts[i]),
                  ],
                ]),
                const SizedBox(height: 16),
                _group([
                  ListTile(
                    leading: const Icon(Icons.add_rounded, color: _blue),
                    title: const Text('Agregar cuenta', style: TextStyle(color: _blue)),
                    onTap: _addAccount,
                  ),
                ]),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text('Tus sesiones se guardan en el almacén seguro del dispositivo.',
                      style: TextStyle(color: Colors.white38, fontSize: 12)),
                ),
              ],
            ),
    );
  }
}
