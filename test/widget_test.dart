import 'package:flutter_test/flutter_test.dart';
import 'package:presensi_pintar/attendance_validator.dart';

void main() {
  group('AttendanceValidator Unit Tests', () {
    test('Haversine formula calculates correct distance between coordinates', () {
      // Titik A: Monas Jakarta (-6.1754, 106.8272)
      // Titik B: Bundaran HI (-6.1950, 106.8230)
      // Jarak estimasi: ~2.2 km (2200 m)
      final distance = AttendanceValidator.calculateHaversineDistance(
        startLatitude: -6.1754,
        startLongitude: 106.8272,
        endLatitude: -6.1950,
        endLongitude: 106.8230,
      );

      expect(distance, greaterThan(2100));
      expect(distance, lessThan(2300));
    });

    test('Haversine distance is 0 for identical coordinates', () {
      final distance = AttendanceValidator.calculateHaversineDistance(
        startLatitude: -7.5592,
        startLongitude: 110.8565,
        endLatitude: -7.5592,
        endLongitude: 110.8565,
      );

      expect(distance, closeTo(0, 0.001));
    });

    test('Dual-Band BSSID match compares first 15 characters', () {
      // Prefix 15 karakter sama, oktet terakhir beda (:01 vs :02)
      const bssid24G = 'AA:BB:CC:DD:EE:01';
      const bssid5G = 'AA:BB:CC:DD:EE:02';

      expect(
        AttendanceValidator.matchDualBandBssid(bssid24G, bssid5G),
        isTrue,
      );

      // BSSID yang berbeda di 15 karakter pertama
      const bssidOther = 'AA:BB:CC:DD:FF:01';
      expect(
        AttendanceValidator.matchDualBandBssid(bssid24G, bssidOther),
        isFalse,
      );
    });
  });
}
