import 'dart:math' as math;
import 'package:geolocator/geolocator.dart';
import 'package:wifi_scan/wifi_scan.dart';

/// Konfigurasi Target Ruang Kelas untuk Validasi Presensi
class AttendanceTarget {
  final double latitude;
  final double longitude;
  final double maxRadiusMeters;
  final String targetBssid;
  final int minRssiThreshold; // Default -75 dBm

  const AttendanceTarget({
    this.latitude = -7.5592, // Koordinat dummy ruang kelas (misal UNS / Surakarta)
    this.longitude = 110.8565,
    this.maxRadiusMeters = 50.0, // Radius maksimal 50 meter (toleransi indoor GPS drift)
    this.targetBssid = 'AA:BB:CC:DD:EE:01', // Target dummy BSSID router kelas
    this.minRssiThreshold = -75, // Syarat RSSI >= -75 dBm
  });

  AttendanceTarget copyWith({
    double? latitude,
    double? longitude,
    double? maxRadiusMeters,
    String? targetBssid,
    int? minRssiThreshold,
  }) {
    return AttendanceTarget(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      maxRadiusMeters: maxRadiusMeters ?? this.maxRadiusMeters,
      targetBssid: targetBssid ?? this.targetBssid,
      minRssiThreshold: minRssiThreshold ?? this.minRssiThreshold,
    );
  }
}

/// Hasil evaluasi validasi presensi
class AttendanceValidationResult {
  final Position? position;
  final double? distanceMeters;
  final bool isWithinGeofence;
  final bool isMockGpsDetected;
  final WiFiAccessPoint? matchedAccessPoint;
  final bool isBssidMatched;
  final bool isRssiAcceptable;
  final List<String> errorMessages;

  const AttendanceValidationResult({
    required this.position,
    required this.distanceMeters,
    required this.isWithinGeofence,
    required this.isMockGpsDetected,
    required this.matchedAccessPoint,
    required this.isBssidMatched,
    required this.isRssiAcceptable,
    required this.errorMessages,
  });

  /// Presensi hanya diizinkan jika SEMUA syarat terpenuhi:
  /// 1. Lokasi bukan Mock (Anti-Fake GPS lolos)
  /// 2. Berada di dalam radius geofence (Haversine <= maxRadius)
  /// 3. BSSID Wi-Fi cocok dengan toleransi Dual-Band
  /// 4. Sinyal RSSI memenuhi ambang batas minimal (>= -75 dBm)
  bool get canAttend =>
      position != null &&
      !isMockGpsDetected &&
      isWithinGeofence &&
      isBssidMatched &&
      isRssiAcceptable;
}

class AttendanceValidator {
  /// Menghitung jarak lingkaran besar (great-circle distance) antara dua titik koordinat
  /// menggunakan Formula Haversine manual dalam satuan meter.
  ///
  /// Rumus Haversine:
  ///   a = sin²(Δφ/2) + cos(φ1) * cos(φ2) * sin²(Δλ/2)
  ///   c = 2 * atan2(√a, √(1−a))
  ///   d = R * c
  /// di mana:
  ///   φ = latitude (radian)
  ///   λ = longitude (radian)
  ///   R = jari-jari bumi (~6,371,000 meter)
  static double calculateHaversineDistance({
    required double startLatitude,
    required double startLongitude,
    required double endLatitude,
    required double endLongitude,
  }) {
    const double earthRadiusMeters = 6371000.0;

    final double dLat = _degreesToRadians(endLatitude - startLatitude);
    final double dLon = _degreesToRadians(endLongitude - startLongitude);

    final double lat1Rad = _degreesToRadians(startLatitude);
    final double lat2Rad = _degreesToRadians(endLatitude);

    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1Rad) *
            math.cos(lat2Rad) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);

    final double c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));

    return earthRadiusMeters * c;
  }

  static double _degreesToRadians(double degrees) {
    return degrees * (math.pi / 180.0);
  }

  /// Memeriksa kesesuaian BSSID dengan toleransi Dual-Band (2.4 GHz & 5 GHz).
  ///
  /// Router dual-band umumnya menggunakan prefix MAC address yang sama untuk
  /// 5 oktet pertama (15 karakter: 'XX:XX:XX:XX:XX') dan hanya membedakan
  /// 1 oktet terakhir (misal: :01 untuk 2.4 GHz, :02 untuk 5 GHz).
  /// Fungsi ini membandingkan 15 karakter pertama tanpa mempedulikan huruf besar/kecil.
  static bool matchDualBandBssid(String scannedBssid, String targetBssid) {
    final cleanScanned = scannedBssid.trim().toUpperCase();
    final cleanTarget = targetBssid.trim().toUpperCase();

    if (cleanScanned.isEmpty || cleanTarget.isEmpty) return false;

    // Jika panjang minimal 15 karakter (5 oktet pertama termasuk titik dua)
    if (cleanScanned.length >= 15 && cleanTarget.length >= 15) {
      return cleanScanned.substring(0, 15) == cleanTarget.substring(0, 15);
    }

    // Fallback jika format non-standar: perbandingan langsung
    return cleanScanned == cleanTarget;
  }

  /// Memvalidasi seluruh parameter presensi:
  /// 1. Anti-Fake GPS: `position.isMocked`
  /// 2. Geofencing: Haversine distance <= `target.maxRadiusMeters`
  /// 3. Wi-Fi BSSID: Mencari AP yang cocok dengan toleransi Dual-Band
  /// 4. RSSI: `matchedAp.level >= target.minRssiThreshold`
  static AttendanceValidationResult validate({
    required AttendanceTarget target,
    required Position? position,
    required List<WiFiAccessPoint> accessPoints,
  }) {
    final List<String> errors = [];

    // 1. Evaluasi GPS & Anti-Fake GPS
    bool isMock = false;
    double? distance;
    bool isWithinGeofence = false;

    if (position == null) {
      errors.add('Sinyal GPS belum didapatkan. Pastikan GPS aktif.');
    } else {
      isMock = position.isMocked;
      if (isMock) {
        errors.add(
            'Anti-Fake GPS: Terdeteksi penggunaan Mock Location (Fake GPS)!');
      }

      distance = calculateHaversineDistance(
        startLatitude: position.latitude,
        startLongitude: position.longitude,
        endLatitude: target.latitude,
        endLongitude: target.longitude,
      );

      isWithinGeofence = distance <= target.maxRadiusMeters;
      if (!isWithinGeofence) {
        errors.add(
          'Geofencing: Di luar radius kelas (${distance.toStringAsFixed(1)}m > ${target.maxRadiusMeters.toStringAsFixed(0)}m).',
        );
      }
    }

    // 2. Evaluasi Wi-Fi BSSID & RSSI
    WiFiAccessPoint? matchedAp;
    bool isBssidMatched = false;
    bool isRssiAcceptable = false;

    for (final ap in accessPoints) {
      if (matchDualBandBssid(ap.bssid, target.targetBssid)) {
        // Ambil sinyal terkuat jika ditemukan beberapa band yang cocok
        if (matchedAp == null || ap.level > matchedAp.level) {
          matchedAp = ap;
        }
      }
    }

    if (matchedAp != null) {
      isBssidMatched = true;
      isRssiAcceptable = matchedAp.level >= target.minRssiThreshold;
      if (!isRssiAcceptable) {
        errors.add(
          'Wi-Fi RSSI lemah: Terdeteksi ${matchedAp.level} dBm (Minimal ${target.minRssiThreshold} dBm). '
          'Anda mungkin berada di luar ruangan.',
        );
      }
    } else {
      errors.add(
        'BSSID Kelas (${target.targetBssid}) tidak terdeteksi di sekitar perangkat.',
      );
    }

    return AttendanceValidationResult(
      position: position,
      distanceMeters: distance,
      isWithinGeofence: isWithinGeofence,
      isMockGpsDetected: isMock,
      matchedAccessPoint: matchedAp,
      isBssidMatched: isBssidMatched,
      isRssiAcceptable: isRssiAcceptable,
      errorMessages: errors,
    );
  }
}
