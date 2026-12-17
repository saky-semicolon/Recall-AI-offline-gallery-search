import 'dart:convert';
import 'dart:math' as math;

import 'photo_record.dart';

/// Finds the city nearest to a coordinate, from a bundled GeoNames extract.
class PlaceLookup {
  /// [data] has one "latitude, longitude, population, city, region, country"
  /// line per city, separated by tabs.
  PlaceLookup.parse(String data) {
    for (final line in const LineSplitter().convert(data)) {
      final f = line.split('\t');
      if (f.length != 6) continue;
      final city = _City(
        double.parse(f[0]),
        double.parse(f[1]),
        // A big city reaches further than a small neighbour.
        math.pow(math.max(1000, int.parse(f[2])), 0.3).toDouble(),
        Place(city: f[3], region: f[4], country: f[5]),
      );
      _cells
          .putIfAbsent(_cell(city.latitude.floor(), city.longitude.floor()), () => [])
          .add(city);
    }
  }

  static const _maxKilometres = 60.0;
  final _cells = <int, List<_City>>{};

  static int _cell(int latitude, int longitude) =>
      (latitude + 90) * 360 + (longitude + 180) % 360;

  Place? nearest(double latitude, double longitude) {
    // Cameras without a fix write 0,0.
    if (!latitude.isFinite || !longitude.isFinite) return null;
    if (latitude == 0 && longitude == 0) return null;
    if (latitude.abs() > 90 || longitude.abs() > 180) return null;

    final cosLatitude = math.cos(latitude * math.pi / 180);
    // Cells are one degree, which shrinks towards the poles.
    final reach = math.min(8, (_maxKilometres / (111.3 * math.max(cosLatitude, 0.05))).ceil());
    Place? best;
    var bestScore = double.infinity;
    for (var dLat = -1; dLat <= 1; dLat++) {
      for (var dLng = -reach; dLng <= reach; dLng++) {
        final cell = _cells[_cell(latitude.floor() + dLat, longitude.floor() + dLng)];
        for (final city in cell ?? const <_City>[]) {
          final y = (city.latitude - latitude) * 110.6;
          var degrees = (city.longitude - longitude).abs();
          if (degrees > 180) degrees = 360 - degrees;
          final x = degrees * 111.3 * cosLatitude;
          final distance = math.sqrt(x * x + y * y);
          final score = distance / city.pull;
          if (distance <= _maxKilometres && score < bestScore) {
            bestScore = score;
            best = city.place;
          }
        }
      }
    }
    return best;
  }
}

class _City {
  const _City(this.latitude, this.longitude, this.pull, this.place);
  final double latitude;
  final double longitude;
  final double pull;
  final Place place;
}
