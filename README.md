# Sistem Presensi Kelas Pintar Berbasis Geofencing (Haversine), Wi-Fi BSSID Anti-Fake GPS, & Device Binding

Proyek aplikasi Flutter untuk tugas mata kuliah **Wireless & Mobile Computing**. Aplikasi ini mengimplementasikan mekanisme autentikasi kehadiran berlapis untuk mencegah kecurangan absensi (seperti Fake GPS / Mock Location dan Titip Absen antar-mahasiswa).

---

## 🚀 Fitur & Kemampuan Lengkap (Tahap 1, 2, & Upgrade Terbaru)

### 1. Portal Dosen (2 Tab: Kelola Sesi & Riwayat Rekap)
- **Tab 1: Kelola Sesi**:
  - **Sesi Aktif (`status: 'active'`)**:
    - Menampilkan kartu sesi yang sedang berjalan.
    - **Countdown Timer**: Menampilkan sisa waktu presensi secara *real-time* (misal `14:32`).
    - **Otomatis Tutup (Auto-Close)**: Sesi otomatis tertutup saat sisa waktu mencapai 0 (`expiresAt` terlewati) dan langsung berpindah ke Tab Riwayat.
    - **Pantau Kehadiran**: Membuka lembar kehadiran mahasiswa secara *real-time*.
    - **Tutup Sesi Manual**: Dosen dapat menutup sesi kapan saja.
  - **Sesi Terjadwal (`status: 'scheduled'`)**:
    - Dosen dapat menyiapkan parameter sesi kuliah terlebih dahulu untuk nanti.
    - Tombol **"Mulai Sesi"** untuk mengaktifkan sesi terjadwal saat kelas dimulai (waktu hitung mundur mulai berjalan sejak tombol ditekan).
    - Tombol **"Hapus"** untuk membatalkan jadwal sesi.
  - **Tombol "+ Buat Sesi Baru"**:
    - Form lengkap: Mata Kuliah, Ruangan, Keterangan/Pertemuan ke-, Radius Geofence (default 20 m), Ambang Batas RSSI (default -75 dBm).
    - **Pilihan Durasi Sesi**: 5, 10, 15, 30, 60 Menit, atau Manual (Tanpa Batas).
    - Tombol **"Ambil GPS & Wi-Fi Saat Ini"** untuk mengunci koordinat GPS dan memilih router ruangan dari pemindaian langsung.
    - Dua opsi simpan: **"Buka Sekarang"** atau **"Simpan Nanti"**.

- **Tab 2: Riwayat & Rekap**:
  - Menampilkan daftar semua sesi yang sudah ditutup/selesai, diurutkan dari yang terbaru.
  - **Detail Kehadiran**: Nama, NIM, Jam Absen (WIB), Jarak Haversine (meter), BSSID terdeteksi, RSSI (dBm), dan tipe smartphone.
  - **Tombol "Salin Rekap"**: Menyalin format teks kehadiran kelas yang rapi ke Clipboard (siap ditempel ke WhatsApp grup dosen atau lembar Excel).

### 2. Portal Mahasiswa (Dukungan Multi-Sesi & Auto-Close)
- **Multi-Sesi Aktif**: Mahasiswa dapat memilih sesi mata kuliah yang sedang berlangsung melalui *dropdown selector* jika dosen membuka lebih dari 1 sesi sekaligus. Jika hanya ada 1 sesi, otomatis terpilih.
- **Batas Waktu Otomatis**: Mahasiswa melihat hitung mundur sisa waktu presensi. Jika waktu habis, tombol *"Absen Sekarang"* otomatis terkunci dengan keterangan *"Waktu presensi telah berakhir"*.
- **Tampilan Tenang Pasca-Presensi**: Setelah mahasiswa berhasil absen, halaman menampilkan sertifikat bukti kehadiran resmi tanpa pemicu pemindaian ulang atau *rebuild loop*.

### 3. Keamanan Berlapis (Anti-Cheat & Anti-Titip Absen)
1. **Anti-Fake GPS**: Memeriksa `Position.isMocked` untuk memblokir Fake GPS / Mock Location.
2. **Formula Haversine Manual (Geofencing)**: Menghitung jarak lingkaran besar (*great-circle distance*) dalam satuan meter dari posisi GPS HP ke ruang kelas.
3. **Validasi Wi-Fi BSSID Dual-Band**: Membandingkan 15 karakter pertama BSSID (5 oktet pertama) untuk router dual-band 2.4 GHz & 5 GHz dengan syarat $\text{RSSI} \ge -75\text{ dBm}$.
4. **Device Binding (Anti-Titip Absen)**: Mengunci identitas perangkat via `device_info_plus` (`androidInfo.id`). Satu smartphone fisik tidak dapat digunakan untuk presensi lebih dari 1 mahasiswa pada sesi yang sama.

---

## 📱 Cara Menjalankan

Jalankan di terminal:
```powershell
cd presensi_pintar
flutter run
```
