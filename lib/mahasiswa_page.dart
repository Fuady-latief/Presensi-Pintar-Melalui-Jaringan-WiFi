import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wifi_scan/wifi_scan.dart';

import 'attendance_validator.dart';

class MahasiswaPage extends StatefulWidget {
  final String nama;
  final String nim;

  const MahasiswaPage({
    super.key,
    required this.nama,
    required this.nim,
  });

  @override
  State<MahasiswaPage> createState() => _MahasiswaPageState();
}

class _MahasiswaPageState extends State<MahasiswaPage> {
  // 1. Simpan Stream Firestore di variabel state initState() tanpa limit(1)
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _activeSessionsStream;

  String? _selectedSessionId;
  bool _isLoading = false;
  String _loadingMessage = '';
  Position? _currentPosition;
  List<WiFiAccessPoint> _accessPoints = [];
  AttendanceValidationResult? _validationResult;
  DateTime? _lastScanTime;

  bool _isAlreadyAttended = false;
  Map<String, dynamic>? _attendanceData;
  String? _checkedSessionId;

  // Countdown timer untuk batas waktu sesi (Auto-Close)
  Timer? _countdownTimer;
  Duration _remainingTime = Duration.zero;
  bool _isTimeExpired = false;

  StreamSubscription<List<WiFiAccessPoint>>? _wifiSubscription;

  @override
  void initState() {
    super.initState();
    // Query seluruh sesi aktif tanpa limit(1) agar mendukung multi-sesi
    _activeSessionsStream = FirebaseFirestore.instance
        .collection('sessions')
        .where('isActive', isEqualTo: true)
        .snapshots();

    _initWifiListener();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _wifiSubscription?.cancel();
    super.dispose();
  }

  Future<void> _initWifiListener() async {
    final canListen = await WiFiScan.instance.canGetScannedResults();
    if (canListen == CanGetScannedResults.yes) {
      _wifiSubscription =
          WiFiScan.instance.onScannedResultsAvailable.listen((results) {
        if (!mounted || _isAlreadyAttended) return;
        final sortedList = List<WiFiAccessPoint>.from(results)
          ..sort((a, b) => b.level.compareTo(a.level));
        setState(() {
          _accessPoints = sortedList;
        });
      });
    }
  }

  /// Menghitung mundur sisa waktu presensi sesuai expiresAt dari Firestore
  void _setupCountdown(Timestamp? expiresAt, String sessionId) {
    _countdownTimer?.cancel();

    if (expiresAt == null) {
      _remainingTime = Duration.zero;
      _isTimeExpired = false;
      return;
    }

    _updateRemainingTime(expiresAt, sessionId);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateRemainingTime(expiresAt, sessionId);
    });
  }

  void _updateRemainingTime(Timestamp expiresAt, String sessionId) {
    final now = DateTime.now();
    final expireDate = expiresAt.toDate();
    final diff = expireDate.difference(now);

    if (diff <= Duration.zero) {
      _countdownTimer?.cancel();
      if (mounted) {
        setState(() {
          _remainingTime = Duration.zero;
          _isTimeExpired = true;
        });
      }
      // Otomatis update status sesi menjadi closed di Firestore
      _autoCloseExpiredSession(sessionId);
    } else {
      if (mounted) {
        setState(() {
          _remainingTime = diff;
          _isTimeExpired = false;
        });
      }
    }
  }

  Future<void> _autoCloseExpiredSession(String sessionId) async {
    try {
      await FirebaseFirestore.instance
          .collection('sessions')
          .doc(sessionId)
          .update({
        'isActive': false,
        'status': 'closed',
        'closedAt': FieldValue.serverTimestamp(),
        'closedReason': 'Batas waktu presensi berakhir otomatis',
      });
    } catch (_) {}
  }

  Future<bool> _requestAllPermissions() async {
    var locStatus = await Permission.locationWhenInUse.status;
    if (!locStatus.isGranted) {
      locStatus = await Permission.locationWhenInUse.request();
      if (!locStatus.isGranted) {
        _showToast('Izin lokasi diperlukan untuk verifikasi presensi.');
        return false;
      }
    }

    if (await Permission.nearbyWifiDevices.status.isDenied) {
      await Permission.nearbyWifiDevices.request();
    }

    final isGpsEnabled = await Geolocator.isLocationServiceEnabled();
    if (!isGpsEnabled) {
      if (mounted) _showGpsDialog();
      return false;
    }

    return true;
  }

  void _showGpsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.location_off, color: Colors.red, size: 48),
        title: const Text('GPS Tidak Aktif'),
        content: const Text(
          'Layanan GPS belum aktif. Silakan aktifkan GPS untuk verifikasi kehadiran kelas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await Geolocator.openLocationSettings();
            },
            child: const Text('Buka Pengaturan'),
          ),
        ],
      ),
    );
  }

  /// Pindai sensor GPS & Wi-Fi BSSID dengan target sesi aktif dari Firestore
  Future<void> _scanGpsAndWifi(AttendanceTarget target) async {
    if (_isLoading || _isAlreadyAttended || _isTimeExpired) return;

    final hasPerm = await _requestAllPermissions();
    if (!hasPerm) return;

    setState(() {
      _isLoading = true;
      _loadingMessage = 'Mengunci sinyal GPS smartphone...';
    });

    try {
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } catch (e) {
        position = await Geolocator.getLastKnownPosition();
      }

      setState(() {
        _currentPosition = position;
        _loadingMessage = 'Memindai Wi-Fi Access Point sekitar...';
      });

      List<WiFiAccessPoint> scannedAps = [];
      final canStart = await WiFiScan.instance.canStartScan(askPermissions: true);
      if (canStart == CanStartScan.yes) {
        await WiFiScan.instance.startScan();
        await Future.delayed(const Duration(milliseconds: 1500));
      }

      final canGet =
          await WiFiScan.instance.canGetScannedResults(askPermissions: true);
      if (canGet == CanGetScannedResults.yes) {
        final results = await WiFiScan.instance.getScannedResults();
        scannedAps = List<WiFiAccessPoint>.from(results)
          ..sort((a, b) => b.level.compareTo(a.level));
      }

      if (!mounted) return;

      setState(() {
        _accessPoints = scannedAps;
        _lastScanTime = DateTime.now();
        _validationResult = AttendanceValidator.validate(
          target: target,
          position: _currentPosition,
          accessPoints: _accessPoints,
        );
      });

      _showToast(
        'Pemindaian selesai: ${_accessPoints.length} Wi-Fi AP terdeteksi.',
      );
    } catch (e) {
      _showToast('Gagal memindai: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadingMessage = '';
        });
      }
    }
  }

  /// Memeriksa status kehadiran sebelumnya secara terisolasi (hanya 1x per sesi ID)
  void _verifyAttendanceOnce(String sessionId) {
    if (_checkedSessionId == sessionId) return;
    _checkedSessionId = sessionId;

    setState(() {
      _isAlreadyAttended = false;
      _attendanceData = null;
      _validationResult = null;
    });

    FirebaseFirestore.instance
        .collection('sessions')
        .doc(sessionId)
        .collection('attendances')
        .where('nim', isEqualTo: widget.nim)
        .limit(1)
        .get()
        .then((docSnap) {
      if (docSnap.docs.isNotEmpty && mounted) {
        setState(() {
          _isAlreadyAttended = true;
          _attendanceData = docSnap.docs.first.data();
        });
      }
    }).catchError((_) {});
  }

  /// Eksekusi Presensi dengan Device Binding (Anti-Titip Absen)
  Future<void> _submitAttendance(
      String sessionId, AttendanceTarget target) async {
    if (_validationResult == null ||
        !_validationResult!.canAttend ||
        _isAlreadyAttended ||
        _isTimeExpired) {
      return;
    }

    setState(() {
      _isLoading = true;
      _loadingMessage = 'Memverifikasi Device Binding & Anti-Titip Absen...';
    });

    try {
      final deviceInfo = DeviceInfoPlugin();
      String deviceId = 'generic-device-id';
      String deviceModel = 'Smartphone';

      try {
        final androidInfo = await deviceInfo.androidInfo;
        deviceId = androidInfo.id;
        deviceModel = '${androidInfo.brand} ${androidInfo.model}';
      } catch (_) {
        deviceId = 'device-${widget.nim}';
      }

      final sessionRef =
          FirebaseFirestore.instance.collection('sessions').doc(sessionId);

      // Cek Device Binding: Apakah device ini sudah digunakan di sesi ini?
      final deviceCheckSnap = await sessionRef
          .collection('attendances')
          .where('deviceId', isEqualTo: deviceId)
          .limit(1)
          .get();

      if (deviceCheckSnap.docs.isNotEmpty) {
        final existingRecord = deviceCheckSnap.docs.first.data();
        final usedNim = existingRecord['nim'] ?? '-';
        final usedNama = existingRecord['nama'] ?? '-';

        if (usedNim != widget.nim) {
          if (mounted) {
            setState(() {
              _isLoading = false;
              _loadingMessage = '';
            });
            _showAntiTitipAbsenAlert(deviceModel, usedNim, usedNama);
          }
          return;
        } else {
          if (mounted) {
            setState(() {
              _isAlreadyAttended = true;
              _attendanceData = existingRecord;
              _isLoading = false;
              _loadingMessage = '';
            });
            _showToast('Anda sudah melakukan presensi pada sesi ini.');
          }
          return;
        }
      }

      // Cek apakah NIM ini sudah absen dari HP lain
      final nimCheckSnap = await sessionRef
          .collection('attendances')
          .where('nim', isEqualTo: widget.nim)
          .limit(1)
          .get();

      if (nimCheckSnap.docs.isNotEmpty) {
        if (mounted) {
          setState(() {
            _isAlreadyAttended = true;
            _attendanceData = nimCheckSnap.docs.first.data();
            _isLoading = false;
            _loadingMessage = '';
          });
          _showToast('NIM ${widget.nim} sudah tercatat hadir pada sesi ini.');
        }
        return;
      }

      // Lulus validasi: simpan ke Firestore
      final newAttendance = {
        'nama': widget.nama,
        'nim': widget.nim,
        'deviceId': deviceId,
        'deviceModel': deviceModel,
        'timestamp': FieldValue.serverTimestamp(),
        'jarakMeter': _validationResult!.distanceMeters,
        'bssidTerdeteksi': _validationResult!.matchedAccessPoint?.bssid,
        'rssi': _validationResult!.matchedAccessPoint?.level,
        'isMock': _validationResult!.isMockGpsDetected,
      };

      await sessionRef.collection('attendances').add(newAttendance);

      if (mounted) {
        setState(() {
          _isAlreadyAttended = true;
          // Simpan Timestamp.now() ke state lokal untuk tampilan instan tanpa type cast error
          _attendanceData = {
            ...newAttendance,
            'timestamp': Timestamp.now(),
          };
          _isLoading = false;
          _loadingMessage = '';
        });
        _showSuccessDialog(target);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadingMessage = '';
        });
        _showToast('Gagal memproses presensi: $e');
      }
    }
  }

  void _showAntiTitipAbsenAlert(
      String deviceModel, String usedNim, String usedNama) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.gavel, color: Colors.red, size: 56),
        title: const Text(
          'PRESENSI DITOLAK!\nDevice Binding (Anti-Titip Absen)',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: Colors.red,
            fontSize: 16,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Text(
                'Perangkat ini ($deviceModel) telah tercatat digunakan untuk presensi oleh:\n\n'
                '• Nama: $usedNama\n'
                '• NIM: $usedNim\n\n'
                'Sistem melarang penggunaan 1 perangkat fisik untuk lebih dari 1 mahasiswa.',
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.red.shade900,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Mengerti'),
          ),
        ],
      ),
    );
  }

  void _showSuccessDialog(AttendanceTarget target) {
    final now = DateTime.now();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.verified, color: Colors.green, size: 56),
        title: const Text(
          'Presensi Berhasil Diverifikasi!',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Seluruh parameter keamanan anti-cheat telah terverifikasi dan tersimpan ke cloud Firestore:',
              style: TextStyle(fontSize: 12.5),
            ),
            const Divider(height: 20),
            _buildDetailRow('Nama', widget.nama),
            _buildDetailRow('NIM', widget.nim),
            _buildDetailRow('Waktu', '${DateFormat('HH:mm:ss').format(now)} WIB'),
            _buildDetailRow(
              'Anti-Fake GPS',
              'Valid (Hardware GPS Asli)',
              color: Colors.green.shade800,
            ),
            _buildDetailRow(
              'Jarak Haversine',
              '${_validationResult?.distanceMeters?.toStringAsFixed(1) ?? "0"} m (≤ ${target.maxRadiusMeters.toStringAsFixed(0)}m)',
              color: Colors.green.shade800,
            ),
            _buildDetailRow(
              'Wi-Fi BSSID',
              _validationResult?.matchedAccessPoint?.bssid ?? '-',
            ),
            _buildDetailRow(
              'Sinyal RSSI',
              '${_validationResult?.matchedAccessPoint?.level ?? "-"} dBm (≥ ${target.minRssiThreshold} dBm)',
              color: Colors.green.shade800,
            ),
            _buildDetailRow(
              'Device Binding',
              'Terkunci pada ID Smartphone ini',
              color: Colors.blue.shade800,
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const Text(': ', style: TextStyle(fontWeight: FontWeight.bold)),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: color ?? Colors.black87,
                fontWeight: color != null ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _copyToClipboard(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showToast('$label berhasil disalin ke Clipboard: $text');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Portal Presensi Mahasiswa',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              '${widget.nama} (${widget.nim})',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF0D47A1),
        foregroundColor: Colors.white,
      ),
      // Stream seluruh sesi aktif (multi-sesi)
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _activeSessionsStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final activeDocs = snapshot.data?.docs ?? [];
          if (activeDocs.isEmpty) {
            return _buildNoActiveSessionView();
          }

          // Sinkronisasi sesi yang dipilih:
          // Jika selectedSessionId belum diset atau sesi yang dipilih sudah ditutup,
          // pilih sesi aktif pertama sebagai default.
          QueryDocumentSnapshot<Map<String, dynamic>> selectedDoc =
              activeDocs.first;
          if (_selectedSessionId != null) {
            final matching =
                activeDocs.where((d) => d.id == _selectedSessionId);
            if (matching.isNotEmpty) {
              selectedDoc = matching.first;
            } else {
              _selectedSessionId = activeDocs.first.id;
            }
          } else {
            _selectedSessionId = activeDocs.first.id;
          }

          final sessionData = selectedDoc.data();
          final rawExpiresAt = sessionData['expiresAt'];
          final expiresAt = rawExpiresAt is Timestamp ? rawExpiresAt : null;

          final target = AttendanceTarget(
            latitude: (sessionData['latitude'] as num).toDouble(),
            longitude: (sessionData['longitude'] as num).toDouble(),
            maxRadiusMeters:
                (sessionData['radiusMeters'] as num?)?.toDouble() ?? 50.0,
            targetBssid: sessionData['targetBssid'] ?? '',
            minRssiThreshold:
                (sessionData['minRssiThreshold'] as num?)?.toInt() ?? -75,
          );

          // Setup countdown timer & verifikasi kehadiran via post-frame callback
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _setupCountdown(expiresAt, selectedDoc.id);
            _verifyAttendanceOnce(selectedDoc.id);
          });

          return _buildActivePresensiView(
            activeDocs: activeDocs,
            selectedDoc: selectedDoc,
            sessionData: sessionData,
            target: target,
          );
        },
      ),
    );
  }

  Widget _buildNoActiveSessionView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_busy, size: 72, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            const Text(
              'Belum Ada Sesi Presensi Aktif',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Dosen pengampu belum membuka sesi presensi kelas.\nHalaman ini akan otomatis diperbarui saat sesi dibuka.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.blue.shade700,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Mendengarkan siaran sesi kelas...',
                  style: TextStyle(fontSize: 12, color: Colors.blue.shade700),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActivePresensiView({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> activeDocs,
    required QueryDocumentSnapshot<Map<String, dynamic>> selectedDoc,
    required Map<String, dynamic> sessionData,
    required AttendanceTarget target,
  }) {
    // Format Countdown
    String countdownStr = 'Manual (Tanpa Batas)';
    final rawExpiresAt = sessionData['expiresAt'];
    final expiresAt = rawExpiresAt is Timestamp ? rawExpiresAt : null;
    if (expiresAt != null) {
      if (_isTimeExpired) {
        countdownStr = 'WAKTU HABIS';
      } else {
        final m = _remainingTime.inMinutes.remainder(60).toString().padLeft(2, '0');
        final s = _remainingTime.inSeconds.remainder(60).toString().padLeft(2, '0');
        final h = _remainingTime.inHours;
        countdownStr = h > 0 ? '$h:$m:$s' : '$m:$s';
      }
    }

    final note = sessionData['note'] ?? '';

    // Jika sudah absen, tampilkan sertifikat tenang
    if (_isAlreadyAttended) {
      return _buildAlreadyAttendedView(
        activeDocs: activeDocs,
        selectedDoc: selectedDoc,
        sessionData: sessionData,
        target: target,
      );
    }

    final res = _validationResult;
    final hasScanned = res != null;

    return RefreshIndicator(
      onRefresh: () => _scanGpsAndWifi(target),
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // Selector Multi-Sesi (Jika ada lebih dari 1 sesi aktif)
          if (activeDocs.length > 1) ...[
            Card(
              elevation: 0,
              color: Colors.orange.shade50,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.orange.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.layers_outlined,
                        color: Colors.orange, size: 20),
                    const SizedBox(width: 10),
                    const Text(
                      'Pilih Sesi Kelas:',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedDoc.id,
                          isExpanded: true,
                          items: activeDocs.map((d) {
                            final cName = d.data()['courseName'] ?? 'Kelas';
                            final rName = d.data()['roomName'] ?? '';
                            return DropdownMenuItem<String>(
                              value: d.id,
                              child: Text(
                                '$cName ($rName)',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedSessionId = val;
                                _validationResult = null;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Banner Sesi Kelas Aktif dengan Countdown Timer
          Card(
            color: Colors.blue.shade50,
            child: Padding(
              padding: const EdgeInsets.all(14.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.sensors,
                          color: Color(0xFF0D47A1), size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sessionData['courseName'] ?? 'Sesi Kelas Aktif',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: Color(0xFF0D47A1),
                              ),
                            ),
                            if (note.toString().isNotEmpty)
                              Text(
                                note,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.blue.shade900,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _isTimeExpired
                              ? Colors.red.shade100
                              : Colors.green.shade100,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _isTimeExpired ? 'WAKTU HABIS' : 'SESI AKTIF',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: _isTimeExpired
                                ? Colors.red.shade800
                                : Colors.green.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.timer_outlined,
                            size: 16,
                            color: _isTimeExpired
                                ? Colors.red
                                : (_remainingTime.inMinutes < 2 &&
                                        expiresAt != null)
                                    ? Colors.orange.shade800
                                    : const Color(0xFF0D47A1),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            expiresAt != null
                                ? 'Sisa Waktu: $countdownStr'
                                : 'Durasi: Manual',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _isTimeExpired
                                  ? Colors.red
                                  : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        'Ruang: ${sessionData['roomName'] ?? '-'}',
                        style: TextStyle(
                            fontSize: 12, color: Colors.blue.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '• Geofence: ${target.latitude.toStringAsFixed(5)}, ${target.longitude.toStringAsFixed(5)} (Radius ≤ ${target.maxRadiusMeters.toStringAsFixed(0)}m)',
                    style: TextStyle(
                        fontSize: 11.5, color: Colors.blue.shade900),
                  ),
                  Text(
                    '• Target BSSID: ${target.targetBssid} (Min RSSI: ≥ ${target.minRssiThreshold} dBm)',
                    style: TextStyle(
                        fontSize: 11.5, color: Colors.blue.shade900),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Peringatan jika waktu sudah habis
          if (_isTimeExpired) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Row(
                children: [
                  const Icon(Icons.timer_off_outlined,
                      color: Colors.red, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Waktu presensi telah berakhir! Anda tidak dapat melakukan presensi lagi pada sesi ini.',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.red.shade800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Tombol Pindai GPS & Wi-Fi
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: (_isLoading || _isTimeExpired)
                  ? null
                  : () => _scanGpsAndWifi(target),
              icon: _isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.radar, size: 24),
              label: Text(
                _isLoading ? _loadingMessage : 'Pindai GPS & Wi-Fi BSSID',
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0D47A1),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Kartu Ringkasan Status Validasi Sensor
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Ringkasan Status Validasi Sensor',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                      if (_lastScanTime != null)
                        Text(
                          '${_lastScanTime!.hour.toString().padLeft(2, '0')}:${_lastScanTime!.minute.toString().padLeft(2, '0')}:${_lastScanTime!.second.toString().padLeft(2, '0')}',
                          style: TextStyle(
                              fontSize: 11, color: Colors.grey.shade600),
                        ),
                    ],
                  ),
                  const Divider(height: 20),

                  _buildStatusItem(
                    icon: Icons.gps_fixed,
                    title: 'Koordinat GPS Smartphone',
                    subtitle: hasScanned && res.position != null
                        ? '${res.position!.latitude.toStringAsFixed(6)}, ${res.position!.longitude.toStringAsFixed(6)} (±${res.position!.accuracy.toStringAsFixed(1)}m)'
                        : 'Belum dipindai',
                    statusWidget: hasScanned && res.position != null
                        ? const Icon(Icons.check_circle,
                            color: Colors.green, size: 20)
                        : const Icon(Icons.help_outline,
                            color: Colors.grey, size: 20),
                  ),
                  const SizedBox(height: 12),

                  _buildStatusItem(
                    icon: Icons.security,
                    title: 'Status Anti-Fake GPS (Position.isMocked)',
                    subtitle: !hasScanned || res.position == null
                        ? 'Menunggu pemindaian GPS'
                        : res.isMockGpsDetected
                            ? 'TERDETEKSI FAKE GPS / MOCK LOCATION!'
                            : 'Lolos: Koordinat Asli (Bukan Mock)',
                    statusWidget: !hasScanned || res.position == null
                        ? const Icon(Icons.help_outline,
                            color: Colors.grey, size: 20)
                        : res.isMockGpsDetected
                            ? _buildBadge('FAKE GPS!', Colors.red)
                            : _buildBadge('ASLI', Colors.green),
                  ),
                  const SizedBox(height: 12),

                  _buildStatusItem(
                    icon: Icons.social_distance,
                    title: 'Geofencing Formula Haversine',
                    subtitle: !hasScanned || res.distanceMeters == null
                        ? 'Menunggu kalkulasi jarak'
                        : 'Jarak ke Kelas: ${res.distanceMeters!.toStringAsFixed(1)} meter (Maks: ${target.maxRadiusMeters.toStringAsFixed(0)}m)',
                    statusWidget: !hasScanned || res.distanceMeters == null
                        ? const Icon(Icons.help_outline,
                            color: Colors.grey, size: 20)
                        : res.isWithinGeofence
                            ? _buildBadge('DALAM RADIUS', Colors.green)
                            : _buildBadge(
                                'DILUAR RADIUS', Colors.orange.shade800),
                  ),
                  const SizedBox(height: 12),

                  _buildStatusItem(
                    icon: Icons.wifi_find,
                    title: 'Validasi Wi-Fi BSSID & RSSI',
                    subtitle: !hasScanned
                        ? 'Menunggu pemindaian Wi-Fi'
                        : res.isBssidMatched
                            ? 'Cocok: ${res.matchedAccessPoint?.bssid} | Sinyal: ${res.matchedAccessPoint?.level} dBm (Min: ${target.minRssiThreshold} dBm)'
                            : 'BSSID Kelas (${target.targetBssid}) tidak ditemukan!',
                    statusWidget: !hasScanned
                        ? const Icon(Icons.help_outline,
                            color: Colors.grey, size: 20)
                        : (res.isBssidMatched && res.isRssiAcceptable)
                            ? _buildBadge('BSSID VALID', Colors.green)
                            : _buildBadge('TIDAK VALID', Colors.red),
                  ),

                  if (hasScanned &&
                      !res.canAttend &&
                      res.errorMessages.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.warning_amber_rounded,
                                  color: Colors.red.shade700, size: 18),
                              const SizedBox(width: 6),
                              Text(
                                'Syarat Presensi Belum Terpenuhi:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red.shade800,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ...res.errorMessages.map(
                            (msg) => Padding(
                              padding: const EdgeInsets.only(left: 4, top: 2),
                              child: Text(
                                '• $msg',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.red.shade900,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Tombol "Absen Sekarang"
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: (hasScanned &&
                              res.canAttend &&
                              !_isLoading &&
                              !_isTimeExpired)
                          ? () => _submitAttendance(selectedDoc.id, target)
                          : null,
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        _isTimeExpired
                            ? 'Waktu Presensi Berakhir'
                            : 'Absen Sekarang',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        disabledBackgroundColor: Colors.grey.shade300,
                        disabledForegroundColor: Colors.grey.shade600,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Daftar Wi-Fi Sekitar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Access Point Sekitar (${_accessPoints.length})',
                style:
                    const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
              ),
              Text(
                'Diurutkan RSSI Terkuat',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildWifiList(target),
        ],
      ),
    );
  }

  Widget _buildAlreadyAttendedView({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> activeDocs,
    required QueryDocumentSnapshot<Map<String, dynamic>> selectedDoc,
    required Map<String, dynamic> sessionData,
    required AttendanceTarget target,
  }) {
    final rawTimestamp = _attendanceData?['timestamp'];
    final timeStr = DateFormat('HH:mm:ss').format(
      rawTimestamp is Timestamp ? rawTimestamp.toDate() : DateTime.now(),
    );
    final jarak = (_attendanceData?['jarakMeter'] as num?)?.toDouble() ?? 0.0;
    final bssid = _attendanceData?['bssidTerdeteksi'] ?? target.targetBssid;
    final rssi = _attendanceData?['rssi'] ?? '-';
    final deviceModel = _attendanceData?['deviceModel'] ?? 'Smartphone Anda';
    final note = sessionData['note'] ?? '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20.0),
      child: Column(
        children: [
          // Selector multi-sesi jika ada opsi lain
          if (activeDocs.length > 1) ...[
            Card(
              elevation: 0,
              color: Colors.blue.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    const Text('Sesi: ',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedDoc.id,
                          isExpanded: true,
                          items: activeDocs.map((d) {
                            final c = d.data()['courseName'] ?? 'Kelas';
                            return DropdownMenuItem<String>(
                              value: d.id,
                              child: Text(c, overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedSessionId = val;
                                _checkedSessionId = null;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],

          const SizedBox(height: 10),
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: Colors.green.shade100,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_circle, size: 52, color: Colors.green.shade700),
          ),
          const SizedBox(height: 16),
          Text(
            'Presensi Berhasil Diverifikasi!',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.green.shade900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Kehadiran Anda telah tercatat aman di database cloud Firestore.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 20),

          Card(
            elevation: 3,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.green.shade200),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified, color: Colors.green, size: 22),
                      const SizedBox(width: 8),
                      Text(
                        'Bukti Presensi Resmi',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade900,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.green.shade300),
                        ),
                        child: Text(
                          '$timeStr WIB',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.green.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 22),
                  _buildDetailRow('Mata Kuliah', sessionData['courseName'] ?? '-'),
                  if (note.toString().isNotEmpty)
                    _buildDetailRow('Keterangan', note),
                  _buildDetailRow('Ruang Kelas', sessionData['roomName'] ?? '-'),
                  _buildDetailRow('Nama', widget.nama),
                  _buildDetailRow('NIM', widget.nim),
                  _buildDetailRow(
                    'Anti-Fake GPS',
                    'Valid (Hardware Asli)',
                    color: Colors.green.shade800,
                  ),
                  _buildDetailRow(
                    'Jarak Haversine',
                    '${jarak.toStringAsFixed(1)} m (≤ ${target.maxRadiusMeters.toStringAsFixed(0)}m)',
                    color: Colors.green.shade800,
                  ),
                  _buildDetailRow('Wi-Fi BSSID', '$bssid'),
                  _buildDetailRow(
                    'Sinyal RSSI',
                    '$rssi dBm (≥ ${target.minRssiThreshold} dBm)',
                    color: Colors.green.shade800,
                  ),
                  _buildDetailRow(
                    'Device Binding',
                    '$deviceModel (Terkunci)',
                    color: Colors.blue.shade800,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock, color: Color(0xFF0D47A1), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Perangkat fisik ini terikat pada NIM ${widget.nim} untuk sesi ini (Anti-Titip Absen aktif).',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.blue.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget statusWidget,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: const Color(0xFF0D47A1)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        statusWidget,
      ],
    );
  }

  Widget _buildBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color, width: 1),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildWifiList(AttendanceTarget target) {
    if (_accessPoints.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
          child: Column(
            children: [
              Icon(Icons.wifi_off, size: 44, color: Colors.grey.shade400),
              const SizedBox(height: 10),
              Text(
                _isLoading
                    ? 'Sedang memindai Wi-Fi sekitar...'
                    : 'Belum ada data Wi-Fi. Tekan tombol "Pindai GPS & Wi-Fi BSSID".',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: _accessPoints.map((ap) {
        final isTargetMatched = AttendanceValidator.matchDualBandBssid(
          ap.bssid,
          target.targetBssid,
        );

        Color signalColor;
        if (ap.level >= -65) {
          signalColor = Colors.green;
        } else if (ap.level >= -75) {
          signalColor = Colors.orange;
        } else {
          signalColor = Colors.red;
        }

        final is5G = ap.frequency >= 4900;
        final bandLabel = is5G ? '5 GHz' : '2.4 GHz';

        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: isTargetMatched
                ? BorderSide(color: Colors.green.shade600, width: 1.8)
                : BorderSide(color: Colors.grey.shade200),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  ap.level >= -70 ? Icons.wifi : Icons.wifi_2_bar,
                  color: signalColor,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ap.ssid.isNotEmpty ? ap.ssid : '[Hidden SSID]',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: is5G
                                  ? Colors.purple.shade50
                                  : Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              bandLabel,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: is5G
                                    ? Colors.purple.shade700
                                    : Colors.blue.shade700,
                              ),
                            ),
                          ),
                          if (isTargetMatched) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'TARGET MATCH',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green.shade800,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'BSSID: ${ap.bssid}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: Colors.black87,
                        ),
                      ),
                      Text(
                        'RSSI: ${ap.level} dBm • Frekuensi: ${ap.frequency} MHz',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: 'Salin BSSID',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _copyToClipboard(ap.bssid, 'BSSID'),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}
