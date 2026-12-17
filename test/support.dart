import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:recall_ai/data/index_database.dart';
import 'package:recall_ai/data/photo_record.dart';
import 'package:recall_ai/ml/embedding.dart';
import 'package:recall_ai/search/search_query.dart';

const testKey = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';

/// An index file in its own folder.
class TestIndex {
  TestIndex() {
    database = IndexDatabase.open(path, testKey);
  }

  final folder = Directory.systemTemp.createTempSync('recall_test');
  late final path = '${folder.path}/index.db';
  late IndexDatabase database;

  void dispose() {
    database.close();
    folder.deleteSync(recursive: true);
  }
}

/// A unit vector along [axis], leaning a little towards [lean].
Float32List direction(int axis, {double lean = 0, int towards = 511}) {
  final v = List<double>.filled(embeddingLength, 0);
  v[axis] = sqrt(1 - lean * lean);
  if (lean != 0) v[towards] = lean;
  return Float32List.fromList(v);
}

PhotoRecord photo(
  String id, {
  int modifiedAt = 1,
  DateTime? takenAt,
  PhotoKind kind = PhotoKind.photo,
  String text = '',
  List<double>? embedding,
  Place? place,
}) => PhotoRecord(
  assetId: id,
  modifiedAt: modifiedAt,
  takenAt: takenAt ?? DateTime(2026),
  width: 100,
  height: 100,
  name: '$id.jpg',
  album: 'Camera',
  kind: kind,
  text: text,
  embedding: PackedEmbedding.pack(embedding ?? direction(0)),
  place: place,
);
