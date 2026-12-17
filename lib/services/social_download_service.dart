import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SocialDownloadService {
  SocialDownloadService._();
  static final instance = SocialDownloadService._();

  Future<File> downloadStorageObject(String path, {String? fileName}) async {
    if (path.startsWith('http')) {
      throw ArgumentError('Los enlaces externos no se descargan como objetos privados de Nali.');
    }
    final bytes = await Supabase.instance.client.storage.from('social-media').download(path);
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory('${docs.path}/Nali/Received');
    await directory.create(recursive: true);
    final safeName = (fileName ?? path.split('/').last).replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File('${directory.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> openDownloadedFile(File file) async {
    if (!await file.exists()) throw StateError('El archivo descargado ya no existe.');
    await Share.shareXFiles([XFile(file.path)], text: 'Compartido desde Nali');
  }
}
