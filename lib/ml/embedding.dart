import 'dart:math' as math;
import 'dart:typed_data';

/// Length of a MobileCLIP embedding.
const embeddingLength = 512;

/// A unit-length embedding stored as one signed byte per component.
///
/// This takes a quarter of the space of 32-bit floats. The effect on ranking
/// is measured in docs/MODEL_EVALUATION.md.
class PackedEmbedding {
  const PackedEmbedding(this.bytes, this.scale);

  /// Normalises [values] and packs the result.
  factory PackedEmbedding.pack(List<double> values) {
    var norm = 0.0;
    var peak = 0.0;
    for (final v in values) {
      norm += v * v;
      peak = math.max(peak, v.abs());
    }
    norm = math.sqrt(norm);
    if (!norm.isFinite || norm == 0) {
      throw const FormatException('The model returned an unusable embedding');
    }
    final bytes = Int8List(values.length);
    for (var i = 0; i < values.length; i++) {
      bytes[i] = (values[i] / peak * 127).round();
    }
    return PackedEmbedding(bytes, peak / norm / 127);
  }

  final Int8List bytes;

  /// Multiply a byte by this to recover the component.
  final double scale;

  Float32List unpack() {
    final out = Float32List(bytes.length);
    for (var i = 0; i < out.length; i++) {
      out[i] = bytes[i] * scale;
    }
    return out;
  }
}

/// Scales [vector] to unit length.
Float32List normalized(List<double> vector) {
  var sum = 0.0;
  for (final v in vector) {
    sum += v * v;
  }
  final norm = math.sqrt(sum);
  final out = Float32List(vector.length);
  if (norm == 0) return out;
  for (var i = 0; i < out.length; i++) {
    out[i] = vector[i] / norm;
  }
  return out;
}

/// The unit-length mean of [vectors].
Float32List meanDirection(List<Float32List> vectors) {
  final sum = Float64List(vectors.first.length);
  for (final vector in vectors) {
    for (var i = 0; i < sum.length; i++) {
      sum[i] += vector[i];
    }
  }
  return normalized(sum);
}
