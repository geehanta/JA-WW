// Basic unit tests for the form engine (no device needed):
//   flutter test
import 'package:flutter_test/flutter_test.dart';
import 'package:ja_ww/forms/templates.dart';
import 'package:ja_ww/services/location_weather.dart';

void main() {
  test('completion counts only filled, countable fields', () {
    final t = templateFor('feces');
    expect(t.completion({}), 0);
    expect(t.completion({'project_id': 'X', 'species': 'Cattle'}), greaterThan(0));
  });

  test('wind helpers', () {
    expect(WeatherService.kmhToBeaufort(0), 0);
    expect(WeatherService.kmhToBeaufort(25), 4);
    expect(WeatherService.degreesToCompass(45), 'NE');
    expect(WeatherService.degreesToCompass(350), 'N');
  });
}
