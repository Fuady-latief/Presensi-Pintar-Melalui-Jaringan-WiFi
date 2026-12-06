import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wifi_scan/wifi_scan.dart';

class DosenPage extends StatefulWidget {
  const DosenPage({super.key});

  @override
  State<DosenPage> createState() => _DosenPageState();
}

class _DosenPageState extends State<DosenPage> {
  // 1. Simpan Stream Firestore di variabel state initState() agar tidak di-recreate saat build()
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _sessionsStream;

  @override
  void initState() {
    super.initState();
    // Inisialisasi stream semua sesi sekali saja di initState()
    _sessionsStream = FirebaseFirestore.instance
        .collection('sessions')
        .orderBy('createdAt', descending: true)
        .snapshots();
  }

  /// Menampilkan form modal bottom sheet untuk membuat sesi baru
  void _openCreateSessionSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const CreateSessionSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Portal Dosen',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              Text(
                'Manajemen Sesi & Rekap Kehadiran',
                style: TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF0D47A1),
          foregroundColor: Colors.white,
          bottom: const TabBar(
            indicatorColor: Colors.white,
            indicatorWeight: 3,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            tabs: [
              Tab(
                icon: Icon(Icons.dashboard_customize_outlined, size: 20),
                text: 'Kelola Sesi',
              ),
              Tab(
                icon: Icon(Icons.history_rounded, size: 20),
                text: 'Riwayat & Rekap',
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.add_circle_outline, size: 26),
              tooltip: 'Buat Sesi Baru',
              onPressed: _openCreateSessionSheet,
            ),
          ],
        ),
        body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _sessionsStream,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            final allDocs = snapshot.data?.docs ?? [];

            // Filter sesi:
            // 1. Aktif: isActive == true && status != 'closed'
            final activeDocs = allDocs.where((d) {
              final data = d.data();
              return data['isActive'] == true && data['status'] != 'closed';
            }).toList();

            // 2. Terjadwal: status == 'scheduled' && isActive != true
            final scheduledDocs = allDocs.where((d) {
              final data = d.data();
              return data['status'] == 'scheduled' && data['isActive'] != true;
            }).toList();

            // 3. Riwayat / Ditutup: status == 'closed' || (isActive == false && status != 'scheduled')
            final closedDocs = allDocs.where((d) {
              final data = d.data();
              return data['status'] == 'closed' ||
                  (data['isActive'] == false && data['status'] != 'scheduled');
            }).toList();

            return TabBarView(
              children: [
                // Tab 1: Kelola Sesi (Aktif & Terjadwal)
                KelolaSesiTab(
                  activeDocs: activeDocs,
                  scheduledDocs: scheduledDocs,
                  onCreateSession: _openCreateSessionSheet,
                ),

                // Tab 2: Riwayat & Rekap
                RiwayatRekapTab(closedDocs: closedDocs),
              ],
            );
          },
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: const Color(0xFF0D47A1),
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: const Text('Buat Sesi Baru'),
          onPressed: _openCreateSessionSheet,
        ),
      ),
    );
  }
}

// ============================================================================
// TAB 1: KELOLA SESI (AKTIF & TERJADWAL)
// ============================================================================
class KelolaSesiTab extends StatelessWidget {
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> activeDocs;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> scheduledDocs;
  final VoidCallback onCreateSession;

  const KelolaSesiTab({
    super.key,
    required this.activeDocs,
    required this.scheduledDocs,
    required this.onCreateSession,
  });

  @override
  Widget build(BuildContext context) {
    if (activeDocs.isEmpty && scheduledDocs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.event_available, size: 72, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              const Text(
                'Belum Ada Sesi Kelas',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Buka sesi presensi kelas sekarang atau jadwalkan sesi untuk nanti.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0D47A1),
                ),
                icon: const Icon(Icons.add),
                label: const Text('Buat Sesi Sekarang'),
                onPressed: onCreateSession,
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      children: [
        // Bagian 1: Sesi Sedang Aktif
        if (activeDocs.isNotEmpty) ...[
          Row(
            children: [
              const Icon(Icons.radio_button_checked,
                  color: Colors.green, size: 18),
              const SizedBox(width: 8),
              Text(
                'Sesi Sedang Aktif (${activeDocs.length})',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Colors.green,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...activeDocs.map((doc) => ActiveSessionCard(doc: doc)),
          const SizedBox(height: 20),
        ],

        // Bagian 2: Sesi Disimpan untuk Nanti / Terjadwal
        Row(
          children: [
            const Icon(Icons.schedule, color: Color(0xFF0D47A1), size: 18),
            const SizedBox(width: 8),
            Text(
              'Sesi Disimpan / Terjadwal (${scheduledDocs.length})',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0D47A1),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (scheduledDocs.isEmpty)
          Card(
            color: Colors.grey.shade50,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
              child: Center(
                child: Text(
                  'Tidak ada sesi tersimpan. Tekan "+ Buat Sesi Baru" untuk menjadwalkan sesi kuliah berikutnya.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                ),
              ),
            ),
          )
        else
          ...scheduledDocs.map((doc) => ScheduledSessionCard(doc: doc)),
      ],
    );
  }
}

// ============================================================================
// KARTU SESI AKTIF (DENGAN COUNTDOWN TIMER & AUTO-CLOSE)
// ============================================================================
class ActiveSessionCard extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;

  const ActiveSessionCard({super.key, required this.doc});

  @override
  State<ActiveSessionCard> createState() => _ActiveSessionCardState();
}

class _ActiveSessionCardState extends State<ActiveSessionCard> {
  Timer? _countdownTimer;
  Duration _remaining = Duration.zero;
  bool _isAutoClosing = false;

  @override
  void initState() {
    super.initState();
    _initCountdown();
  }

  @override
  void didUpdateWidget(covariant ActiveSessionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _initCountdown();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _initCountdown() {
    _countdownTimer?.cancel();
    final data = widget.doc.data();
    final rawExpiresAt = data['expiresAt'];
    final expiresAt = rawExpiresAt is Timestamp ? rawExpiresAt : null;

    if (expiresAt == null) {
      _remaining = Duration.zero;
      return;
    }

    _updateRemainingTime(expiresAt);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateRemainingTime(expiresAt);
    });
  }

  void _updateRemainingTime(Timestamp expiresAt) {
    final now = DateTime.now();
    final expireDate = expiresAt.toDate();
    final diff = expireDate.difference(now);

    if (diff <= Duration.zero) {
      _countdownTimer?.cancel();
      if (mounted) {
        setState(() => _remaining = Duration.zero);
      }
      _autoCloseSession();
    } else {
      if (mounted) {
        setState(() => _remaining = diff);
      }
    }
  }

  /// Menutup sesi secara otomatis jika batas waktu (expiresAt) telah habis
  Future<void> _autoCloseSession() async {
    if (_isAutoClosing) return;
    _isAutoClosing = true;

    try {
      await FirebaseFirestore.instance
          .collection('sessions')
          .doc(widget.doc.id)
          .update({
        'isActive': false,
        'status': 'closed',
        'closedAt': FieldValue.serverTimestamp(),
        'closedReason': 'Waktu sesi berakhir otomatis (Time Window)',
      });
    } catch (_) {}
  }

  /// Menutup sesi secara manual
  Future<void> _manualCloseSession() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tutup Sesi Presensi?'),
        content: const Text(
          'Mahasiswa tidak akan dapat melakukan presensi lagi setelah sesi ditutup. Sesi akan dipindahkan ke tab Riwayat & Rekap.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Tutup Sekarang'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await FirebaseFirestore.instance
            .collection('sessions')
            .doc(widget.doc.id)
            .update({
          'isActive': false,
          'status': 'closed',
          'closedAt': FieldValue.serverTimestamp(),
          'closedReason': 'Ditutup manual oleh Dosen',
        });
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menutup sesi: $e')),
          );
        }
      }
    }
  }

  /// Membuka lembar daftar kehadiran mahasiswa real-time
  void _openLiveAttendanceSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => LiveAttendanceSheet(
        sessionId: widget.doc.id,
        sessionData: widget.doc.data(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.doc.data();
    final courseName = data['courseName'] ?? 'Kelas';
    final roomName = data['roomName'] ?? '-';
    final note = data['note'] ?? '';
    final targetBssid = data['targetBssid'] ?? '-';
    final radius = data['radiusMeters'] ?? 50;
    final minRssi = data['minRssiThreshold'] ?? -75;
    final rawExpiresAt = data['expiresAt'];
    final expiresAt = rawExpiresAt is Timestamp ? rawExpiresAt : null;

    String countdownStr = 'Manual (Tanpa Batas)';
    if (expiresAt != null) {
      final m = _remaining.inMinutes.remainder(60).toString().padLeft(2, '0');
      final s = _remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
      final h = _remaining.inHours;
      countdownStr = h > 0 ? '$h jam $m:$s' : '$m:$s';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.green.shade400, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Kartu
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        courseName,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (note.toString().isNotEmpty)
                        Text(
                          note,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.blue.shade900,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      Text(
                        'Ruangan: $roomName • Radius: ${radius}m',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.green.shade400),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.circle, color: Colors.green, size: 8),
                      const SizedBox(width: 4),
                      Text(
                        'AKTIF',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 18),

            // Sisa Waktu & Info Sinyal
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.timer_outlined,
                      size: 16,
                      color: expiresAt != null && _remaining.inMinutes < 2
                          ? Colors.red
                          : Colors.grey.shade700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      expiresAt != null
                          ? 'Sisa Waktu: $countdownStr'
                          : 'Durasi: Manual',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: expiresAt != null && _remaining.inMinutes < 2
                            ? Colors.red
                            : Colors.black87,
                      ),
                    ),
                  ],
                ),
                Text(
                  'RSSI: ≥ $minRssi dBm',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'BSSID Target: $targetBssid',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: Colors.black87,
              ),
            ),
            const Divider(height: 18),

            // Tombol Aksi: Monitor Kehadiran & Tutup Sesi
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0D47A1),
                      side: const BorderSide(color: Color(0xFF0D47A1)),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.people_outline, size: 18),
                    label: const Text('Pantau Kehadiran'),
                    onPressed: _openLiveAttendanceSheet,
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade50,
                    foregroundColor: Colors.red.shade700,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _manualCloseSession,
                  child: const Text(
                    'Tutup Sesi',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// KARTU SESI TERJADWAL (DISIMPAN UNTUK NANTI)
// ============================================================================
class ScheduledSessionCard extends StatelessWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;

  const ScheduledSessionCard({super.key, required this.doc});

  Future<void> _startScheduledSession(BuildContext context) async {
    final data = doc.data();
    final durationMinutes = (data['durationMinutes'] as num?)?.toInt() ?? 15;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mulai Sesi Kelas Sekarang?'),
        content: Text(
          'Sesi "${data['courseName']}" akan langsung aktif untuk mahasiswa.\n\n'
          'Durasi: ${durationMinutes > 0 ? "$durationMinutes Menit" : "Manual (Tanpa Batas)"}.\n'
          'Hitung mundur waktu akan dimulai sekarang.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0D47A1),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Mulai Sekarang'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final now = DateTime.now();
      final expiresAt = durationMinutes > 0
          ? Timestamp.fromDate(now.add(Duration(minutes: durationMinutes)))
          : null;

      try {
        await FirebaseFirestore.instance
            .collection('sessions')
            .doc(doc.id)
            .update({
          'isActive': true,
          'status': 'active',
          'startedAt': FieldValue.serverTimestamp(),
          'expiresAt': expiresAt,
        });

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Sesi kelas berhasil diaktifkan!')),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memulai sesi: $e')),
          );
        }
      }
    }
  }

  Future<void> _deleteScheduledSession(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Sesi Terjadwal?'),
        content: const Text('Jadwal sesi kelas ini akan dihapus permanen.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await FirebaseFirestore.instance.collection('sessions').doc(doc.id).delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = doc.data();
    final courseName = data['courseName'] ?? 'Kelas';
    final roomName = data['roomName'] ?? '-';
    final note = data['note'] ?? '';
    final durationMinutes = (data['durationMinutes'] as num?)?.toInt() ?? 0;
    final durasiStr =
        durationMinutes > 0 ? '$durationMinutes Menit' : 'Manual (Tanpa Batas)';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.blue.shade100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        courseName,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (note.toString().isNotEmpty)
                        Text(
                          note,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.blue.shade900,
                          ),
                        ),
                      Text(
                        'Ruang: $roomName • Durasi: $durasiStr',
                        style: TextStyle(
                            fontSize: 11.5, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.blue.shade300),
                  ),
                  child: Text(
                    'TERJADWAL',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.blue.shade900,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Hapus'),
                  onPressed: () => _deleteScheduledSession(context),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0D47A1),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Mulai Sesi'),
                  onPressed: () => _startScheduledSession(context),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// TAB 2: RIWAYAT & REKAP KEHADIRAN KELAS
// ============================================================================
class RiwayatRekapTab extends StatelessWidget {
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> closedDocs;

  const RiwayatRekapTab({super.key, required this.closedDocs});

  void _openRekapSheet(
      BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => RekapDetailSheet(
        sessionId: doc.id,
        sessionData: doc.data(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (closedDocs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.history, size: 64, color: Colors.grey.shade400),
              const SizedBox(height: 14),
              const Text(
                'Belum Ada Riwayat Sesi',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Sesi yang telah ditutup atau selesai otomatis akan muncul di sini beserta rekap lengkap mahasiswanya.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: closedDocs.length,
      separatorBuilder: (_, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final doc = closedDocs[index];
        final data = doc.data();
        final courseName = data['courseName'] ?? 'Kelas';
        final roomName = data['roomName'] ?? '-';
        final note = data['note'] ?? '';
        final rawClosedAt = data['closedAt'];
        final dateStr = rawClosedAt is Timestamp
            ? DateFormat('dd MMM yyyy, HH:mm').format(rawClosedAt.toDate())
            : 'Selesai';

        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openRekapSheet(context, doc),
            child: Padding(
              padding: const EdgeInsets.all(14.0),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.assignment_turned_in_outlined,
                      color: Color(0xFF0D47A1),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          courseName,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (note.toString().isNotEmpty)
                          Text(
                            note,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.blue.shade900,
                            ),
                          ),
                        Text(
                          'Ruang: $roomName • $dateStr WIB',
                          style: TextStyle(
                              fontSize: 11.5, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.arrow_forward_ios,
                      size: 14, color: Colors.grey),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ============================================================================
// SHEET DETAIL REKAP & SALIN KE CLIPBOARD (WHATSAPP / EXCEL)
// ============================================================================
class RekapDetailSheet extends StatefulWidget {
  final String sessionId;
  final Map<String, dynamic> sessionData;

  const RekapDetailSheet({
    super.key,
    required this.sessionId,
    required this.sessionData,
  });

  @override
  State<RekapDetailSheet> createState() => _RekapDetailSheetState();
}

class _RekapDetailSheetState extends State<RekapDetailSheet> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _attendanceStream;

  @override
  void initState() {
    super.initState();
    // Inisialisasi stream subkoleksi kehadiran sekali saja
    _attendanceStream = FirebaseFirestore.instance
        .collection('sessions')
        .doc(widget.sessionId)
        .collection('attendances')
        .orderBy('timestamp', descending: false)
        .snapshots();
  }

  /// Format teks rekap rapi siap tempel di WhatsApp atau spreadsheet Excel
  void _copyRekapToClipboard(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final s = widget.sessionData;
    final course = s['courseName'] ?? 'Kelas';
    final room = s['roomName'] ?? '-';
    final note = s['note'] ?? '-';
    final rawStarted = s['startedAt'];
    final rawClosed = s['closedAt'];

    final startStr = rawStarted is Timestamp
        ? DateFormat('dd/MM/yyyy HH:mm').format(rawStarted.toDate())
        : '-';
    final closeStr = rawClosed is Timestamp
        ? DateFormat('HH:mm').format(rawClosed.toDate())
        : '-';

    final buffer = StringBuffer();
    buffer.writeln('📋 *REKAP KEHADIRAN KELAS PINTAR*');
    buffer.writeln('===================================');
    buffer.writeln('Mata Kuliah : $course');
    buffer.writeln('Keterangan  : $note');
    buffer.writeln('Ruang Kelas : $room');
    buffer.writeln('Waktu Sesi  : $startStr - $closeStr WIB');
    buffer.writeln('Total Hadir : ${docs.length} Mahasiswa');
    buffer.writeln('===================================');
    buffer.writeln('');
    buffer.writeln('DAFTAR MAHASISWA:');

    if (docs.isEmpty) {
      buffer.writeln('(Tidak ada data kehadiran yang tercatat)');
    } else {
      for (int i = 0; i < docs.length; i++) {
        final d = docs[i].data();
        final nama = d['nama'] ?? '-';
        final nim = d['nim'] ?? '-';
        final rawTs = d['timestamp'];
        final timeStr = rawTs is Timestamp
            ? DateFormat('HH:mm:ss').format(rawTs.toDate())
            : '-';
        final jarak = (d['jarakMeter'] as num?)?.toDouble() ?? 0.0;
        final rssi = d['rssi'] ?? '-';

        buffer.writeln(
          '${i + 1}. $nama ($nim) | $timeStr WIB | Jarak: ${jarak.toStringAsFixed(1)}m | RSSI: $rssi dBm',
        );
      }
    }

    buffer.writeln('');
    buffer.writeln('Generated by Presensi Pintar - Wireless & Mobile Computing');

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Rekap kehadiran berhasil disalin ke Clipboard!'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sessionData;
    final course = s['courseName'] ?? 'Kelas';
    final room = s['roomName'] ?? '-';
    final note = s['note'] ?? '';

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _attendanceStream,
        builder: (context, snapshot) {
          final docs = snapshot.data?.docs ?? [];
          final count = docs.length;

          return Column(
            children: [
              // Header Drag Handle
              Container(
                margin: const EdgeInsets.only(top: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),

              // Title Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            course,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (note.toString().isNotEmpty)
                            Text(
                              note,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blue.shade900,
                              ),
                            ),
                          Text(
                            'Ruangan: $room • $count Mahasiswa Hadir',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Tombol Salin Rekap
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0D47A1),
                    ),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Salin Rekap (WhatsApp / Excel)'),
                    onPressed: () => _copyRekapToClipboard(docs),
                  ),
                ),
              ),

              // Daftar Mahasiswa
              Expanded(
                child: snapshot.connectionState == ConnectionState.waiting
                    ? const Center(child: CircularProgressIndicator())
                    : docs.isEmpty
                        ? Center(
                            child: Text(
                              'Tidak ada data kehadiran.',
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: docs.length,
                            separatorBuilder: (_, index) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final d = docs[index].data();
                              final nama = d['nama'] ?? '-';
                              final nim = d['nim'] ?? '-';
                              final rawTs = d['timestamp'];
                              final timeStr = rawTs is Timestamp
                                  ? DateFormat('HH:mm:ss')
                                      .format(rawTs.toDate())
                                  : '-';
                              final jarak =
                                  (d['jarakMeter'] as num?)?.toDouble() ?? 0.0;
                              final rssi = d['rssi'] ?? '-';
                              final device = d['deviceModel'] ?? 'Smartphone';

                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: Colors.blue.shade100,
                                  child: Text(
                                    '${index + 1}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blue.shade900,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  nama,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  'NIM: $nim • Jarak: ${jarak.toStringAsFixed(1)}m • RSSI: $rssi dBm\n$device',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: Text(
                                  '$timeStr WIB',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey.shade700,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ============================================================================
// MODAL MONITOR KEHADIRAN SESI AKTIF (LIVE ATTENDANCE)
// ============================================================================
class LiveAttendanceSheet extends StatefulWidget {
  final String sessionId;
  final Map<String, dynamic> sessionData;

  const LiveAttendanceSheet({
    super.key,
    required this.sessionId,
    required this.sessionData,
  });

  @override
  State<LiveAttendanceSheet> createState() => _LiveAttendanceSheetState();
}

class _LiveAttendanceSheetState extends State<LiveAttendanceSheet> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _liveStream;

  @override
  void initState() {
    super.initState();
    _liveStream = FirebaseFirestore.instance
        .collection('sessions')
        .doc(widget.sessionId)
        .collection('attendances')
        .orderBy('timestamp', descending: true)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.8,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.only(top: 8),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.sessionData['courseName'] ?? 'Sesi Aktif',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Text(
                      'Daftar Hadir Real-Time Mahasiswa',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _liveStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                final docs = snapshot.data?.docs ?? [];
                if (docs.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.person_search,
                            size: 56, color: Colors.grey.shade300),
                        const SizedBox(height: 8),
                        Text(
                          'Belum ada mahasiswa yang absen.',
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  separatorBuilder: (_, index) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final d = docs[index].data();
                    final rawTs = d['timestamp'];
                    final timeStr = rawTs is Timestamp
                        ? DateFormat('HH:mm:ss').format(rawTs.toDate())
                        : '-';
                    final jarak =
                        (d['jarakMeter'] as num?)?.toDouble() ?? 0.0;
                    final rssi = d['rssi'] ?? '-';
                    final device = d['deviceModel'] ?? 'Smartphone';

                    return Card(
                      elevation: 1,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.blue.shade100,
                          child: Text(
                            (d['nama'] ?? 'M')
                                .toString()
                                .substring(0, 1)
                                .toUpperCase(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.blue.shade900,
                            ),
                          ),
                        ),
                        title: Text(
                          d['nama'] ?? '-',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'NIM: ${d['nim']} • Jarak: ${jarak.toStringAsFixed(1)}m • RSSI: $rssi dBm\n$device',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.shade50,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.green.shade300),
                          ),
                          child: Text(
                            '$timeStr WIB',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade800,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// FORM PEMBUATAN SESI BARU (DURASI, AUTO-CLOSE & SIMPAN NANTI)
// ============================================================================
class CreateSessionSheet extends StatefulWidget {
  const CreateSessionSheet({super.key});

  @override
  State<CreateSessionSheet> createState() => _CreateSessionSheetState();
}

class _CreateSessionSheetState extends State<CreateSessionSheet> {
  final _formKey = GlobalKey<FormState>();
  final _matkulController =
      TextEditingController(text: 'Wireless & Mobile Computing');
  final _ruangController = TextEditingController(text: 'Lab Komputasi C');
  final _noteController =
      TextEditingController(text: 'Pertemuan 8 - Routing & Geofencing');
  final _latController = TextEditingController(text: '-7.5592');
  final _lonController = TextEditingController(text: '110.8565');
  final _radiusController = TextEditingController(text: '50');
  final _bssidController = TextEditingController(text: 'AA:BB:CC:DD:EE:01');
  final _rssiController = TextEditingController(text: '-75');

  int _selectedDurationMinutes = 15; // Pilihan durasi auto-close
  bool _isLocating = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _matkulController.dispose();
    _ruangController.dispose();
    _noteController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _radiusController.dispose();
    _bssidController.dispose();
    _rssiController.dispose();
    super.dispose();
  }

  Future<void> _fetchCurrentLocationAndWifi() async {
    setState(() => _isLocating = true);

    try {
      var locStatus = await Permission.locationWhenInUse.status;
      if (!locStatus.isGranted) {
        locStatus = await Permission.locationWhenInUse.request();
        if (!locStatus.isGranted) {
          _showToast('Izin lokasi diperlukan.');
          return;
        }
      }

      if (await Permission.nearbyWifiDevices.status.isDenied) {
        await Permission.nearbyWifiDevices.request();
      }

      final isGpsOn = await Geolocator.isLocationServiceEnabled();
      if (!isGpsOn) {
        _showToast('Silakan aktifkan GPS smartphone.');
        await Geolocator.openLocationSettings();
        return;
      }

      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } catch (_) {
        position = await Geolocator.getLastKnownPosition();
      }

      if (position != null) {
        setState(() {
          _latController.text = position!.latitude.toStringAsFixed(6);
          _lonController.text = position.longitude.toStringAsFixed(6);
        });
      }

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

      if (scannedAps.isNotEmpty) {
        _showWifiSelectionSheet(scannedAps);
      } else {
        _showToast('Koordinat GPS berhasil dikunci!');
      }
    } catch (e) {
      _showToast('Gagal memindai sensor: $e');
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _showWifiSelectionSheet(List<WiFiAccessPoint> aps) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Pilih Router Wi-Fi Ruangan',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0D47A1),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: aps.length,
                    separatorBuilder: (_, index) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final ap = aps[i];
                      return ListTile(
                        leading: Icon(
                          ap.level >= -70 ? Icons.wifi : Icons.wifi_2_bar,
                          color: ap.level >= -70 ? Colors.green : Colors.orange,
                        ),
                        title: Text(
                          ap.ssid.isNotEmpty ? ap.ssid : '[Hidden SSID]',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text('BSSID: ${ap.bssid} • ${ap.level} dBm'),
                        onTap: () {
                          setState(() {
                            _bssidController.text = ap.bssid;
                          });
                          Navigator.pop(ctx);
                          _showToast('BSSID diatur ke: ${ap.bssid}');
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Simpan sesi: Buka Sekarang (isActive: true) atau Simpan Nanti (isActive: false)
  Future<void> _saveSession({required bool startNow}) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      final lat = double.parse(_latController.text);
      final lon = double.parse(_lonController.text);
      final radius = double.parse(_radiusController.text);
      final minRssi = int.parse(_rssiController.text);
      final bssid = _bssidController.text.trim().toUpperCase();

      final now = DateTime.now();
      final expiresAt = startNow && _selectedDurationMinutes > 0
          ? Timestamp.fromDate(now.add(Duration(minutes: _selectedDurationMinutes)))
          : null;

      await FirebaseFirestore.instance.collection('sessions').add({
        'courseName': _matkulController.text.trim(),
        'roomName': _ruangController.text.trim(),
        'note': _noteController.text.trim(),
        'latitude': lat,
        'longitude': lon,
        'radiusMeters': radius,
        'targetBssid': bssid,
        'minRssiThreshold': minRssi,
        'durationMinutes': _selectedDurationMinutes,
        'isActive': startNow,
        'status': startNow ? 'active' : 'scheduled',
        'createdAt': FieldValue.serverTimestamp(),
        'startedAt': startNow ? FieldValue.serverTimestamp() : null,
        'expiresAt': expiresAt,
      });

      if (mounted) {
        Navigator.pop(context);
        _showToast(startNow
            ? 'Sesi presensi berhasil dibuka dan aktif!'
            : 'Sesi berhasil disimpan untuk nanti (Terjadwal)!');
      }
    } catch (e) {
      _showToast('Gagal menyimpan sesi: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Row(
                children: [
                  Icon(Icons.add_task, color: Color(0xFF0D47A1)),
                  SizedBox(width: 8),
                  Text(
                    'Buat Sesi Kelas Baru',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const Divider(height: 20),

              // Detail Kelas
              TextFormField(
                controller: _matkulController,
                decoration: const InputDecoration(
                  labelText: 'Nama Mata Kuliah',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.school),
                ),
                validator: (v) => v!.isEmpty ? 'Wajib diisi' : null,
              ),
              const SizedBox(height: 10),

              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _ruangController,
                      decoration: const InputDecoration(
                        labelText: 'Ruang Kelas',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.meeting_room),
                      ),
                      validator: (v) => v!.isEmpty ? 'Wajib diisi' : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _noteController,
                      decoration: const InputDecoration(
                        labelText: 'Keterangan/Pertemuan',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.notes),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Pilihan Durasi Sesi (Auto-Close)
              const Text(
                'Batas Waktu Sesi (Auto-Close):',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [5, 10, 15, 30, 60, 0].map((min) {
                  final label = min == 0 ? 'Manual' : '$min Menit';
                  final isSelected = _selectedDurationMinutes == min;
                  return ChoiceChip(
                    label: Text(label, style: const TextStyle(fontSize: 12)),
                    selected: isSelected,
                    selectedColor: const Color(0xFF0D47A1),
                    labelStyle: TextStyle(
                      color: isSelected ? Colors.white : Colors.black87,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                    onSelected: (val) {
                      if (val) setState(() => _selectedDurationMinutes = min);
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),

              // Tombol Ambil GPS & Wi-Fi
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  onPressed: _isLocating ? null : _fetchCurrentLocationAndWifi,
                  icon: _isLocating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location, size: 18),
                  label: Text(
                    _isLocating ? 'Mengunci Sensor...' : 'Ambil GPS & Wi-Fi Saat Ini',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0D47A1),
                    side: const BorderSide(color: Color(0xFF0D47A1)),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Geofencing Coordinates
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _latController,
                      decoration: const InputDecoration(
                        labelText: 'Latitude',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: true),
                      validator: (v) => v!.isEmpty ? 'Wajib' : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _lonController,
                      decoration: const InputDecoration(
                        labelText: 'Longitude',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: true),
                      validator: (v) => v!.isEmpty ? 'Wajib' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _radiusController,
                      decoration: const InputDecoration(
                        labelText: 'Radius (m)',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      validator: (v) => v!.isEmpty ? 'Wajib' : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _rssiController,
                      decoration: const InputDecoration(
                        labelText: 'Min RSSI (dBm)',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                          signed: true),
                      validator: (v) => v!.isEmpty ? 'Wajib' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              TextFormField(
                controller: _bssidController,
                decoration: const InputDecoration(
                  labelText: 'Target BSSID Router',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.wifi),
                ),
                validator: (v) => v!.isEmpty ? 'Wajib diisi' : null,
              ),
              const SizedBox(height: 20),

              // Tombol Buka Sesi Sekarang vs Simpan untuk Nanti
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0D47A1),
                        side: const BorderSide(color: Color(0xFF0D47A1)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _isSaving ? null : () => _saveSession(startNow: false),
                      child: const Text('Simpan Nanti'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D47A1),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _isSaving ? null : () => _saveSession(startNow: true),
                      child: _isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Buka Sekarang'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
