import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/supabase_service.dart';
import '../widgets/liquid_glass.dart';

class ProfileStyleMarketplaceScreen extends StatefulWidget {
  final bool allowPublish;
  const ProfileStyleMarketplaceScreen({super.key, this.allowPublish = false});
  @override
  State<ProfileStyleMarketplaceScreen> createState() => _ProfileStyleMarketplaceScreenState();
}

class _ProfileStyleMarketplaceScreenState extends State<ProfileStyleMarketplaceScreen> {
  final _db = Supabase.instance.client;
  List<Map<String, dynamic>> _styles = [];
  bool _loading = true;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try { final rows = await _db.from('profile_styles').select('id,author_id,name,style_key,description,preview_url,style_config').eq('status','published').order('created_at',ascending:false).limit(80); _styles = List<Map<String,dynamic>>.from(rows); } catch (_) { _styles = []; }
    if (mounted) setState(() => _loading = false);
  }
  Future<void> _publish() async {
    final name = TextEditingController(), key = TextEditingController(text: 'custom_${DateTime.now().millisecondsSinceEpoch}'), description = TextEditingController(), preview = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(backgroundColor: const Color(0xff17171c), title: const Text('Publicar estilo', style: TextStyle(color: Colors.white)), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final entry in <String,TextEditingController>{'Nombre':name,'ID del estilo':key,'Descripción':description,'URL de vista previa':preview}.entries) Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(controller: entry.value, style: const TextStyle(color: Colors.white), decoration: InputDecoration(labelText: entry.key, labelStyle: const TextStyle(color: Colors.white54))))])), actions: [TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Enviar a revisión'))]));
    if (ok != true) { name.dispose(); key.dispose(); description.dispose(); preview.dispose(); return; }
    try {
      final user = SupabaseService.currentUser; if (user == null) throw StateError('Inicia sesión.');
      await _db.from('profile_styles').insert({'author_id':user.id,'name':name.text.trim(),'style_key':key.text.trim(),'description':description.text.trim(),'preview_url':preview.text.trim().isEmpty?null:preview.text.trim(),'status':'pending'});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Estilo enviado a revisión.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e'))); }
    name.dispose(); key.dispose(); description.dispose(); preview.dispose();
  }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: const Color(0xff09090d), appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Estilos de perfil', style: TextStyle(color: Colors.white)), actions: [if (widget.allowPublish) IconButton(onPressed: _publish, icon: const Icon(Icons.add_rounded, color: Colors.white))]), body: _loading ? const Center(child: CircularProgressIndicator()) : _styles.isEmpty ? const Center(child: Text('Todavía no hay estilos publicados.', style: TextStyle(color: Colors.white54))) : GridView.builder(padding: const EdgeInsets.all(16), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: .82), itemCount: _styles.length, itemBuilder: (ctx,i) { final style = _styles[i], url = style['preview_url']?.toString() ?? ''; return GestureDetector(onTap: () => Navigator.pop(context, style), child: LiquidGlass(borderRadius: BorderRadius.circular(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(18)), child: url.startsWith('http') ? Image.network(url, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_,__,___)=>_preview(style)) : _preview(style))), Padding(padding: const EdgeInsets.all(10), child: Text(style['name']?.toString() ?? 'Style', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))), Padding(padding: const EdgeInsets.fromLTRB(10,0,10,10), child: Text(style['description']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11))) ]))); }));
  Widget _preview(Map<String,dynamic> style) => Container(width:double.infinity,color:const Color(0xff252538),alignment:Alignment.center,child:const Icon(Icons.palette_outlined,color:Colors.white54,size:42));
}
