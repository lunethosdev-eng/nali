import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/music_api_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../widgets/admin_profile_style_moderation.dart';

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  File? _image;
  bool _saving = false;
  List<Map<String, dynamic>> _announcements = [];
  final _apiUrlCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await SupabaseService.getAnnouncements();
    final base = await MusicApiService.baseUrl;
    setState(() {
      _announcements = list;
      _apiUrlCtrl.text = base;
    });
  }

  Future<void> _saveApiUrl() async {
    final url = _apiUrlCtrl.text.trim();
    if (url.isEmpty) return;
    try {
      await MusicApiService.setBaseUrl(url);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('API base actualizada globalmente'), backgroundColor: Color(0xfffc3c44)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _pickImage() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x != null) setState(() => _image = File(x.path));
  }

  Future<void> _create() async {
    if (_titleCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      String? imageUrl;
      if (_image != null) {
        final path = 'announcements/${DateTime.now().millisecondsSinceEpoch}.jpg';
        await SupabaseService.kokoro.storage.from('avatars').upload(path, _image!);
        imageUrl = SupabaseService.kokoro.storage.from('avatars').getPublicUrl(path);
      }
      await SupabaseService.createAnnouncement(
        title: _titleCtrl.text.trim(),
        body: _bodyCtrl.text.trim().isEmpty ? null : _bodyCtrl.text.trim(),
        imageUrl: imageUrl,
      );
      _titleCtrl.clear();
      _bodyCtrl.clear();
      setState(() => _image = null);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Anuncio creado'), backgroundColor: Color(0xfffc3c44)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!SupabaseService.isOwner) {
      return Scaffold(
        backgroundColor: const Color(0xFF0A0A0C),
        appBar: AppBar(title: const Text('Admin')),
        body: const Center(child: Text('Solo el dueño puede acceder', style: TextStyle(color: Colors.white54))),
      );
    }

    return DefaultTabController(length: 3, child: Scaffold(
      backgroundColor: const Color(0xFF0A0A0C),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Panel de admin', style: TextStyle(fontWeight: FontWeight.w700)),
        bottom: const TabBar(
          dividerColor: Colors.transparent,
          indicatorColor: Color(0xfffc3c44),
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          tabs: [
            Tab(icon: Icon(Icons.campaign_outlined), text: 'Anuncios'),
            Tab(icon: Icon(Icons.style_outlined), text: 'Estilos'),
            Tab(icon: Icon(Icons.dns_outlined), text: 'Servidor'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Crear anuncio / mini-evento', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          LiquidGlass(
            blur: 16,
            opacity: 0.07,
            borderRadius: BorderRadius.circular(14),
            child: TextField(
              controller: _titleCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Título',
                hintStyle: TextStyle(color: Colors.white38),
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          LiquidGlass(
            blur: 16,
            opacity: 0.07,
            borderRadius: BorderRadius.circular(14),
            child: TextField(
              controller: _bodyCtrl,
              maxLines: 3,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Descripción (opcional)',
                hintStyle: TextStyle(color: Colors.white38),
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: _pickImage,
            child: LiquidGlass(
              blur: 16,
              opacity: 0.07,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: 120,
                alignment: Alignment.center,
                child: _image != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: kIsWeb ? Image.network(_image!.path, height: 110, fit: BoxFit.cover) : Image.file(_image!, height: 110, fit: BoxFit.cover),
                      )
                    : const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined, color: Colors.white38, size: 32),
                          SizedBox(height: 6),
                          Text('Agregar imagen', style: TextStyle(color: Colors.white38, fontSize: 13)),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Vista previa', style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: Listenable.merge([_titleCtrl, _bodyCtrl]),
            builder: (_, __) => _preview(
              _titleCtrl.text.isEmpty ? 'Título del anuncio' : _titleCtrl.text,
              _bodyCtrl.text,
              _image == null ? null : (kIsWeb ? Image.network(_image!.path, fit: BoxFit.cover) : Image.file(_image!, fit: BoxFit.cover)),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: _saving ? null : _create,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xfffc3c44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Publicar', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
          const SizedBox(height: 32),
          const Text('Anuncios activos', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          ..._announcements.map((a) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _preview('${a['title'] ?? ''}', '${a['body'] ?? ''}',
                    a['image_url'] == null ? null : Image.network('${a['image_url']}', fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.white10))),
              )),
          ]),
          ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Moderación del marketplace de estilos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text('Revisa los estilos enviados por desarrolladores. Puedes aprobarlos o rechazarlos inmediatamente; no hay una espera obligatoria de 24 horas.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.45)),
          const SizedBox(height: 12),
          const AdminProfileStyleModerationPanel(),
          ]),
          ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Servidor de música (túnel)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text('Cuando el link de Cloudflare expire, pega el nuevo aquí. Aplica a todos los usuarios.',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 10),
          LiquidGlass(
            blur: 16,
            opacity: 0.07,
            borderRadius: BorderRadius.circular(14),
            child: TextField(
              controller: _apiUrlCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: const InputDecoration(
                hintText: 'https://....trycloudflare.com',
                hintStyle: TextStyle(color: Colors.white24),
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 10),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xfffc3c44)),
            onPressed: _saveApiUrl,
            child: const Text('Guardar URL global', style: TextStyle(color: Colors.white)),
          ),
          ]),
        ],
      ),
    ));
  }

  Widget _preview(String title, String body, Widget? image) => Material(
        color: const Color(0xff1c1c1e),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (image != null) AspectRatio(aspectRatio: 16 / 9, child: image),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
              if (body.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(body, style: const TextStyle(color: Colors.white60, fontSize: 13)),
              ],
            ]),
          ),
        ]),
      );
}
