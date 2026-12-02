[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^ep-[a-z0-9-]+\.[a-z0-9.-]+\.neon\.tech$')]
    [string]$NeonHost,
    [Parameter(Mandatory=$true)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$SslRootCert,
    [string]$PsqlPath = 'C:\Program Files\PostgreSQL\18\bin\psql.exe'
)
$ErrorActionPreference = 'Stop'
if ($NeonHost -match '-pooler\.') { throw 'Gunakan host DIRECT Neon untuk migrasi, bukan pooler.' }
if (!(Test-Path -LiteralPath $PsqlPath -PathType Leaf)) { throw 'psql tidak ditemukan. Isi parameter -PsqlPath sesuai instalasi PostgreSQL.' }
$migrationDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'database\migrations'
$oldSslMode = $env:PGSSLMODE
$oldSslRoot = $env:PGSSLROOTCERT
try {
    $env:PGSSLMODE = 'verify-full'
    $env:PGSSLROOTCERT = (Resolve-Path -LiteralPath $SslRootCert).Path
    $psqlArgs = @('-X','-W','-h',$NeonHost,'-p','5432','-d','sim_bezakat_dev',
        '-U','sim_bezakat_migrator','-v','ON_ERROR_STOP=1')
    # -W meminta password tanpa menampilkannya. Tidak memakai password pada URL/argumen.
    $target = & $PsqlPath @psqlArgs -qAt -c "SELECT json_build_object('database',current_database(),'role',current_user,'version',(SELECT max(version) FROM sim_bezakat.schema_version));"
    if ($LASTEXITCODE -ne 0) { throw 'Pemeriksaan target gagal. Tidak ada migrasi dijalankan.' }
    $meta = ($target -join '') | ConvertFrom-Json
    if ($meta.database -cne 'sim_bezakat_dev' -or $meta.role -cne 'sim_bezakat_migrator' -or $meta.version -notin @(18,19,20)) {
        throw 'Target atau versi tidak sesuai. Perlu sim_bezakat_dev, role migrator, versi 18/19/20.'
    }
    Write-Host ('Target terverifikasi: sim_bezakat_dev, sim_bezakat_migrator, versi ' + $meta.version)
    if ($meta.version -eq 18) {
        & $PsqlPath @psqlArgs -f (Join-Path $migrationDir '019_reviews_allowance_staff_profile_and_finance_resubmit.sql')
        if ($LASTEXITCODE -ne 0) { throw 'Migrasi 019 gagal. Hentikan; jangan jalankan seed atau reset.' }
    }
    if ($meta.version -lt 20) {
        & $PsqlPath @psqlArgs -f (Join-Path $migrationDir '020_allowance_confirmation_guard.sql')
        if ($LASTEXITCODE -ne 0) { throw 'Migrasi 020 gagal. Jika versi sudah 19, jalankan kembali skrip ini setelah penyebabnya diperbaiki; 019 akan dilewati.' }
    }
    $verifySql = @"
SELECT json_build_object('version',(SELECT max(version) FROM sim_bezakat.schema_version),
'confirm',has_function_privilege('sim_bezakat_app','sim_bezakat.portal_konfirmasi_uang_bulanan(bigint,bigint)','EXECUTE'),
'profile',has_function_privilege('sim_bezakat_app','sim_bezakat.portal_simpan_profil_staf(bigint,jsonb)','EXECUTE'),
'readProfile',has_function_privilege('sim_bezakat_app','sim_bezakat.portal_baca_profil_staf(bigint)','EXECUTE'),
'photo',has_function_privilege('sim_bezakat_app','sim_bezakat.portal_simpan_foto_staf(bigint,text,text,bytea)','EXECUTE'),
'readPhoto',has_function_privilege('sim_bezakat_app','sim_bezakat.portal_baca_foto_staf(bigint)','EXECUTE'),
'receiptDirectAccess',has_table_privilege('sim_bezakat_app','sim_bezakat.konfirmasi_uang_bulanan','SELECT') OR has_table_privilege('sim_bezakat_app','sim_bezakat.konfirmasi_uang_bulanan','INSERT'),
'photoDirectAccess',has_table_privilege('sim_bezakat_app','sim_bezakat.foto_profil_akun','SELECT') OR has_table_privilege('sim_bezakat_app','sim_bezakat.foto_profil_akun','INSERT'));
"@
    $verification = & $PsqlPath @psqlArgs -qAt -c $verifySql
    if ($LASTEXITCODE -ne 0) { throw 'Verifikasi akhir gagal. Jangan deploy dahulu.' }
    $result = ($verification -join '') | ConvertFrom-Json
    if ($result.version -ne 20 -or !$result.confirm -or !$result.profile -or !$result.readProfile -or !$result.photo -or !$result.readPhoto -or $result.receiptDirectAccess -or $result.photoDirectAccess) {
        throw 'Versi/hak akses belum sesuai. Jangan deploy dahulu.'
    }
    Write-Host 'Skema versi 20 dan hak fungsi aplikasi sudah sesuai; tabel privat tetap tertutup.'
} finally {
    $env:PGSSLMODE = $oldSslMode
    $env:PGSSLROOTCERT = $oldSslRoot
}
