// ---------------------------------------------------------------------------
// location_weather.dart
//
// Automatic context captured for every record:
//   • GPS position (geolocator)
//   • Current weather at that position (Open-Meteo: free, no API key)
//
// Both are best-effort: if GPS or network is unavailable the form still
// works and the collector can type the values in by hand.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// A GPS fix.
class GeoFix {
  const GeoFix(this.lat, this.lon, this.accuracy, this.time);
  final double lat;
  final double lon;

  /// Horizontal accuracy in metres.
  final double accuracy;
  final DateTime time;
}

class LocationService {
  /// Returns the current position, or null if location is off/denied.
  static Future<GeoFix?> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      return null;
    }

    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      return GeoFix(p.latitude, p.longitude, p.accuracy, DateTime.now());
    } catch (_) {
      // Timed out under tree cover etc. – fall back to the last known fix.
      final p = await Geolocator.getLastKnownPosition();
      if (p == null) return null;
      return GeoFix(p.latitude, p.longitude, p.accuracy, DateTime.now());
    }
  }
}

/// Weather values written into the form.
class WeatherSnapshot {
  const WeatherSnapshot({
    required this.airTemp,
    required this.humidity,
    required this.windBeaufort,
    required this.windDirection,
    required this.condition,
    required this.rain24h,
  });

  final double airTemp; // °C
  final double humidity; // %
  final int windBeaufort; // 0–12
  final String windDirection; // N, NE, ...
  final String condition; // Sunny, Rain, ...
  final double rain24h; // mm in the last 24 hours
}

class WeatherService {
  /// Fetches current conditions for a position. Returns null when offline.
  static Future<WeatherSnapshot?> fetch(double lat, double lon) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': lat.toStringAsFixed(4),
      'longitude': lon.toStringAsFixed(4),
      'current': 'temperature_2m,relative_humidity_2m,weather_code,'
          'wind_speed_10m,wind_direction_10m',
      'hourly': 'precipitation',
      'past_hours': '24',
      'forecast_hours': '1',
      'timezone': 'auto',
    });
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final cur = j['current'] as Map<String, dynamic>;
      final rain = ((j['hourly']?['precipitation'] as List?) ?? const [])
          .whereType<num>()
          .fold<double>(0, (a, b) => a + b);

      return WeatherSnapshot(
        airTemp: (cur['temperature_2m'] as num).toDouble(),
        humidity: (cur['relative_humidity_2m'] as num).toDouble(),
        windBeaufort: kmhToBeaufort((cur['wind_speed_10m'] as num).toDouble()),
        windDirection:
            degreesToCompass((cur['wind_direction_10m'] as num).toDouble()),
        condition: wmoToCondition((cur['weather_code'] as num).toInt()),
        rain24h: double.parse(rain.toStringAsFixed(1)),
      );
    } catch (_) {
      return null;
    }
  }

  /// Wind speed (km/h) to the Beaufort scale 0–12.
  static int kmhToBeaufort(double kmh) {
    const limits = [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103, 118];
    return limits.where((l) => kmh >= l).length;
  }

  /// Degrees to one of 8 compass points.
  static String degreesToCompass(double deg) {
    const points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return points[((deg + 22.5) ~/ 45) % 8];
  }

  /// WMO weather code to a plain-language condition.
  static String wmoToCondition(int code) {
    if (code == 0) return 'Sunny';
    if (code <= 2) return 'Partly cloudy';
    if (code == 3) return 'Cloudy';
    if (code == 45 || code == 48) return 'Fog';
    if (code >= 51 && code <= 57) return 'Drizzle';
    if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return 'Rain';
    if (code >= 95) return 'Thunderstorm';
    return 'Cloudy';
  }
}
