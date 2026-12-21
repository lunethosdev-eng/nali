import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

class ChatWeather {
  final String city;
  final double temperature;
  final double feelsLike;
  final int humidity;
  final double windKmh;
  final int weatherCode;

  const ChatWeather({
    required this.city,
    required this.temperature,
    required this.feelsLike,
    required this.humidity,
    required this.windKmh,
    required this.weatherCode,
  });

  String get condition {
    if (weatherCode == 0) return 'Despejado';
    if ([1, 2].contains(weatherCode)) return 'Parcialmente nublado';
    if (weatherCode == 3) return 'Nublado';
    if ([45, 48].contains(weatherCode)) return 'Niebla';
    if ([51, 53, 55, 56, 57].contains(weatherCode)) return 'Llovizna';
    if ([61, 63, 65, 66, 67, 80, 81, 82].contains(weatherCode)) return 'Lluvia';
    if ([71, 73, 75, 77, 85, 86].contains(weatherCode)) return 'Nieve';
    if ([95, 96, 99].contains(weatherCode)) return 'Tormenta';
    return 'Condiciones variables';
  }

  String get icon {
    if (weatherCode == 0) return 'sun';
    if ([1, 2, 3].contains(weatherCode)) return 'cloud-sun';
    if ([45, 48].contains(weatherCode)) return 'cloud-fog';
    if ([51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82].contains(weatherCode)) return 'cloud-rain';
    if ([71, 73, 75, 77, 85, 86].contains(weatherCode)) return 'snowflake';
    if ([95, 96, 99].contains(weatherCode)) return 'cloud-lightning';
    return 'cloud';
  }
}

/// Uses Open-Meteo's public forecast/geocoding endpoints. Location permission
/// is requested only after the user explicitly opens the weather panel.
class ChatWeatherService {
  static Future<ChatWeather> currentLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) throw const ChatWeatherException('Activa la ubicación del dispositivo o selecciona una ciudad.');

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw const ChatWeatherException('Permiso de ubicación no disponible. Puedes elegir una ciudad manualmente.');
    }

    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 12)),
    );
    var city = 'Tu ubicación';
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': position.latitude.toString(),
        'lon': position.longitude.toString(),
        'format': 'jsonv2',
        'zoom': '10',
      });
      final response = await http.get(uri, headers: {'User-Agent': 'NaliApp/1.0'}).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final address = (jsonDecode(response.body)['address'] as Map?) ?? const {};
        city = (address['city'] ?? address['town'] ?? address['village'] ?? address['municipality'] ?? address['county'] ?? city).toString();
      }
    } catch (_) {}
    return _forecast(position.latitude, position.longitude, city);
  }

  static Future<ChatWeather> forCity(String query) async {
    final q = query.trim();
    if (q.isEmpty) throw const ChatWeatherException('Escribe una ciudad.');
    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {'name': q, 'count': '1', 'language': 'es', 'format': 'json'});
    final response = await http.get(uri).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) throw const ChatWeatherException('No se pudo buscar esa ciudad.');
    final results = (jsonDecode(response.body)['results'] as List?) ?? const [];
    if (results.isEmpty) throw const ChatWeatherException('No encontramos esa ciudad.');
    final place = Map<String, dynamic>.from(results.first as Map);
    final city = [place['name'], place['admin1'], place['country']].where((v) => v != null && v.toString().isNotEmpty).join(', ');
    return _forecast((place['latitude'] as num).toDouble(), (place['longitude'] as num).toDouble(), city);
  }

  static Future<ChatWeather> _forecast(double latitude, double longitude, String city) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': latitude.toString(),
      'longitude': longitude.toString(),
      'current': 'temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m',
      'timezone': 'auto',
    });
    final response = await http.get(uri).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) throw const ChatWeatherException('No se pudo consultar el clima.');
    final current = Map<String, dynamic>.from(jsonDecode(response.body)['current'] as Map);
    return ChatWeather(
      city: city,
      temperature: (current['temperature_2m'] as num).toDouble(),
      feelsLike: (current['apparent_temperature'] as num).toDouble(),
      humidity: (current['relative_humidity_2m'] as num).round(),
      windKmh: (current['wind_speed_10m'] as num).toDouble(),
      weatherCode: (current['weather_code'] as num).round(),
    );
  }
}

class ChatWeatherException implements Exception {
  final String message;
  const ChatWeatherException(this.message);
  @override
  String toString() => message;
}
