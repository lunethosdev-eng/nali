import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/widgets/liquid_glass.dart';

/// Visual profile canvas. Blocks can be reordered and resized; layout is persisted
/// in profiles.profile_layout so it survives navigation and other devices.
class ProfileLayoutEditorScreen extends StatefulWidget {
  const ProfileLayoutEditorScreen({super.key});
  @override
  State<ProfileLayoutEditorScreen> createState() => _ProfileLayoutEditorScreenState();
}

class _ProfileLayoutEditorScreenState extends State<ProfileLayoutEditorScreen> {
  final List<Map<String, dynamic>> _blocks = [
    {'id':'bio','label':'Biografía','icon':Icons.notes_rounded,'span':2,'height':112.0,'visible':true},
    {'id':'listening','label':'Listening Card','icon':Icons.graphic_eq_rounded,'span':2,'height':126.0,'visible':true},
    {'id':'favorites','label':'Favoritos','icon':Icons.favorite_rounded,'span':1,'height':150.0,'visible':true},
    {'id':'manga','label':'Mangas favoritos','icon':Icons.auto_stories_rounded,'span':1,'height':150.0,'visible':true},
    {'id':'links','label':'Enlaces','icon':Icons.link_rounded,'span':2,'height':92.0,'visible':true},
  ];
  bool _loading = true, _saving = false;

  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final p = await SupabaseService.getProfile();
      final raw = p?['profile_layout'];
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final index = _blocks.indexWhere((b) => b['id'] == item['id']);
            if (index >= 0) {
              _blocks[index]['span'] = (item['span'] as num?)?.toInt().clamp(1,2) ?? 2;
              _blocks[index]['height'] = (item['height'] as num?)?.toDouble().clamp(80,320) ?? 120.0;
              _blocks[index]['visible'] = item['visible'] != false;
            }
          }
        }
        final order = decoded.map((e) => e['id'].toString()).toList();
        _blocks.sort((a,b) => order.indexOf(a['id']).compareTo(order.indexOf(b['id'])));
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final id = SupabaseService.currentUser?.id;
      if (id == null) throw Exception('Inicia sesión para guardar tu diseño.');
      final layout = _blocks.map((b) => {'id':b['id'],'span':b['span'],'height':b['height'],'visible':b['visible']}).toList();
      await SupabaseService.kokoro.from('profiles').update({'profile_layout':layout}).eq('id', id);
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Diseño del perfil guardado'))); Navigator.pop(context,true); }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('No se pudo guardar: $e')));
    } finally { if (mounted) setState(() => _saving = false); }
  }

  void _move(int from, int to) { setState(() { final item = _blocks.removeAt(from); _blocks.insert(to.clamp(0,_blocks.length).toInt(),item); }); }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor:Colors.transparent,
    appBar:AppBar(backgroundColor:Colors.transparent,title:const Text('Diseño del perfil',style:TextStyle(color:Colors.white)),actions:[TextButton(onPressed:_saving?null:_save,child:_saving?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Text('Guardar'))]),
    body:_loading?const Center(child:CircularProgressIndicator()):LayoutBuilder(builder:(context,c)=>ListView(padding:const EdgeInsets.all(16),children:[
      Text('Organiza tu perfil',style:TextStyle(color:Colors.white.withOpacity(.65))),const SizedBox(height:14),
      Wrap(spacing:10,runSpacing:10,children:[for(var i=0;i<_blocks.length;i++) if(_blocks[i]['visible']==true)
        DragTarget<int>(onWillAccept:(from)=>from!=null&&from!=i,onAccept:(from)=>_move(from,i),builder:(ctx,candidates,rejects){
          final b=_blocks[i]; final full=b['span']==2; final width=full?c.maxWidth:(c.maxWidth-10)/2;
          return LongPressDraggable<int>(data:i,feedback:Material(color:Colors.transparent,child:SizedBox(width:width,child:_blockCard(b,preview:true))),childWhenDragging:Opacity(opacity:.25,child:SizedBox(width:width,child:_blockCard(b))),child:SizedBox(width:width,child:_blockCard(b)));
        })]),
      const SizedBox(height:24),const Text('Bloques disponibles',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
      for(final b in _blocks) Padding(padding:const EdgeInsets.only(top:8),child:LiquidGlass(borderRadius:BorderRadius.circular(14),child:SwitchListTile(value:b['visible']==true,title:Text(b['label'],style:const TextStyle(color:Colors.white)),activeColor:const Color(0xfffc3c44),onChanged:(v)=>setState(()=>b['visible']=v)))),
      const SizedBox(height:12),Text('Mantén pulsado un bloque para moverlo. Usa los controles para cambiar su ancho y altura.',style:TextStyle(color:Colors.white.withOpacity(.45),fontSize:12)),
    ])),
  );

  Widget _blockCard(Map<String,dynamic> b,{bool preview=false}) => LiquidGlass(borderRadius:BorderRadius.circular(18),child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Icon(b['icon'] as IconData,color:const Color(0xfffc3c44)),const SizedBox(width:8),Expanded(child:Text(b['label'],style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600))),if(!preview)const Icon(Icons.drag_indicator,color:Colors.white38)]),
    SizedBox(height:(b['height'] as double)-58),
    if(!preview) Row(children:[const Text('Ancho',style:TextStyle(color:Colors.white54,fontSize:11)),const Spacer(),IconButton(visualDensity:VisualDensity.compact,onPressed:()=>setState(()=>b['span']=1),icon:Icon(Icons.view_week_outlined,color:b['span']==1?const Color(0xfffc3c44):Colors.white38)),IconButton(visualDensity:VisualDensity.compact,onPressed:()=>setState(()=>b['span']=2),icon:Icon(Icons.view_agenda_outlined,color:b['span']==2?const Color(0xfffc3c44):Colors.white38))]),
    if(!preview) Row(children:[const Text('Altura',style:TextStyle(color:Colors.white54,fontSize:11)),Expanded(child:Slider(min:80,max:260,value:(b['height'] as double).clamp(80,260).toDouble(),activeColor:const Color(0xfffc3c44),onChanged:(v)=>setState(()=>b['height']=v)))]),
    if(!preview) Align(alignment:Alignment.centerRight,child:GestureDetector(behavior:HitTestBehavior.opaque,onPanUpdate:(d)=>setState(()=>b['height']=((b['height'] as double)+d.delta.dy).clamp(80,320)),child:const Padding(padding:EdgeInsets.all(6),child:Icon(Icons.open_in_full_rounded,color:Color(0xfffc3c44),size:18))))
  ])));
}
