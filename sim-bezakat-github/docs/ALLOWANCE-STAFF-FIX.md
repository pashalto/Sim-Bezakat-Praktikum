# Konfirmasi penerimaan dan profil koordinator

Perbaikan ini untuk aplikasi PHP pada `Sim-Bezakat-Praktikum/sim-bezakat-github`. Repository lama, Neon aktif, dan environment Vercel tidak diubah oleh pengerjaan ini.

## Penyebab yang dibuktikan

1. Endpoint `receipt` menangkap SQLSTATE `42883` (fungsi database belum ada), lalu tetap mengembalikan `ok: true` dan menulis `$_SESSION['receipt']`. Dashboard juga membaca flag sesi tersebut. Logout menghapus sesi sehingga keberhasilan semu hilang.
2. Neon yang dapat diakses melalui konfigurasi migrator yang tersedia masih versi 18. Pemeriksaan hanya baca menemukan fungsi/tabel penerimaan dan profil/foto staf belum ada. Migrasi 019 asli direproduksi pada cluster uji kosong: gagal SQLSTATE `42703`, karena `portal_ringkasan` memakai `r.semester`, padahal kolomnya `riwayat_akademik.semester_ke`. Karena 019 memakai transaksi, seluruh perubahan 019 dibatalkan, termasuk profil dan foto koordinator.

Koneksi pemeriksaan Neon memakai `verify-full`. Nilai rahasia, host koneksi, dan data sesi tidak dicetak. Pengaturan environment Vercel tidak diinspeksi atau diubah: sebelum penerapan, pastikan project praktikum memang menunjuk database/branch Neon yang dimaksud. Nama database yang sama tidak menjamin branch/host yang sama.

## Perubahan

- API menggunakan identitas sesi server, menerima hanya `periodId`, memanggil fungsi SQL dengan parameter terikat, dan memeriksa hasil penyimpanan. Fungsi belum ada menghasilkan HTTP 503 beserta pesan yang jelas. Tidak ada penyimpanan konfirmasi dalam sesi atau browser.
- Dashboard membaca konfirmasi dari `portal_ringkasan` dan memetakan pemilik serta periode. UI tidak menampilkan sukses hanya dari respons kosong atau mode pratinjau.
- Primary key `(id_awardee, id_periode_monitoring)` pada tabel yang disediakan 019 mencegah duplikat. Migrasi 020 mempertahankan waktu konfirmasi pertama, menolak periode mendatang meskipun sudah ada draf, dan menjaga pengiriman ulang tetap aman setelah tenggat.
- Aturan 019 untuk konfirmasi terlambat atas laporan sendiri dipertahankan. Periode lampau tanpa laporan sendiri dan tanpa konfirmasi sebelumnya ditolak. Periode menggunakan tanggal buka dan cutoff dari database; awal tanggal 10 WIB inklusif, tanggal 10 bulan berikutnya eksklusif. Ini bukan pencatatan pembayaran pengelola.
- Profil koordinator tetap memakai tabel `koordinator_beasiswa` dan `akun_pengguna` serta fungsi terbatas 019. Hasil penyimpanan harus mengembalikan identitas akun yang benar. Tidak mengubah ID, peran, kode, nilai akademik, maupun relasi binaan.
- Foto staf tetap memakai `foto_profil_akun.isi` yang privat di PostgreSQL, bukan filesystem sementara Vercel. Backend memvalidasi JPEG/PNG/WebP, MIME, isi gambar, dan batas 2 MiB. Penggantian row bersifat atomik, sehingga kegagalan mempertahankan foto lama dan tidak meninggalkan file lama. Respons foto privat memakai `no-store` agar avatar pengganti tidak tertahan cache browser.
- Tidak ada perubahan tata letak, CSS, ukuran avatar, atau aset desain.

## Mengapa ada koreksi pada 019 dan migrasi baru 020?

Migrasi 001–018 yang sudah diterapkan tidak diubah. 019 dikoreksi satu baris karena **belum diterapkan pada target versi 18** dan file aslinya tidak dapat diselesaikan pada struktur resmi. Hanya alias `semester_ke AS semester` yang dibetulkan; nomor dan maksud migrasi tetap sama. Tanpa koreksi ini, 020 tidak dapat dijalankan secara berurutan.

020 adalah migrasi lanjutan setelah 019 untuk memperketat konfirmasi periode dan pengiriman ulang. Tidak menambah tabel, tidak menghapus/mengubah data konfirmasi lama, dan tidak menjalankan seed. Jika lingkungan lain sudah benar-benar versi 19, **jangan ulang 019**; lanjutkan 020. Jangan menambahkan kolom `semester` untuk mengakali kesalahan 019.

## Urutan penerapan oleh pemilik proyek

1. Tinjau perubahan lokal di GitHub Desktop. Pastikan repository `Sim-Bezakat-Praktikum`, branch `main`.
2. Jalankan migrasi dengan skrip di bawah **sebelum** commit/push yang memicu deployment otomatis. Versi 18: 019 lalu 020. Versi 19: hanya 020. Versi 20: hanya verifikasi. Versi lain: skrip berhenti. Tidak menyentuh database lain.
3. Setelah verifikasi skema dan hak akses lulus, lakukan commit/push sendiri, lalu tunggu deployment project Vercel praktikum. Root Directory tetap `sim-bezakat-github`; runtime/routing tidak berubah.
4. Role runtime tetap `sim_bezakat_app`, sesi `postgres`, TLS `verify-full`. Tidak perlu environment variable baru. Jangan memakai password migrator sebagai password aplikasi.
5. Login dengan akun fiktif: konfirmasi periode, refresh, logout/login; lalu ubah profil dan foto koordinator, refresh, logout/login. Periksa header, sidebar, dan profil. Jika masih gagal, periksa runtime log tanpa menyalin rahasia.

Skrip ini **tidak dijalankan terhadap Neon oleh agen**. Pembuatan sesi atau penyimpanan uji pada production juga tidak dilakukan.

## PowerShell siap salin

Gunakan host **DIRECT** dari Neon Connect untuk role `sim_bezakat_migrator` dan database `sim_bezakat_dev`. Host bukan password dan jangan memasukkan seluruh URL koneksi. Gunakan berkas CA tepercaya yang sudah dipakai untuk `verify-full` pada laptop. Jangan menonaktifkan pemeriksaan sertifikat.

```powershell
Set-Location 'C:\Users\Pasha\Documents\GitHub\Sim-Bezakat-Praktikum\sim-bezakat-github'
$hostNeonProyek = Read-Host 'Host DIRECT Neon (tanpa URL atau password)'
$caNeonProyek = Read-Host 'Lokasi lengkap berkas CA PostgreSQL (.pem atau .crt)'
& .\tools\Update-AllowanceStaff.ps1 -NeonHost $hostNeonProyek -SslRootCert $caNeonProyek
```

`psql -W` meminta password migrator secara tersembunyi pada tiap koneksi, sekitar 2–4 kali tergantung versi awal. Password tidak disimpan oleh skrip atau dimasukkan ke riwayat perintah. Jika PowerShell membatasi skrip lokal, gunakan satu proses saja:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Update-AllowanceStaff.ps1 -NeonHost $hostNeonProyek -SslRootCert $caNeonProyek
```

Jika `psql.exe` berada di tempat lain, tambahkan `-PsqlPath 'LOKASI\psql.exe'`. Skrip memeriksa target/versi sebelum migrasi, berhenti pada error, lalu memeriksa versi 20 dan hak EXECUTE. Aplikasi tetap tidak mendapat SELECT/INSERT langsung pada tabel privat.

## Tes lokal tanpa mengakses Neon

```powershell
php tests/allowance.php
node tests/staff-profile-browser.cjs
python tests/allowance-staff-isolated.py --isolated
```

Tes integrasi memerlukan Python 3 dengan Pillow, PHP dengan `pdo_pgsql`, serta binari PostgreSQL. Bisa menentukan `--php 'C:\xampp\php\php.exe' --pg-bin 'C:\Program Files\PostgreSQL\18\bin'`. Tes membuat cluster baru pada port localhost acak, kredensial acak hanya di memori proses, memakai role aplikasi terbatas dan sesi PostgreSQL, serta data/foto fiktif. Cluster dihentikan dan folder sementara dihapus sesudah tes. Tidak menerima koneksi atau password Neon. Jangan menjalankan seed tes secara terpisah pada database aktif.

Tes meliputi kegagalan saat 019 belum ada, upgrade 18→19→20, pengulangan migrasi ditolak, konfirmasi per akun/periode, pengiriman ulang, sesi baru, profil koordinator, pembatasan akses, tiga format foto, ukuran/isi tidak valid, kegagalan penggantian, pembacaan ulang avatar, dan regresi draf/foto awardee. Hasil terperinci pengerjaan dicatat pada laporan akhir; deployment Vercel dan migrasi aktif masih menunggu pemilik proyek.
## Hasil verifikasi lokal, 2 Desember 2026

- Pemeriksaan sintaks seluruh 80 file PHP dan 9 file JavaScript runtime lulus; parser PowerShell tidak menemukan kesalahan.
- 254 pemeriksaan validasi dan render PHP lulus, termasuk penolakan flag sesi lama sebagai bukti konfirmasi.
- 98 pemeriksaan HTTP/PostgreSQL khusus fitur baru lulus. Keberadaan record, jumlah row, waktu konfirmasi, nilai profil, dan hash byte foto diperiksa langsung pada database uji.
- 183 pemeriksaan regresi integrasi lulus, termasuk profil/snapshot laporan awardee, sesi lintas koneksi, pengajuan/revisi laporan, cakupan koordinator, KHS dan verifikasi, unggah/unduh/hapus keuangan, foto dan bukti laporan. Termasuk 87 pemeriksaan HTTP/database.
- Tes interaksi formulir awardee dan koordinator melalui Node lulus: submit ganda diblokir, kegagalan mempertahankan formulir, validasi dan pratinjau. Ini pengujian DOM tiruan, bukan pemeriksaan visual browser desktop/HP.
- Cluster uji terpisah menggunakan PostgreSQL 18, PHP 8.5, role aplikasi terbatas dan sesi PostgreSQL. Semuanya dihentikan setelah pengujian.
- GitHub Desktop telah diperiksa: repository Sim-Bezakat-Praktikum, branch main, tab Changes memuat 19 berkas. Tidak ada commit, staging oleh agen, push, merge, atau deployment.

Batas: migrasi ke Neon aktif dan uji pascadeploy Vercel belum dilakukan. Environment Vercel belum dibandingkan langsung dengan konfigurasi koneksi pemeriksaan. Tampilan desktop/HP tidak diperiksa ulang secara visual; file desain/layout tidak berubah. Keberhasilan lokal bukan pernyataan bahwa deployment aktif sudah diperbaiki.

## Daftar berkas untuk ditinjau

| Kelompok | Berkas |
| --- | --- |
| Konfirmasi | app/allowance.php (baru), app/bootstrap.php, app/contexts.php, app/portal.php, public/api.php, public/assets/portal.js |
| Profil/foto | app/profile.php, app/profile-photo.php |
| Database | database/migrations/019_reviews_allowance_staff_profile_and_finance_resubmit.sql (koreksi satu baris yang belum diterapkan), database/migrations/020_allowance_confirmation_guard.sql (baru) |
| Migrasi manual | tools/Update-AllowanceStaff.ps1 (baru) |
| Pengujian | tests/allowance.php, tests/allowance-staff-isolated.py, tests/staff-profile-browser.cjs (baru); tests/profile-postgres.php dan tests/submission-coordinator-postgres.php (penyesuaian terhadap kontrak profil sponsorId dan penolakan akses HTTP 403 yang sudah berlaku) |
| Panduan | README.md, docs/VERCEL-NEON.md, docs/ALLOWANCE-STAFF-FIX.md |
