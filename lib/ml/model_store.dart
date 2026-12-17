import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Unpacks the bundled models, because ONNX Runtime loads them from files.
class ModelStore {
  ModelStore._(this.version, this._folder, this._files);

  /// Changes with the model files. Embeddings of different versions cannot be
  /// compared.
  final String version;

  static const _assets = 'assets/model';

  final Directory _folder;
  final Map<String, int> _files;

  static Future<ModelStore> open() async {
    final manifest =
        jsonDecode(await rootBundle.loadString('$_assets/manifest.json'))
            as Map<String, dynamic>;
    final version = manifest['version'] as String;
    final support = await getApplicationSupportDirectory();
    final models = Directory(p.join(support.path, 'models'));
    final folder = Directory(p.join(models.path, version));
    if (!folder.existsSync()) {
      // Left over from an earlier version of the app.
      if (models.existsSync()) models.deleteSync(recursive: true);
      folder.createSync(recursive: true);
    }
    return ModelStore._(version, folder, {
      for (final MapEntry(:key, :value) in (manifest['files'] as Map<String, dynamic>).entries)
        key: (value as Map<String, dynamic>)['bytes'] as int,
    });
  }

  /// The path of [name], unpacking it on first use.
  Future<String> path(String name) async {
    final file = File(p.join(_folder.path, name));
    if (file.existsSync() && file.lengthSync() == _files[name]) return file.path;
    // Write aside and rename, so a crash or a second process cannot leave a
    // half-written model behind.
    final partial = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}');
    try {
      final data = await rootBundle.load('$_assets/$name');
      await partial.writeAsBytes(Uint8List.sublistView(data), flush: true);
      await partial.rename(file.path);
    } finally {
      if (partial.existsSync()) partial.deleteSync();
    }
    return file.path;
  }
}
