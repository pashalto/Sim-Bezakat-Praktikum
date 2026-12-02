-- Perbaikan pemeriksaan koordinator, konfirmasi uang bulanan (persisten + ekspor PDF),
-- edit profil & foto koordinator, serta kirim ulang berkas revisi keuangan awardee.
-- Terapkan sekali sebagai sim_bezakat_migrator setelah 018_export_identity_and_laz_catalog.sql.
BEGIN;
SET LOCAL search_path = sim_bezakat, pg_catalog;
DO $$ BEGIN
  IF current_database() <> 'sim_bezakat_dev' OR current_user <> 'sim_bezakat_migrator'
     OR (SELECT max(version) FROM schema_version) IS DISTINCT FROM 18 THEN
    RAISE EXCEPTION 'Memerlukan sim_bezakat_dev versi 18 dan role migrator';
  END IF;
END $$;

-- 1. Persisten konfirmasi penerimaan uang bulanan per awardee & periode monitoring.
CREATE TABLE konfirmasi_uang_bulanan (
  id_awardee bigint NOT NULL REFERENCES awardee(id_awardee) ON DELETE RESTRICT,
  id_periode_monitoring bigint NOT NULL REFERENCES periode_monitoring(id_periode_monitoring) ON DELETE RESTRICT,
  sudah_diterima boolean NOT NULL DEFAULT true,
  dikonfirmasi_pada timestamptz NOT NULL DEFAULT waktu_sekarang(),
  PRIMARY KEY (id_awardee, id_periode_monitoring)
);
REVOKE ALL ON konfirmasi_uang_bulanan FROM PUBLIC, sim_bezakat_app;

CREATE FUNCTION portal_konfirmasi_uang_bulanan(p_aktor bigint, p_periode bigint)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE
  periode periode_monitoring;
  waktu_konfirmasi timestamptz;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM akun_pengguna
    WHERE id_akun = p_aktor AND peran = 'awardee' AND status_aktif
  ) THEN
    RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO periode FROM periode_monitoring WHERE id_periode_monitoring = p_periode;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Periode tidak ditemukan' USING ERRCODE = '22023';
  END IF;

  IF NOT (
    (waktu_sekarang() >= periode.tanggal_buka AND waktu_sekarang() < periode.tanggal_tenggat_cutoff)
    OR EXISTS (
      SELECT 1 FROM laporan_bulanan l
      WHERE l.id_awardee = p_aktor AND l.id_periode_monitoring = p_periode
    )
  ) THEN
    RAISE EXCEPTION 'Periode konfirmasi belum tersedia atau sudah berakhir' USING ERRCODE = '23514';
  END IF;

  INSERT INTO konfirmasi_uang_bulanan(id_awardee, id_periode_monitoring, sudah_diterima, dikonfirmasi_pada)
  VALUES (p_aktor, p_periode, true, waktu_sekarang())
  ON CONFLICT (id_awardee, id_periode_monitoring) DO UPDATE
    SET sudah_diterima = true,
        dikonfirmasi_pada = coalesce(konfirmasi_uang_bulanan.dikonfirmasi_pada, EXCLUDED.dikonfirmasi_pada)
  RETURNING dikonfirmasi_pada INTO waktu_konfirmasi;

  RETURN jsonb_build_object(
    'periodId', periode.id_periode_monitoring::text,
    'month', periode.bulan,
    'year', periode.tahun_anggaran,
    'allowanceReceived', true,
    'confirmedAt', waktu_konfirmasi
  );
END $$;

-- 2. Foto profil dan edit profil akun staf (Koordinator / LAZ / Kemenag).
CREATE TABLE foto_profil_akun (
  id_akun bigint PRIMARY KEY REFERENCES akun_pengguna(id_akun) ON DELETE RESTRICT,
  nama_asli text NOT NULL CHECK (octet_length(nama_asli) BETWEEN 1 AND 240),
  mime_type text NOT NULL CHECK (mime_type IN ('image/jpeg','image/png','image/webp')),
  isi bytea NOT NULL CHECK (octet_length(isi) BETWEEN 1 AND 2097152),
  ukuran_byte integer GENERATED ALWAYS AS (octet_length(isi)) STORED,
  diperbarui_pada timestamptz NOT NULL DEFAULT clock_timestamp()
);
REVOKE ALL ON foto_profil_akun FROM PUBLIC, sim_bezakat_app;

CREATE FUNCTION portal_baca_profil_staf(p_aktor bigint)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
  SELECT jsonb_build_object(
    'accountId', u.id_akun::text,
    'username', u.id_beasiswa,
    'role', u.peran,
    'fullName', coalesce(k.nama_pembina, l.nama_petugas_laz, m.nama_staf, ''),
    'code', coalesce(k.kode_koordinator, l.id_staf_laz, m.nip, ''),
    'region', coalesce(k.wilayah_binaan, l.divisi_pendayagunaan, m.unit_direktorat, ''),
    'phone', coalesce(u.nomor_telepon, ''),
    'email', coalesce(u.email_kontak, ''),
    'institution', coalesce(lz.nama_laz, CASE WHEN u.peran = 'kemenag' THEN 'Kementerian Agama' ELSE NULL END),
    'hasPhoto', (f.id_akun IS NOT NULL),
    'photoName', coalesce(f.nama_asli, ''),
    'photoVersion', CASE WHEN f.id_akun IS NOT NULL THEN floor(extract(epoch FROM f.diperbarui_pada))::bigint::text ELSE '' END
  )
  FROM akun_pengguna u
  LEFT JOIN koordinator_beasiswa k ON k.id_koordinator = u.id_akun
  LEFT JOIN pengelola_lembaga_zakat l ON l.id_pengelola_laz = u.id_akun
  LEFT JOIN lembaga_penyantun lz ON lz.id_lembaga = l.id_lembaga
  LEFT JOIN pengelola_kemenag m ON m.id_pengelola_kemenag = u.id_akun
  LEFT JOIN foto_profil_akun f ON f.id_akun = u.id_akun
  WHERE u.id_akun = p_aktor
    AND u.peran IN ('koordinator','laz','kemenag')
    AND u.status_aktif
$$;

CREATE FUNCTION portal_simpan_profil_staf(p_aktor bigint, p_data jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE
  v_nama text;
  v_wilayah text;
  v_telepon text;
  v_email text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM akun_pengguna
    WHERE id_akun = p_aktor AND peran = 'koordinator' AND status_aktif
  ) THEN
    RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501';
  END IF;

  IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'Data profil tidak valid' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(p_data) k
    WHERE k NOT IN ('fullName','region','phone','email')
  ) THEN
    RAISE EXCEPTION 'Kolom profil tidak diizinkan' USING ERRCODE = '22023';
  END IF;

  v_nama := btrim(coalesce(p_data->>'fullName', ''));
  v_wilayah := btrim(coalesce(p_data->>'region', ''));
  v_telepon := btrim(coalesce(p_data->>'phone', ''));
  v_email := nullif(lower(btrim(coalesce(p_data->>'email', ''))), '');

  IF v_nama = '' OR char_length(v_nama) > 150 THEN
    RAISE EXCEPTION 'Nama lengkap wajib diisi (maksimal 150 karakter)' USING ERRCODE = '22023';
  END IF;
  IF v_wilayah = '' OR char_length(v_wilayah) > 150 THEN
    RAISE EXCEPTION 'Wilayah binaan wajib diisi (maksimal 150 karakter)' USING ERRCODE = '22023';
  END IF;
  IF v_telepon = '' OR char_length(v_telepon) > 40 THEN
    RAISE EXCEPTION 'Nomor telepon wajib diisi (maksimal 40 karakter)' USING ERRCODE = '22023';
  END IF;
  IF v_email IS NOT NULL AND (char_length(v_email) > 160 OR v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') THEN
    RAISE EXCEPTION 'Format email tidak valid' USING ERRCODE = '22023';
  END IF;

  UPDATE koordinator_beasiswa
  SET nama_pembina = v_nama,
      wilayah_binaan = v_wilayah
  WHERE id_koordinator = p_aktor;

  UPDATE akun_pengguna
  SET nomor_telepon = v_telepon,
      email_kontak = v_email
  WHERE id_akun = p_aktor;

  RETURN portal_baca_profil_staf(p_aktor);
END $$;

CREATE FUNCTION portal_simpan_foto_staf(p_aktor bigint, p_nama text, p_mime text, p_gambar bytea)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM akun_pengguna
    WHERE id_akun = p_aktor AND peran IN ('koordinator','laz','kemenag') AND status_aktif
  ) THEN
    RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501';
  END IF;
  INSERT INTO foto_profil_akun(id_akun, nama_asli, mime_type, isi)
  VALUES (p_aktor, p_nama, p_mime, p_gambar)
  ON CONFLICT (id_akun) DO UPDATE
    SET nama_asli = EXCLUDED.nama_asli,
        mime_type = EXCLUDED.mime_type,
        isi = EXCLUDED.isi,
        diperbarui_pada = clock_timestamp();
END $$;

CREATE FUNCTION portal_baca_foto_staf(p_aktor bigint)
RETURNS TABLE(nama text, mime text, konten text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
  SELECT f.nama_asli, f.mime_type, encode(f.isi, 'base64')
  FROM foto_profil_akun f
  JOIN akun_pengguna u ON u.id_akun = f.id_akun
  WHERE f.id_akun = p_aktor
    AND u.peran IN ('koordinator','laz','kemenag')
    AND u.status_aktif
$$;

-- 3. Kirim ulang berkas pengganti saat revisi keuangan awardee (langsung dari halaman Keuangan).
CREATE FUNCTION portal_kirim_ulang_keuangan(
  p_aktor bigint,
  p_periode bigint,
  p_catatan text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE
  laporan laporan_bulanan;
  s v_status_laporan;
  jawaban jsonb;
  v_catatan text;
  v_ringkasan text;
  v_poin_sholat smallint;
  v_freq_sholat integer;
  v_qiyam integer;
  v_hafalan text;
  v_bacaan numeric(8,2);
  v_adaptasi smallint;
  v_stres smallint;
  nomor_baru integer;
  waktu_baru timestamptz;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM akun_pengguna
    WHERE id_akun = p_aktor AND peran = 'awardee' AND status_aktif
  ) THEN
    RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501';
  END IF;

  v_catatan := coalesce(
    nullif(btrim(coalesce(p_catatan, '')), ''),
    'Mengunggah ulang berkas perbaikan dokumen keuangan.'
  );
  IF char_length(v_catatan) > 2000 THEN
    RAISE EXCEPTION 'Catatan perbaikan terlalu panjang' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO laporan FROM laporan_bulanan
  WHERE id_awardee = p_aktor AND id_periode_monitoring = p_periode
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Laporan periode ini tidak ditemukan' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO s FROM v_status_laporan WHERE id_laporan_bulanan = laporan.id_laporan_bulanan;
  IF s.nomor_pengajuan = 0 OR s.status_pengisian <> 'perlu_revisi' THEN
    RAISE EXCEPTION 'Pengiriman ulang berkas hanya tersedia untuk laporan berstatus perlu perbaikan'
      USING ERRCODE = '23514';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM v_berkas_keuangan_aktif
    WHERE id_laporan_bulanan = laporan.id_laporan_bulanan
      AND jenis_dokumen = 'periode_berjalan'
  ) THEN
    RAISE EXCEPTION 'Berkas keuangan periode berjalan wajib diunggah terlebih dahulu'
      USING ERRCODE = '23514';
  END IF;

  jawaban := coalesce(laporan.jawaban_tambahan->'portal'->'answers', '{}'::jsonb);
  IF jsonb_typeof(jawaban) <> 'object' THEN jawaban := '{}'::jsonb; END IF;

  v_ringkasan := coalesce(nullif(btrim(coalesce(jawaban->>'executive_summary', '')), ''), laporan.ringkasan_refleksi_diri);
  v_adaptasi := coalesce(
    substring(coalesce(jawaban->>'material', '') FROM '^([1-5])')::smallint,
    substring(coalesce(jawaban->>'schedule', '') FROM '^([1-5])')::smallint,
    laporan.skor_adaptasi_belajar
  );
  v_stres := coalesce(
    substring(coalesce(jawaban->>'stress', '') FROM '^([1-5])')::smallint,
    laporan.skor_kelola_stres
  );
  v_hafalan := coalesce(nullif(btrim(coalesce(jawaban->>'memorization', '')), ''), laporan.hafalan_quran);
  v_poin_sholat := coalesce(
    CASE jawaban->>'prayer_early'
      WHEN 'Kurang dari 10 kali' THEN 1::smallint
      WHEN '10–30 kali' THEN 2::smallint
      WHEN '31–60 kali' THEN 3::smallint
      WHEN '61–90 kali' THEN 4::smallint
      WHEN '91–120 kali' THEN 5::smallint
      WHEN 'Lebih dari 120 kali' THEN 5::smallint
      ELSE NULL
    END,
    laporan.poin_sholat_berjamaah
  );
  v_freq_sholat := coalesce(
    CASE jawaban->>'prayer_early'
      WHEN 'Kurang dari 10 kali' THEN 5
      WHEN '10–30 kali' THEN 20
      WHEN '31–60 kali' THEN 45
      WHEN '61–90 kali' THEN 75
      WHEN '91–120 kali' THEN 105
      WHEN 'Lebih dari 120 kali' THEN 130
      ELSE NULL
    END,
    laporan.frekuensi_sholat_berjamaah
  );
  v_qiyam := coalesce(
    CASE jawaban->>'night_prayer'
      WHEN 'Belum Ada' THEN 0
      WHEN '1–10 kali' THEN 5
      WHEN '11–20 kali' THEN 15
      WHEN '21–30 kali' THEN 25
      ELSE NULL
    END,
    laporan.frekuensi_qiyamullail
  );
  v_bacaan := coalesce(
    CASE jawaban->>'quran_reading'
      WHEN 'Belum Ada' THEN 0::numeric(8,2)
      WHEN 'Kurang dari 5 juz' THEN 3::numeric(8,2)
      WHEN '6–10 juz' THEN 8::numeric(8,2)
      WHEN '11–15 juz' THEN 13::numeric(8,2)
      WHEN '16–20 juz' THEN 18::numeric(8,2)
      WHEN '21–25 juz' THEN 23::numeric(8,2)
      WHEN '26–30 juz' THEN 28::numeric(8,2)
      ELSE NULL
    END,
    laporan.bacaan_juz
  );

  UPDATE laporan_bulanan
  SET ringkasan_refleksi_diri = v_ringkasan,
      poin_sholat_berjamaah = v_poin_sholat,
      frekuensi_sholat_berjamaah = v_freq_sholat,
      frekuensi_qiyamullail = v_qiyam,
      hafalan_quran = v_hafalan,
      bacaan_juz = v_bacaan,
      skor_adaptasi_belajar = v_adaptasi,
      skor_kelola_stres = v_stres,
      versi_draf = versi_draf + 1,
      diperbarui_pada = waktu_sekarang()
  WHERE id_laporan_bulanan = laporan.id_laporan_bulanan;

  INSERT INTO pengajuan_laporan(id_laporan_bulanan, diajukan_oleh, catatan_perbaikan)
  VALUES (laporan.id_laporan_bulanan, p_aktor, v_catatan)
  RETURNING nomor_pengajuan, waktu_pengumpulan INTO nomor_baru, waktu_baru;

  RETURN jsonb_build_object(
    'reportId', laporan.id_laporan_bulanan::text,
    'periodId', p_periode::text,
    'submissionNumber', nomor_baru,
    'submittedAt', waktu_baru,
    'status', 'diajukan'
  );
END $$;

-- 4. Perbaikan portal_simpan_pemeriksaan: menerima berkas keuangan aktif maupun berkas pengajuan
-- agar edit/koreksi koordinator tidak gagal 23514 ketika awardee baru mengunggah berkas pengganti.
CREATE OR REPLACE FUNCTION portal_simpan_pemeriksaan(
  p_aktor bigint,
  p_laporan bigint,
  p_operasi text,
  p_target text,
  p_isu jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE
  s v_status_laporan;
  a awardee;
  detail jsonb;
  hasil_baru text;
  semua_bagian boolean;
  semua_keuangan boolean;
  ada_revisi boolean;
  catatan text;
  bagian_json jsonb;
  keuangan_json jsonb;
  bagian_wajib constant text[] := ARRAY[
    'keluarga','akademik','pengembangan','organisasi',
    'ruhiyah','prestasi','sosial','ringkasan'
  ];
BEGIN
  IF p_operasi NOT IN ('approve-report','revise-report','reject-report',
      'approve-section','revise-section','approve-finance','revise-finance')
    OR coalesce(btrim(p_target),'') = '' OR jsonb_typeof(p_isu) <> 'array' THEN
    RAISE EXCEPTION 'Pemeriksaan tidak valid' USING ERRCODE = '23514';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM akun_pengguna
    WHERE id_akun = p_aktor AND peran = 'koordinator' AND status_aktif
  ) THEN RAISE EXCEPTION 'Koordinator tidak aktif' USING ERRCODE = '42501'; END IF;
  IF p_operasi LIKE '%section' AND NOT p_target = ANY(bagian_wajib) THEN
    RAISE EXCEPTION 'Bagian laporan tidak dikenal' USING ERRCODE = '23514';
  END IF;
  SELECT * INTO s FROM v_status_laporan WHERE id_laporan_bulanan = p_laporan;
  SELECT aw.* INTO a FROM laporan_bulanan l JOIN awardee aw USING(id_awardee)
    WHERE l.id_laporan_bulanan = p_laporan FOR UPDATE OF l;
  IF NOT FOUND OR a.id_koordinator <> p_aktor OR s.nomor_pengajuan = 0 THEN
    RAISE EXCEPTION 'Laporan tidak berada dalam cakupan koordinator' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM verifikasi_laporan
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      AND tahap_verifikasi IN ('laz','kemenag')
  ) THEN
    RAISE EXCEPTION 'Pemeriksaan tidak dapat diedit karena tahap lanjutan sudah dimulai'
      USING ERRCODE = '23514';
  END IF;
  IF p_operasi LIKE '%finance' AND NOT EXISTS (
    SELECT 1 FROM pengajuan_berkas
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan AND id_berkas::text = p_target
    UNION ALL
    SELECT 1 FROM v_berkas_keuangan_aktif
    WHERE id_laporan_bulanan = p_laporan AND id_berkas::text = p_target
  ) THEN
    RAISE EXCEPTION 'Berkas tidak termasuk pengajuan aktif' USING ERRCODE = '23514';
  END IF;
  IF (p_operasi LIKE 'revise-%' OR p_operasi = 'reject-report') AND jsonb_array_length(p_isu) = 0 THEN
    RAISE EXCEPTION 'Catatan revisi wajib diisi' USING ERRCODE = '23514';
  END IF;

  INSERT INTO pemeriksaan_laporan_portal(id_laporan_bulanan, nomor_pengajuan, id_koordinator)
  VALUES (p_laporan, s.nomor_pengajuan, p_aktor)
  ON CONFLICT DO NOTHING;
  SELECT rincian INTO detail FROM pemeriksaan_laporan_portal
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      AND id_koordinator = p_aktor FOR UPDATE;

  IF p_operasi = 'approve-report' THEN
    SELECT jsonb_object_agg(bagian, jsonb_build_object('status','approved','issues','[]'::jsonb))
      INTO STRICT bagian_json FROM unnest(bagian_wajib) bagian;
    SELECT coalesce(jsonb_object_agg(doc_id, jsonb_build_object('status','approved','issues','[]'::jsonb)), '{}'::jsonb)
      INTO keuangan_json
    FROM (
      SELECT id_berkas::text AS doc_id FROM pengajuan_berkas
      WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      UNION
      SELECT id_berkas::text AS doc_id FROM v_berkas_keuangan_aktif
      WHERE id_laporan_bulanan = p_laporan
    ) semua_berkas;
    detail := jsonb_set(jsonb_set(detail, '{sections}', bagian_json, true), '{finance}', keuangan_json, true);
    detail := jsonb_set(detail, '{decision}', jsonb_build_object('status','approved','issues','[]'::jsonb), true);
    hasil_baru := 'disetujui';
    catatan := 'Laporan diterima oleh koordinator.';
  ELSIF p_operasi IN ('revise-report','reject-report') THEN
    SELECT coalesce(nullif(btrim(string_agg(DISTINCT value->>'reason', '; ')), ''), 'Perlu perbaikan sesuai catatan pemeriksaan koordinator.')
      INTO catatan FROM jsonb_array_elements(p_isu);
    hasil_baru := CASE WHEN p_operasi = 'reject-report' THEN 'ditolak' ELSE 'perlu_revisi' END;
    detail := jsonb_set(detail, '{decision}', jsonb_build_object(
      'status', CASE WHEN p_operasi = 'reject-report' THEN 'rejected' ELSE 'revision' END,
      'issues', p_isu), true);
  ELSE
    detail := detail - 'decision';
    detail := jsonb_set(
      detail,
      CASE WHEN p_operasi LIKE '%section' THEN ARRAY['sections', p_target] ELSE ARRAY['finance', p_target] END,
      jsonb_build_object(
        'status', CASE WHEN p_operasi LIKE 'approve-%' THEN 'approved' ELSE 'revision' END,
        'issues', p_isu
      ),
      true
    );
    SELECT EXISTS (
      SELECT 1 FROM jsonb_each(coalesce(detail->'sections','{}'::jsonb)) e WHERE e.value->>'status' = 'revision'
      UNION ALL
      SELECT 1 FROM jsonb_each(coalesce(detail->'finance','{}'::jsonb)) e WHERE e.value->>'status' = 'revision'
    ) INTO ada_revisi;
    SELECT NOT EXISTS (
      SELECT 1 FROM unnest(bagian_wajib) bagian
      WHERE detail#>>ARRAY['sections', bagian, 'status'] IS DISTINCT FROM 'approved'
    ) INTO semua_bagian;
    SELECT NOT EXISTS (
      SELECT 1 FROM (
        SELECT DISTINCT ON (b.jenis_dokumen) b.id_berkas
        FROM v_berkas_keuangan_aktif b
        WHERE b.id_laporan_bulanan = p_laporan
        ORDER BY b.jenis_dokumen, b.versi DESC
      ) aktif
      WHERE detail#>>ARRAY['finance', aktif.id_berkas::text, 'status'] IS DISTINCT FROM 'approved'
    ) INTO semua_keuangan;
    IF ada_revisi THEN
      hasil_baru := 'perlu_revisi';
      SELECT coalesce(nullif(btrim(string_agg(DISTINCT issue->>'reason', '; ')), ''), 'Perlu perbaikan sesuai catatan pemeriksaan koordinator.')
        INTO catatan
      FROM (
        SELECT jsonb_array_elements(coalesce(value->'issues','[]'::jsonb)) AS issue
        FROM jsonb_each(coalesce(detail->'sections','{}'::jsonb))
        UNION ALL
        SELECT jsonb_array_elements(coalesce(value->'issues','[]'::jsonb)) AS issue
        FROM jsonb_each(coalesce(detail->'finance','{}'::jsonb))
      ) daftar_isu;
    ELSIF semua_bagian AND semua_keuangan THEN
      hasil_baru := 'disetujui';
      catatan := 'Seluruh bagian laporan dan dokumen keuangan disetujui.';
    END IF;
  END IF;

  UPDATE pemeriksaan_laporan_portal SET rincian = detail, diperbarui_pada = waktu_sekarang()
  WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
    AND id_koordinator = p_aktor;

  PERFORM set_config('sim_bezakat.koreksi_koordinator', '1', true);
  IF hasil_baru IS NULL THEN
    DELETE FROM verifikasi_laporan
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      AND tahap_verifikasi = 'koordinator';
  ELSIF EXISTS (
    SELECT 1 FROM verifikasi_laporan
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      AND tahap_verifikasi = 'koordinator'
  ) THEN
    UPDATE verifikasi_laporan
    SET hasil_verifikasi = hasil_baru, catatan_verifikasi = catatan
    WHERE id_laporan_bulanan = p_laporan AND nomor_pengajuan = s.nomor_pengajuan
      AND tahap_verifikasi = 'koordinator';
  ELSE
    INSERT INTO verifikasi_laporan(
      id_laporan_bulanan, nomor_pengajuan, tahap_verifikasi, id_koordinator,
      hasil_verifikasi, catatan_verifikasi
    ) VALUES (p_laporan, s.nomor_pengajuan, 'koordinator', p_aktor, hasil_baru, catatan);
  END IF;
  RETURN detail;
END $$;

-- 5. Perbarui portal_ringkasan: sertakan allowanceReceived/allowanceConfirmedAt, allowanceReceipts, & accountPhoto.
CREATE OR REPLACE FUNCTION portal_ringkasan(p_aktor bigint) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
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
  SELECT a.id_awardee::text AS "ownerId", a.nama_lengkap AS "fullName",
    CASE WHEN a.id_awardee = p_aktor THEN a.tanggal_lahir END AS "birthDate",
    CASE WHEN a.id_awardee = p_aktor THEN a.jenis_kelamin END AS gender,
    CASE WHEN a.id_awardee = p_aktor THEN a.alamat_domisili END AS "domicileAddress",
    w.nama_wali AS "guardianName",
    CASE WHEN a.id_awardee = p_aktor THEN w.nomor_telepon END AS "guardianContact",
    CASE WHEN a.id_awardee = p_aktor THEN concat_ws(' · ', a.akun_ig, a.akun_tiktok, a.akun_fb, a.akun_x) END AS "socialMedia",
    pt.nama_kampus AS university, a.program_studi AS "studyProgram", a.nim AS "studentNumber",
    l.nama_laz AS sponsor, a.nomor_registrasi AS "registrationNumber", a.status_awardee AS "scholarshipStatus",
    (f.id_awardee IS NOT NULL) AS "hasPhoto",
    coalesce(f.nama_asli, '') AS "photoName",
    CASE WHEN f.id_awardee IS NOT NULL THEN floor(extract(epoch FROM f.diperbarui_pada))::bigint::text ELSE '' END AS "photoVersion"
  FROM scope a
  JOIN perguruan_tinggi pt USING(id_perguruan_tinggi)
  JOIN lembaga_penyantun l USING(id_lembaga)
  LEFT JOIN foto_profil_awardee f ON f.id_awardee = a.id_awardee
  LEFT JOIN LATERAL (SELECT * FROM kontak_wali k WHERE k.id_awardee = a.id_awardee ORDER BY nomor_urut_kontak LIMIT 1) w ON true
), academics AS (
  SELECT DISTINCT ON (r.id_riwayat_akademik) r.id_awardee::text AS "ownerId", r.semester_ke AS semester, a.ips, a.ipk_kumulatif AS gpa,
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
    kub.sudah_diterima AS "allowanceReceived",
    kub.dikonfirmasi_pada AS "allowanceConfirmedAt",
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
  LEFT JOIN konfirmasi_uang_bulanan kub
    ON kub.id_awardee = l.id_awardee AND kub.id_periode_monitoring = l.id_periode_monitoring
)
SELECT jsonb_build_object(
  'profiles', coalesce((SELECT jsonb_agg(to_jsonb(profiles)) FROM profiles), '[]'),
  'reports', coalesce((SELECT jsonb_agg(to_jsonb(reports) ORDER BY year DESC, month DESC) FROM reports), '[]'),
  'academics', coalesce((SELECT jsonb_agg(to_jsonb(academics) ORDER BY semester) FROM academics), '[]'),
  'allowanceReceipts', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'ownerId', k.id_awardee::text,
      'periodId', k.id_periode_monitoring::text,
      'month', pm.bulan,
      'year', pm.tahun_anggaran,
      'allowanceReceived', k.sudah_diterima,
      'confirmedAt', k.dikonfirmasi_pada
    ))
    FROM konfirmasi_uang_bulanan k
    JOIN scope s ON s.id_awardee = k.id_awardee
    JOIN periode_monitoring pm ON pm.id_periode_monitoring = k.id_periode_monitoring
  ), '[]'),
  'accountPhoto', (
    SELECT jsonb_build_object(
      'hasPhoto', (fa.id_akun IS NOT NULL OR fw.id_awardee IS NOT NULL),
      'photoName', coalesce(fa.nama_asli, fw.nama_asli, ''),
      'photoVersion', CASE
        WHEN fa.id_akun IS NOT NULL THEN floor(extract(epoch FROM fa.diperbarui_pada))::bigint::text
        WHEN fw.id_awardee IS NOT NULL THEN floor(extract(epoch FROM fw.diperbarui_pada))::bigint::text
        ELSE ''
      END
    )
    FROM actor u
    LEFT JOIN foto_profil_akun fa ON fa.id_akun = u.id_akun
    LEFT JOIN foto_profil_awardee fw ON fw.id_awardee = u.id_akun
  ),
  'activePeriod', (SELECT jsonb_build_object('month', bulan, 'year', tahun_anggaran) FROM periode_monitoring
    WHERE waktu_sekarang() >= tanggal_buka AND waktu_sekarang() < tanggal_tenggat_cutoff),
  'institution', (SELECT nama_laz FROM pengelola_lembaga_zakat JOIN lembaga_penyantun USING(id_lembaga)
    WHERE id_pengelola_laz = p_aktor))
$$;

REVOKE ALL ON FUNCTION portal_konfirmasi_uang_bulanan(bigint, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_konfirmasi_uang_bulanan(bigint, bigint) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_baca_profil_staf(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_baca_profil_staf(bigint) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_simpan_profil_staf(bigint, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_simpan_profil_staf(bigint, jsonb) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_simpan_foto_staf(bigint, text, text, bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_simpan_foto_staf(bigint, text, text, bytea) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_baca_foto_staf(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_baca_foto_staf(bigint) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_kirim_ulang_keuangan(bigint, bigint, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_kirim_ulang_keuangan(bigint, bigint, text) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_simpan_pemeriksaan(bigint, bigint, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_simpan_pemeriksaan(bigint, bigint, text, text, jsonb) TO sim_bezakat_app;
REVOKE ALL ON FUNCTION portal_ringkasan(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_ringkasan(bigint) TO sim_bezakat_app;

INSERT INTO schema_version(version) VALUES (19);
COMMIT;
