-- Migrasi 018:
-- 1. Daftar baku 19 Lembaga Penyantun (LAZ) pada lembaga_penyantun dan dukungan pilihan LAZ di profil awardee.
-- 2. Fungsi portal_ekspor_profil sesuai cakupan peran agar seluruh data identitas diri awardee tampil pada ekspor PDF.
-- 3. Pelengkapan snapshot profil pada portal_ringkasan.
-- Terapkan sekali sebagai sim_bezakat_migrator setelah migrasi 017.
BEGIN;
SET LOCAL search_path = sim_bezakat, pg_catalog;
DO $$ BEGIN
  IF current_database() <> 'sim_bezakat_dev' OR current_user <> 'sim_bezakat_migrator'
     OR (SELECT max(version) FROM schema_version) IS DISTINCT FROM 17 THEN
    RAISE EXCEPTION 'Memerlukan sim_bezakat_dev versi 17 dan role migrator';
  END IF;
END $$;

-- Selaraskan sequence ID positif sebelum memasukkan 19 lembaga penyantun resmi.
SELECT setval(
  pg_get_serial_sequence('sim_bezakat.lembaga_penyantun', 'id_lembaga'),
  GREATEST(coalesce((SELECT max(id_lembaga) FROM lembaga_penyantun), 0), 0) + 1,
  false
);

INSERT INTO lembaga_penyantun (kode_laz, nama_laz, standar_minimal_ipk, rekening_penyalur)
SELECT v.kode_laz, v.nama_laz, 3.00, 'TERDAFTAR-' || v.kode_laz
FROM (VALUES
  ('BAZNAS', 'BAZNAS'),
  ('LAZ-BMH', 'LAZ Baitul Maal Hidayatullah'),
  ('LAZ-DDII', 'LAZ Dewan Dakwah Islamiyah Indonesia'),
  ('LAZ-DD', 'LAZ Dompet Dhuafa Republika'),
  ('LAZ-IZI', 'LAZ Inisiatif Zakat Indonesia'),
  ('LAZ-LAZISMU', 'LAZ Lembaga Amil Zakat Infak dan Shadaqah Muhammadiyah (LAZISMU)'),
  ('LAZ-LMI', 'LAZ Lembaga Manajemen Infaq Ukhuwah Islamiyah'),
  ('LAZ-NH', 'LAZ Nurul Hayat'),
  ('LAZ-PYI', 'LAZ Panti Yatim Indonesia Al Fajr'),
  ('LAZ-RZ', 'LAZ Rumah Zakat Indonesia'),
  ('LAZ-SYI', 'LAZ Sahabat Yatim Indonesia'),
  ('LAZ-SSAN', 'LAZ Salam Setara Amanah Nusantara'),
  ('LAZ-WI', 'LAZ Wahdah Islamiyah'),
  ('LAZ-YBMBRILIAN', 'LAZ Yayasan Baitul Maal Brilian'),
  ('LAZ-BSIMASLAHAT', 'LAZ Yayasan Bangun Sejahtera Indonesia Maslahat (LAZNAS BSI Maslahat)'),
  ('LAZ-YKM', 'LAZ Yayasan Kesejahteraan Madani'),
  ('LAZ-YRA', 'LAZ Yayasan Rumah Amal'),
  ('LAZ-YMI', 'LAZ Yayasan Yatim Mandiri Indonesia'),
  ('LAZ-ZISINDOSAT', 'LAZ ZIS INDOSAT')
) AS v(kode_laz, nama_laz)
WHERE NOT EXISTS (
  SELECT 1 FROM lembaga_penyantun z
  WHERE z.kode_laz = v.kode_laz
     OR lower(btrim(z.nama_laz)) = lower(btrim(v.nama_laz))
);

-- Perbarui portal_baca_profil untuk menyertakan sponsorId dan daftar pilihan LAZ resmi.
CREATE OR REPLACE FUNCTION portal_baca_profil(aktor bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
  SELECT jsonb_build_object(
    'profileVersion', a.versi_profil::text, 'birthPlace', a.tempat_lahir,
    'identityAddress', a.alamat_ktp, 'domicileType', a.jenis_domisili,
    'phone', u.nomor_telepon, 'instagram', coalesce(a.akun_ig, ''),
    'tiktok', coalesce(a.akun_tiktok, ''), 'facebook', coalesce(a.akun_fb, ''),
    'twitter', coalesce(a.akun_x, ''), 'studyLevel', a.jenjang_studi,
    'universityId', a.id_perguruan_tinggi::text,
    'universityOptions', (SELECT jsonb_agg(jsonb_build_object(
      'id', p.id_perguruan_tinggi::text, 'name', p.nama_kampus) ORDER BY p.nama_kampus, p.id_perguruan_tinggi)
      FROM perguruan_tinggi p
      WHERE p.kode_kampus <> 'DEMO-PT' OR p.id_perguruan_tinggi = a.id_perguruan_tinggi),
    'sponsorId', a.id_lembaga::text,
    'sponsorOptions', (SELECT jsonb_agg(jsonb_build_object(
      'id', z.id_lembaga::text, 'name', z.nama_laz) ORDER BY z.nama_laz, z.id_lembaga)
      FROM lembaga_penyantun z
      WHERE z.kode_laz NOT LIKE 'DEMO-LAZ-%' OR z.id_lembaga = a.id_lembaga)
  )
  FROM awardee a JOIN akun_pengguna u ON u.id_akun = a.id_awardee
  WHERE a.id_awardee = aktor AND u.peran = 'awardee' AND u.status_aktif
$$;

-- Perbarui portal_simpan_profil agar menerima sponsorId (id_lembaga) sesuai daftar lembaga penyantun.
CREATE OR REPLACE FUNCTION portal_simpan_profil(aktor bigint, isian jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE profil awardee%ROWTYPE; wali smallint; k text; batas integer; target_lembaga bigint;
BEGIN
  IF NOT EXISTS (SELECT FROM akun_pengguna WHERE id_akun = aktor AND peran = 'awardee' AND status_aktif FOR UPDATE) THEN
    RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO profil FROM awardee WHERE id_awardee = aktor FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501'; END IF;
  IF jsonb_typeof(isian) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Isian profil tidak valid' USING ERRCODE = '22023';
  END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(isian)) <> 20 OR EXISTS (
    SELECT FROM jsonb_object_keys(isian) AS kolom(kunci) WHERE kunci NOT IN (
      'fullName','birthPlace','birthDate','gender','identityAddress','domicileType','domicileAddress',
      'guardianName','guardianContact','phone','instagram','tiktok','facebook','twitter',
      'universityId','sponsorId','studyProgram','studentNumber','studyLevel','profileVersion')
  ) THEN RAISE EXCEPTION 'Kolom tidak diizinkan' USING ERRCODE = '22023'; END IF;
  FOR k, batas IN SELECT * FROM (VALUES
    ('fullName',150),('birthPlace',150),('birthDate',10),('gender',1),('identityAddress',2000),
    ('domicileType',100),('domicileAddress',2000),('guardianName',150),('guardianContact',40),('phone',40),
    ('instagram',240),('tiktok',240),('facebook',240),('twitter',240),('universityId',19),('sponsorId',19),
    ('studyProgram',150),('studentNumber',100),('studyLevel',50),('profileVersion',19)
  ) AS batas_isian(kunci, maksimum) LOOP
    IF jsonb_typeof(isian->k) IS DISTINCT FROM 'string' OR length(isian->>k) > batas
       OR (isian->>k) ~ '[\x01-\x08\x0b\x0c\x0e-\x1f\x7f]' THEN
      RAISE EXCEPTION 'Isian profil tidak valid' USING ERRCODE = '22023';
    END IF;
  END LOOP;
  FOREACH k IN ARRAY ARRAY['fullName','domicileAddress','guardianName','guardianContact','phone','studyProgram','studentNumber','studyLevel'] LOOP
    IF btrim(isian->>k) = '' THEN RAISE EXCEPTION 'Isian wajib kosong' USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF (isian->>'gender') NOT IN ('L','P') OR (isian->>'birthDate') !~ '^\d{4}-\d{2}-\d{2}$'
     OR (isian->>'birthDate')::date > current_date
     OR (isian->>'universityId') !~ '^-?[1-9][0-9]{0,17}$'
     OR (isian->>'sponsorId') !~ '^-?[1-9][0-9]{0,17}$'
     OR (isian->>'profileVersion') !~ '^(0|[1-9][0-9]{0,17})$' THEN
    RAISE EXCEPTION 'Isian profil tidak valid' USING ERRCODE = '22023';
  END IF;
  IF profil.versi_profil <> (isian->>'profileVersion')::bigint THEN
    RAISE EXCEPTION 'Profil berubah pada sesi lain' USING ERRCODE = '40001';
  END IF;
  target_lembaga := (isian->>'sponsorId')::bigint;
  IF NOT EXISTS (SELECT 1 FROM lembaga_penyantun WHERE id_lembaga = target_lembaga) THEN
    RAISE EXCEPTION 'Lembaga penyantun tidak tersedia' USING ERRCODE = '22023';
  END IF;
  UPDATE awardee SET nama_lengkap = btrim(isian->>'fullName'), tempat_lahir = btrim(isian->>'birthPlace'),
    tanggal_lahir = (isian->>'birthDate')::date, jenis_kelamin = isian->>'gender',
    alamat_ktp = btrim(isian->>'identityAddress'), jenis_domisili = btrim(isian->>'domicileType'),
    alamat_domisili = btrim(isian->>'domicileAddress'), id_perguruan_tinggi = (isian->>'universityId')::bigint,
    id_lembaga = target_lembaga,
    program_studi = btrim(isian->>'studyProgram'), nim = btrim(isian->>'studentNumber'),
    jenjang_studi = btrim(isian->>'studyLevel'), akun_ig = nullif(btrim(isian->>'instagram'), ''),
    akun_tiktok = nullif(btrim(isian->>'tiktok'), ''), akun_fb = nullif(btrim(isian->>'facebook'), ''),
    akun_x = nullif(btrim(isian->>'twitter'), ''), versi_profil = versi_profil + 1
  WHERE id_awardee = aktor;
  UPDATE akun_pengguna SET nomor_telepon = btrim(isian->>'phone') WHERE id_akun = aktor;
  SELECT nomor_urut_kontak INTO wali FROM kontak_wali WHERE id_awardee = aktor ORDER BY nomor_urut_kontak LIMIT 1 FOR UPDATE;
  IF wali IS NULL THEN
    RAISE EXCEPTION 'Kontak wali belum tersedia' USING ERRCODE = '23514';
  END IF;
  UPDATE kontak_wali SET nama_wali = btrim(isian->>'guardianName'), nomor_telepon = btrim(isian->>'guardianContact')
  WHERE id_awardee = aktor AND nomor_urut_kontak = wali;
END $$;

-- Pembacaan identitas lengkap awardee untuk halaman ekspor PDF sesuai cakupan peran.
CREATE FUNCTION portal_ekspor_profil(p_aktor bigint, p_owner bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
  SELECT jsonb_build_object(
    'ownerId', a.id_awardee::text,
    'fullName', a.nama_lengkap,
    'birthPlace', a.tempat_lahir,
    'birthDate', a.tanggal_lahir::text,
    'gender', a.jenis_kelamin,
    'identityAddress', a.alamat_ktp,
    'domicileType', a.jenis_domisili,
    'domicileAddress', a.alamat_domisili,
    'guardianName', coalesce(w.nama_wali, ''),
    'guardianContact', coalesce(w.nomor_telepon, ''),
    'phone', coalesce(ua.nomor_telepon, ''),
    'socialMedia', coalesce(nullif(concat_ws(' · ',
      CASE WHEN nullif(btrim(coalesce(a.akun_ig, '')), '') IS NOT NULL THEN 'IG: ' || btrim(a.akun_ig) END,
      CASE WHEN nullif(btrim(coalesce(a.akun_tiktok, '')), '') IS NOT NULL THEN 'TikTok: ' || btrim(a.akun_tiktok) END,
      CASE WHEN nullif(btrim(coalesce(a.akun_fb, '')), '') IS NOT NULL THEN 'FB: ' || btrim(a.akun_fb) END,
      CASE WHEN nullif(btrim(coalesce(a.akun_x, '')), '') IS NOT NULL THEN 'X: ' || btrim(a.akun_x) END
    ), ''), ''),
    'university', k.nama_kampus,
    'studyProgram', a.program_studi,
    'studyLevel', a.jenjang_studi,
    'studentNumber', a.nim,
    'registrationNumber', ua.id_beasiswa,
    'sponsor', z.nama_laz,
    'scholarshipStatus', a.status_awardee,
    'hasPhoto', (fp.id_awardee IS NOT NULL),
    'photoVersion', extract(epoch FROM fp.diperbarui_pada)::bigint::text
  )
  FROM awardee a
  JOIN akun_pengguna ua ON ua.id_akun = a.id_awardee
  JOIN akun_pengguna u ON u.id_akun = p_aktor AND u.status_aktif
  JOIN perguruan_tinggi k USING(id_perguruan_tinggi)
  JOIN lembaga_penyantun z USING(id_lembaga)
  LEFT JOIN foto_profil_awardee fp ON fp.id_awardee = a.id_awardee
  LEFT JOIN LATERAL (
    SELECT nama_wali, nomor_telepon FROM kontak_wali
    WHERE id_awardee = a.id_awardee ORDER BY nomor_urut_kontak LIMIT 1
  ) w ON true
  WHERE a.id_awardee = p_owner AND (
    (u.peran = 'awardee' AND a.id_awardee = p_aktor) OR
    (u.peran = 'koordinator' AND a.id_koordinator = p_aktor) OR
    (u.peran = 'laz' AND EXISTS (
      SELECT 1 FROM pengelola_lembaga_zakat lz
      WHERE lz.id_pengelola_laz = p_aktor AND lz.id_lembaga = a.id_lembaga
    )) OR
    u.peran = 'kemenag'
  )
$$;

-- Perbarui portal_ringkasan agar snapshot laporan memuat identitas lengkap dan nama PT/LAZ snapshot.
CREATE OR REPLACE FUNCTION portal_ringkasan(p_aktor bigint) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
WITH actor AS (
  SELECT id_akun, peran FROM akun_pengguna WHERE id_akun = p_aktor AND status_aktif
), scope AS (
  SELECT a.* FROM awardee a JOIN actor u ON
    (u.peran = 'awardee' AND a.id_awardee = u.id_akun)
    OR (u.peran = 'koordinator' AND a.id_koordinator = u.id_akun)
    OR (u.peran = 'laz' AND EXISTS (SELECT 1 FROM pengelola_lembaga_zakat z
       WHERE z.id_pengelola_laz = u.id_akun AND z.id_lembaga = a.id_lembaga))
    OR u.peran = 'kemenag'
), profiles AS (
  SELECT a.id_awardee::text AS "ownerId", nama_lengkap AS "fullName",
    u.id_beasiswa AS "registrationNumber", nim AS "studentNumber", nama_kampus AS university,
    program_studi AS "studyProgram", jenjang_studi AS "studyLevel", nama_laz AS sponsor,
    status_awardee AS "scholarshipStatus", u.status_aktif AS "accountActive",
    (fp.id_awardee IS NOT NULL) AS "hasPhoto",
    extract(epoch FROM fp.diperbarui_pada)::bigint::text AS "photoVersion",
    CASE WHEN a.id_awardee = p_aktor THEN tempat_lahir END AS "birthPlace",
    CASE WHEN a.id_awardee = p_aktor THEN tanggal_lahir::text END AS "birthDate",
    CASE WHEN a.id_awardee = p_aktor THEN jenis_kelamin END AS gender,
    CASE WHEN a.id_awardee = p_aktor THEN alamat_ktp END AS "identityAddress",
    CASE WHEN a.id_awardee = p_aktor THEN jenis_domisili END AS "domicileType",
    CASE WHEN a.id_awardee = p_aktor THEN alamat_domisili END AS "domicileAddress",
    CASE WHEN a.id_awardee = p_aktor THEN concat_ws(', ', akun_ig, akun_tiktok, akun_fb, akun_x) END AS "socialMedia",
    w.nama_wali AS "guardianName", w.nomor_telepon AS "guardianContact"
  FROM scope a JOIN akun_pengguna u ON u.id_akun = a.id_awardee
  JOIN perguruan_tinggi USING(id_perguruan_tinggi) JOIN lembaga_penyantun USING(id_lembaga)
  LEFT JOIN foto_profil_awardee fp ON fp.id_awardee = a.id_awardee
  LEFT JOIN LATERAL (SELECT nama_wali, nomor_telepon FROM kontak_wali
    WHERE id_awardee = a.id_awardee AND a.id_awardee = p_aktor ORDER BY nomor_urut_kontak LIMIT 1) w ON true
), academics AS (
  SELECT DISTINCT ON (r.id_riwayat_akademik) r.id_awardee::text AS "ownerId", r.semester_ke AS semester,
    a.id_versi_akademik::text AS id, a.nama_berkas_khs AS name, a.ukuran_byte AS size, a.diajukan_pada AS "uploadedAt",
    CASE v.hasil_verifikasi WHEN 'terverifikasi' THEN 'approved' WHEN 'perlu_revisi' THEN 'revision' ELSE 'submitted' END AS status,
    v.catatan_pembinaan AS reason, t.ipk_kumulatif AS "verifiedGpa", t.ips AS "verifiedIps"
  FROM riwayat_akademik r JOIN scope USING(id_awardee) JOIN versi_akademik a USING(id_riwayat_akademik)
  LEFT JOIN verifikasi_akademik v USING(id_versi_akademik)
  LEFT JOIN v_akademik_terverifikasi t USING(id_riwayat_akademik)
  ORDER BY r.id_riwayat_akademik, a.versi DESC
), reports AS (
  SELECT l.id_laporan_bulanan::text AS "reportId", l.id_awardee::text AS "ownerId",
    p.id_periode_monitoring::text AS "periodId", p.bulan AS month, p.tahun_anggaran AS year,
    s.status_pengisian AS status, s.waktu_pengumpulan AS "submittedAt",
    coalesce(l.jawaban_tambahan->'portal'->'answers', jsonb_strip_nulls(jsonb_build_object('executive_summary', l.ringkasan_refleksi_diri))) AS answers,
    coalesce(l.jawaban_tambahan->'portal'->'activities', '[]') AS activities,
    (SELECT jsonb_strip_nulls(jsonb_build_object(
      'fullName', pl.snapshot_profil->>'nama_lengkap',
      'birthPlace', nullif(btrim(coalesce(pl.snapshot_profil->>'tempat_lahir', '')), ''),
      'birthDate', nullif(btrim(coalesce(pl.snapshot_profil->>'tanggal_lahir', '')), ''),
      'gender', nullif(btrim(coalesce(pl.snapshot_profil->>'jenis_kelamin', '')), ''),
      'identityAddress', nullif(btrim(coalesce(pl.snapshot_profil->>'alamat_ktp', '')), ''),
      'domicileType', nullif(btrim(coalesce(pl.snapshot_profil->>'jenis_domisili', '')), ''),
      'domicileAddress', nullif(btrim(coalesce(pl.snapshot_profil->>'alamat_domisili', '')), ''),
      'socialMedia', nullif(concat_ws(' · ',
        CASE WHEN nullif(btrim(coalesce(pl.snapshot_profil->>'akun_ig', '')), '') IS NOT NULL THEN 'IG: ' || btrim(pl.snapshot_profil->>'akun_ig') END,
        CASE WHEN nullif(btrim(coalesce(pl.snapshot_profil->>'akun_tiktok', '')), '') IS NOT NULL THEN 'TikTok: ' || btrim(pl.snapshot_profil->>'akun_tiktok') END,
        CASE WHEN nullif(btrim(coalesce(pl.snapshot_profil->>'akun_fb', '')), '') IS NOT NULL THEN 'FB: ' || btrim(pl.snapshot_profil->>'akun_fb') END,
        CASE WHEN nullif(btrim(coalesce(pl.snapshot_profil->>'akun_x', '')), '') IS NOT NULL THEN 'X: ' || btrim(pl.snapshot_profil->>'akun_x') END
      ), ''),
      'studentNumber', pl.snapshot_profil->>'nim',
      'studyProgram', pl.snapshot_profil->>'program_studi',
      'registrationNumber', pl.snapshot_profil->>'nomor_registrasi',
      'scholarshipStatus', pl.snapshot_profil->>'status_awardee',
      'university', (SELECT pt.nama_kampus FROM perguruan_tinggi pt WHERE pt.id_perguruan_tinggi = nullif(pl.snapshot_profil->>'id_perguruan_tinggi', '')::bigint),
      'sponsor', (SELECT lz.nama_laz FROM lembaga_penyantun lz WHERE lz.id_lembaga = nullif(pl.snapshot_profil->>'id_lembaga', '')::bigint)
    )) FROM pengajuan_laporan pl WHERE pl.id_laporan_bulanan = l.id_laporan_bulanan AND pl.nomor_pengajuan = s.nomor_pengajuan) AS snapshot,
    coalesce((SELECT jsonb_agg(to_jsonb(doc)) FROM (
      SELECT DISTINCT ON (b.jenis_dokumen) b.id_berkas::text AS id,
        CASE b.jenis_dokumen WHEN 'periode_berjalan' THEN 'current' ELSE 'next' END AS category,
        nama_asli AS name, ukuran_byte AS size, diunggah_pada AS "uploadedAt", versi AS version,
        CASE WHEN pb.id_berkas IS NULL THEN 'draft' WHEN s.status_pengisian = 'disetujui' THEN 'approved' ELSE 'submitted' END AS status
      FROM v_berkas_keuangan_aktif b LEFT JOIN pengajuan_berkas pb ON pb.id_berkas = b.id_berkas AND pb.nomor_pengajuan = s.nomor_pengajuan
      WHERE b.id_laporan_bulanan = l.id_laporan_bulanan ORDER BY b.jenis_dokumen, versi DESC
    ) doc), '[]') AS "financeDocuments",
    coalesce((SELECT jsonb_agg(jsonb_build_object(
      'id', eb.id_bukti::text,
      'fieldKey', eb.kunci_isian,
      'name', eb.nama_asli,
      'mime', eb.mime_type,
      'size', eb.ukuran_byte,
      'uploadedAt', eb.diunggah_pada
    ) ORDER BY eb.id_bukti) FROM berkas_bukti_laporan eb
      WHERE eb.id_laporan_bulanan = l.id_laporan_bulanan AND eb.dihapus_pada IS NULL), '[]') AS "evidenceImages",
    coalesce((SELECT jsonb_agg(to_jsonb(ev) ORDER BY date) FROM (
      SELECT waktu_pengumpulan AS date, 'Awardee' AS actor, 'Pengajuan ' || nomor_pengajuan AS text
      FROM pengajuan_laporan WHERE id_laporan_bulanan = l.id_laporan_bulanan
      UNION ALL SELECT waktu_verifikasi, tahap_verifikasi, concat_ws(' · ', replace(hasil_verifikasi, '_', ' '), catatan_verifikasi)
      FROM verifikasi_laporan WHERE id_laporan_bulanan = l.id_laporan_bulanan
    ) ev), '[]') AS "reviewHistory"
  FROM laporan_bulanan l JOIN scope USING(id_awardee) JOIN periode_monitoring p USING(id_periode_monitoring)
  JOIN v_status_laporan s USING(id_laporan_bulanan)
)
SELECT jsonb_build_object(
  'profiles', coalesce((SELECT jsonb_agg(to_jsonb(profiles)) FROM profiles), '[]'),
  'reports', coalesce((SELECT jsonb_agg(to_jsonb(reports) ORDER BY year DESC, month DESC) FROM reports), '[]'),
  'academics', coalesce((SELECT jsonb_agg(to_jsonb(academics) ORDER BY semester) FROM academics), '[]'),
  'activePeriod', (SELECT jsonb_build_object('month', bulan, 'year', tahun_anggaran) FROM periode_monitoring
    WHERE waktu_sekarang() >= tanggal_buka AND waktu_sekarang() < tanggal_tenggat_cutoff),
  'institution', (SELECT nama_laz FROM pengelola_lembaga_zakat JOIN lembaga_penyantun USING(id_lembaga)
    WHERE id_pengelola_laz = p_aktor))
$$;

REVOKE ALL ON FUNCTION portal_baca_profil(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_baca_profil(bigint) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_simpan_profil(bigint, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_simpan_profil(bigint, jsonb) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_ekspor_profil(bigint, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_ekspor_profil(bigint, bigint) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_ringkasan(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_ringkasan(bigint) TO sim_bezakat_app;

INSERT INTO schema_version(version) VALUES (18);
COMMIT;
