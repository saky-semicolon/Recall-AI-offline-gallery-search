import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'clip_tokenizer.dart';
import 'embedding.dart';
import 'model_store.dart';

/// Turns photos into embeddings.
abstract interface class ImageEncoder {
  /// [rgb] is `side * side * 3` bytes. The result is not normalised.
  Future<List<double>> encode(Uint8List rgb);
  Future<void> release();
}

/// Turns descriptions into embeddings in the same space.
abstract interface class TextEncoder {
  /// The result has unit length.
  Future<Float32List> encode(String text);
  Future<void> release();
}

/// An ONNX session that loads on first use.
class _LazySession {
  _LazySession(this._models, this._file, this._threads);

  final Future<ModelStore> _models;
  final String _file;
  final int _threads;
  Future<OrtSession>? _session;

  Future<OrtSession> _load() async {
    final path = await (await _models).path(_file);
    return OnnxRuntime().createSession(
      path,
      options: OrtSessionOptions(
        intraOpNumThreads: _threads,
        interOpNumThreads: 1,
        providers: const [OrtProvider.CPU],
      ),
    );
  }

  Future<List<double>> run(Object data, List<int> shape) async {
    final pending = _session ??= _load();
    final OrtSession session;
    try {
      session = await pending;
    } catch (_) {
      _session = null; // Allow another attempt.
      rethrow;
    }
    final input = await OrtValue.fromList(data, shape);
    try {
      final outputs = await session.run({session.inputNames.single: input});
      final output = outputs[session.outputNames.single]!;
      try {
        final values = await output.asFlattenedList();
        return [for (final v in values) (v as num).toDouble()];
      } finally {
        await output.dispose();
      }
    } finally {
      await input.dispose();
    }
  }

  Future<void> close() async {
    final session = _session;
    _session = null;
    if (session != null) await (await session).close();
  }
}

class ClipImageEncoder implements ImageEncoder {
  ClipImageEncoder(Future<ModelStore> models)
    // Half the cores: indexing should not make the phone stutter.
    : _session = _LazySession(
        models,
        'vision.onnx',
        math.max(1, math.min(4, Platform.numberOfProcessors ~/ 2)),
      );

  final _LazySession _session;

  @override
  Future<List<double>> encode(Uint8List rgb) {
    final pixels = rgb.length ~/ 3;
    final side = math.sqrt(pixels).round();
    final planes = Float32List(rgb.length);
    for (var i = 0, o = 0; i < pixels; i++) {
      planes[i] = rgb[o++] / 255;
      planes[i + pixels] = rgb[o++] / 255;
      planes[i + 2 * pixels] = rgb[o++] / 255;
    }
    return _session.run(planes, [1, 3, side, side]);
  }

  @override
  Future<void> release() => _session.close();
}

class ClipTextEncoder implements TextEncoder {
  ClipTextEncoder(Future<ModelStore> models)
    : _session = _LazySession(
        models,
        'text.onnx',
        math.max(1, math.min(4, Platform.numberOfProcessors ~/ 2)),
      );

  final _LazySession _session;
  late final Future<ClipTokenizer> _tokenizer = rootBundle
      .loadString('assets/model/merges.txt', cache: false)
      .then(ClipTokenizer.new);

  @override
  Future<Float32List> encode(String text) async {
    final tokens = (await _tokenizer).encode(text);
    return normalized(await _session.run(tokens, [1, tokens.length]));
  }

  @override
  Future<void> release() => _session.close();
}
