-- Lanjutan 019: validasi periode di database, termasuk pengiriman ulang setelah tenggat.
-- Tidak mengubah data konfirmasi lama, relasi binaan, nilai akademik, atau pembayaran.
BEGIN;
SET LOCAL search_path = sim_bezakat, pg_catalog;
DO $$ BEGIN
  IF current_database() <> 'sim_bezakat_dev' OR current_user <> 'sim_bezakat_migrator'
     OR (SELECT max(version) FROM schema_version) IS DISTINCT FROM 19 THEN
    RAISE EXCEPTION 'Memerlukan sim_bezakat_dev versi 19 dan role migrator';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION portal_konfirmasi_uang_bulanan(p_aktor bigint, p_periode bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, sim_bezakat, pg_temp AS $$
DECLARE periode periode_monitoring; waktu_konfirmasi timestamptz; sekarang timestamptz := waktu_sekarang();
BEGIN
  PERFORM 1 FROM akun_pengguna u JOIN awardee a ON a.id_awardee = u.id_akun
    WHERE u.id_akun = p_aktor AND u.peran = 'awardee' AND u.status_aktif
    FOR KEY SHARE OF u, a;
  IF NOT FOUND THEN RAISE EXCEPTION 'Akses ditolak' USING ERRCODE = '42501'; END IF;
  SELECT * INTO periode FROM periode_monitoring WHERE id_periode_monitoring = p_periode;
  IF NOT FOUND THEN RAISE EXCEPTION 'Periode tidak ditemukan' USING ERRCODE = '22023'; END IF;

  -- Tetap izinkan konfirmasi terlambat untuk laporan sendiri sesuai aturan 019.
  -- Laporan draf tidak membuka konfirmasi untuk periode yang belum dimulai.
  IF sekarang < periode.tanggal_buka OR NOT (
    sekarang < periode.tanggal_tenggat_cutoff
    OR EXISTS (SELECT 1 FROM laporan_bulanan WHERE id_awardee = p_aktor AND id_periode_monitoring = p_periode)
    OR EXISTS (SELECT 1 FROM konfirmasi_uang_bulanan WHERE id_awardee = p_aktor AND id_periode_monitoring = p_periode)
  ) THEN RAISE EXCEPTION 'Periode konfirmasi belum tersedia atau sudah berakhir' USING ERRCODE = '23514'; END IF;

  INSERT INTO konfirmasi_uang_bulanan(id_awardee, id_periode_monitoring, sudah_diterima, dikonfirmasi_pada)
  VALUES (p_aktor, p_periode, true, sekarang)
  ON CONFLICT (id_awardee, id_periode_monitoring) DO UPDATE
    SET sudah_diterima = true
  RETURNING dikonfirmasi_pada INTO waktu_konfirmasi;
  RETURN jsonb_build_object('periodId', periode.id_periode_monitoring::text,
    'month', periode.bulan, 'year', periode.tahun_anggaran,
    'allowanceReceived', true, 'confirmedAt', waktu_konfirmasi);
END $$;
REVOKE ALL ON FUNCTION portal_konfirmasi_uang_bulanan(bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal_konfirmasi_uang_bulanan(bigint,bigint) TO sim_bezakat_app;
INSERT INTO schema_version(version) VALUES (20);
COMMIT;
