<?php
declare(strict_types=1);
define('NO_SESSION', true);
require dirname(__DIR__).'/app/bootstrap.php';
require ROOT.'/app/profile.php';
set_error_handler(static function(int $severity,string $message,string $file,int $line): never {
    throw new ErrorException($message,0,$severity,$file,$line);
});
$checks = 0;
function profile_check(bool $result, string $label): void {
    global $checks;
    if (!$result) throw new RuntimeException('FAIL '.$label);
    $checks++;
    echo 'PASS '.$label.PHP_EOL;
}
function profile_rejected(array $input): bool {
    try { validate_profile($input); return false; } catch (PortalError $e) { return $e->status === 422; }
}
$valid = [
    'fullName'=>"Ayu O'Contoh", 'birthPlace'=>'Bogor', 'birthDate'=>'2005-01-01', 'gender'=>'P',
    'identityAddress'=>'', 'domicileType'=>'Kos', 'domicileAddress'=>'Alamat fiktif',
    'guardianName'=>'Wali Contoh', 'guardianContact'=>'+62 000', 'phone'=>'000',
    'instagram'=>'@contoh', 'tiktok'=>'', 'facebook'=>'', 'twitter'=>'',
    'universityId'=>'-1', 'sponsorId'=>'-1', 'studyProgram'=>'Statistika', 'studentNumber'=>'UJI-55', 'studyLevel'=>'S1',
    'profileVersion'=>'0',
];
profile_check(validate_profile($valid) === $valid, 'valid profile and apostrophe preserved');
profile_check(validate_profile(array_replace($valid,['fullName'=>'  Ayu Contoh  ']))['fullName'] === 'Ayu Contoh', 'whitespace normalized');
profile_check(validate_profile(array_replace($valid,['instagram'=>'']))['instagram'] === '', 'optional social field can be cleared');
foreach (['ownerId','id_akun','role','gpaValue','sponsor','registrationNumber','id_koordinator'] as $key) {
    profile_check(profile_rejected($valid+[$key=>'other']), 'server-owned '.$key.' rejected');
}
foreach (['fullName'=>' ', 'guardianContact'=>'', 'domicileAddress'=>'', 'birthDate'=>'2025-02-29',
    'gender'=>'X', 'universityId'=>'0', 'sponsorId'=>'0', 'profileVersion'=>'-1', 'studentNumber'=>str_repeat('A',101)] as $key=>$value) {
    profile_check(profile_rejected(array_replace($valid,[$key=>$value])), 'invalid '.$key.' rejected');
}
profile_check(profile_rejected(array_replace($valid,['birthDate'=>(new DateTimeImmutable('tomorrow'))->format('Y-m-d')])), 'future birth date rejected');
profile_check(profile_rejected(array_replace($valid,['fullName'=>['Ayu']])), 'non-string rejected');
profile_check(profile_rejected(array_replace($valid,['fullName'=>"Ayu\0Contoh"])), 'control characters rejected');
$missing = $valid; unset($missing['twitter']);
profile_check(profile_rejected($missing), 'incomplete request rejected');
try { save_profile(['id'=>'-2','role'=>'coordinator'], $valid); profile_check(false,'staff denied'); }
catch (PortalError $e) { profile_check($e->status === 403, 'staff cannot write awardee profile'); }

$profile = profile_from(['ownerId'=>'-101','fullName'=>'<script>alert(1)</script>',
    'university'=>'Kampus Contoh','studyProgram'=>'Statistika','registrationNumber'=>'BZI-251-0000055'] + $valid);
$html = view('ProfilePage', ['profile'=>$profile,'connected'=>true])->value;
libxml_use_internal_errors(true);
$dom = new DOMDocument(); $dom->loadHTML('<?xml encoding="UTF-8">'.$html);
libxml_clear_errors();
$xpath = new DOMXPath($dom);
profile_check($xpath->query('//form[@data-profile-form]//fieldset[@disabled]')->length === 0, 'connected profile form enabled');
profile_check($xpath->query('//form[@data-profile-form]//button[@type="submit" and not(@disabled)]')->length === 1, 'save button enabled');
profile_check($xpath->query('//form[@data-profile-form]//*[@name]')->length === count($valid), 'all editable fields submitted');
profile_check(!str_contains($html,'<script>alert(1)</script>'), 'profile text escaped');
profile_check($xpath->query('//input[@readonly and @name]')->length === 0, 'verified and administrative fields excluded from request');
profile_check($xpath->query('//input[@data-photo-input]')->length === 1, 'photo upload preserved');
$catalog = university_catalog();
profile_check(count($catalog) === 20, 'official catalog contains 20 universities');
$migrationSql = file_get_contents(ROOT.'/database/migrations/015_universities_list.sql');
$allInSql = true;
foreach ($catalog as $campus) {
    if (!str_contains($migrationSql, "'".$campus['code']."'") || !str_contains($migrationSql, "'".$campus['name']."'")) {
        $allInSql = false;
        break;
    }
}
profile_check($allInSql, 'migration 015 matches all 20 PHP catalog universities');

$dbOptions = array_map(static fn($campus, $i) => ['id' => (string)($i + 1), 'name' => $campus['name']], $catalog, array_keys($catalog));
$connectedWithMigration = profile_from(['ownerId'=>'-101','fullName'=>'Ayu Contoh','university'=>'Universitas Indonesia',
    'universityId'=>'9','universityOptions'=>$dbOptions,'studyProgram'=>'Statistika','registrationNumber'=>'BZI-251-0000055'] + $valid);
$htmlMigrated = view('ProfilePage', ['profile'=>$connectedWithMigration,'connected'=>true])->value;
$domMigrated = new DOMDocument(); $domMigrated->loadHTML('<?xml encoding="UTF-8">'.$htmlMigrated);
$xpathMigrated = new DOMXPath($domMigrated);
profile_check($xpathMigrated->query('//select[@name="universityId"]/option[not(@disabled)]')->length === 20, 'all 20 universities selectable after migration 015');
profile_check($xpathMigrated->query('//select[@name="universityId"]/option[@disabled]')->length === 0, 'no disabled university options after migration 015');
profile_check(!str_contains($htmlMigrated, 'migrasi database 015'), 'no pending migration notice after migration 015');

$pendingProfile = profile_from(['ownerId'=>'-101','fullName'=>'Ayu Contoh','university'=>'Universitas Contoh Nusantara',
    'universityId'=>'-1','universityOptions'=>[['id'=>'-1','name'=>'Universitas Contoh Nusantara']],
    'studyProgram'=>'Statistika','registrationNumber'=>'BZI-251-0000055'] + $valid);
$htmlPending = view('ProfilePage', ['profile'=>$pendingProfile,'connected'=>true])->value;
$domPending = new DOMDocument(); $domPending->loadHTML('<?xml encoding="UTF-8">'.$htmlPending);
$xpathPending = new DOMXPath($domPending);
profile_check($xpathPending->query('//select[@name="universityId"]/option[not(@disabled)]')->length === 1, 'pending migration keeps existing DB campus selectable');
profile_check($xpathPending->query('//select[@name="universityId"]/option[@disabled]')->length === 20, 'pending migration previews 20 catalog campuses as disabled');
profile_check(str_contains($htmlPending, 'migrasi database 015'), 'pending migration notice shown before migration 015');

$GLOBALS['preview'] = true;
$htmlPreview = view('ProfilePage',['profile'=>$profile])->value;
profile_check(str_contains($htmlPreview,'<fieldset disabled'), 'preview remains read-only');
profile_check(str_contains($htmlPreview,'Institut Teknologi Bandung (ITB)') && str_contains($htmlPreview,'Universitas Islam Negeri Walisongo Semarang'), 'preview renders full university list');
profile_check(str_contains($htmlPreview,'BAZNAS') && str_contains($htmlPreview,'LAZ ZIS INDOSAT'), 'preview renders full official LAZ list');
$GLOBALS['preview'] = false;

$lazCatalog = sponsor_catalog();
profile_check(count($lazCatalog) === 19, 'official LAZ catalog contains 19 institutions');
$mig018 = file_get_contents(ROOT.'/database/migrations/018_export_identity_and_laz_catalog.sql');
$allLazInSql = true;
foreach ($lazCatalog as $laz) {
    if (!str_contains($mig018, "'".$laz['code']."'") || !str_contains($mig018, "'".$laz['name']."'")) {
        $allLazInSql = false;
        break;
    }
}
profile_check($allLazInSql, 'migration 018 matches all 19 PHP catalog LAZ institutions');

$lazDbOptions = array_map(static fn($laz, $i) => ['id' => (string)($i + 1), 'name' => $laz['name']], $lazCatalog, array_keys($lazCatalog));
$profileWithLaz = profile_from(['ownerId'=>'-101','fullName'=>'Ayu Contoh','university'=>'Universitas Indonesia',
    'universityId'=>'9','universityOptions'=>$dbOptions,'sponsor'=>'BAZNAS','sponsorId'=>'1','sponsorOptions'=>$lazDbOptions,
    'studyProgram'=>'Statistika','registrationNumber'=>'BZI-251-0000055'] + $valid);
$htmlLaz = view('ProfilePage', ['profile'=>$profileWithLaz,'connected'=>true])->value;
$domLaz = new DOMDocument(); $domLaz->loadHTML('<?xml encoding="UTF-8">'.$htmlLaz);
$xpathLaz = new DOMXPath($domLaz);
profile_check($xpathLaz->query('//select[@name="sponsorId"]/option[not(@disabled)]')->length === 19, 'all 19 official LAZ selectable after migration 018');
profile_check($xpathLaz->query('//select[@name="sponsorId"]/option[@disabled]')->length === 0, 'no disabled LAZ options after migration 018');

$exportPeriod = [
    'id'=>'1','ownerId'=>'-101','month'=>11,'year'=>2026,'reportStatus'=>'submitted','submittedAt'=>'2026-12-01T10:00:00+07:00',
    'allowanceReceived'=>true,'allowanceConfirmedAt'=>'2026-12-01T11:30:00+07:00',
    'answers'=>['executive_summary'=>'Ringkasan uji','organization_evidence'=>''],
    'activities'=>[['id'=>'a1','name'=>'Panitia Zakat','type'=>'Sosial','role'=>'Ketua','description'=>'Uraian','evidence'=>'']],
    'evidenceImages'=>[
        ['id'=>'501','fieldKey'=>'organization_evidence','name'=>'kegiatan-1.jpg','mime'=>'image/jpeg','size'=>12000],
        ['id'=>'502','fieldKey'=>'activity:a1','name'=>'panitia-2.png','mime'=>'image/png','size'=>15000],
    ],
    'financeDocuments'=>[],'sectionReviews'=>[],'reviewHistory'=>[],'profileSnapshot'=>null,
];
$exportProfile = profile_from([
    'ownerId'=>'-101','fullName'=>'Ayu Contoh','birthPlace'=>'Bogor','birthDate'=>'2005-01-01','gender'=>'P',
    'identityAddress'=>'Jl. KTP No. 1 Bogor','domicileType'=>'Kos','domicileAddress'=>'Jl. Domisili No. 2 Depok',
    'guardianName'=>'Budi Wali','guardianContact'=>'081234567890','socialMedia'=>'IG: @ayu · TikTok: @ayutk',
    'university'=>'Universitas Indonesia','studyProgram'=>'Statistika','studentNumber'=>'2025001',
    'registrationNumber'=>'BZI-251-0000055','sponsor'=>'LAZ Dompet Dhuafa Republika','scholarshipStatus'=>'aktif',
]);
$exportHtml = view('Export', ['period'=>$exportPeriod, 'profile'=>$exportProfile])->value;
foreach (['Bogor, 1 Januari 2005','Perempuan','Jl. KTP No. 1 Bogor','Kos','Jl. Domisili No. 2 Depok','Budi Wali','081234567890','IG: @ayu','Universitas Indonesia','LAZ Dompet Dhuafa Republika','Sudah diterima (Periode November 2026)','LAMPIRAN FOTO DOKUMENTASI','kegiatan-1.jpg','panitia-2.png','break-inside:avoid','page-break-inside:avoid'] as $needle) {
    profile_check(str_contains($exportHtml, $needle), 'export PDF contains '.$needle);
}

$allowanceHtml = view('AllowanceConfirmationCard', ['period'=>['id'=>'-1','ownerId'=>'-101','month'=>11,'year'=>2026,'allowanceReceived'=>null]])->value;
profile_check(str_contains($allowanceHtml, 'November 2026') && !str_contains($allowanceHtml, 'Oktober 2026'), 'allowance confirmation card syncs to active month November 2026');
profile_check(str_contains($allowanceHtml, 'data-receipt-period="-1"'), 'allowance confirmation dialog carries exact period id');

$staffValid = ['fullName'=>'Nadia Pembina','region'=>'Jawa Barat','phone'=>'081299990000','email'=>'NADIA@EXAMPLE.ID'];
$staffClean = validate_staff_profile($staffValid);
profile_check($staffClean['email'] === 'nadia@example.id', 'staff email normalized to lowercase');
foreach ([['fullName'=>''],['region'=>''],['phone'=>''],['email'=>'bukan-email'],['extra'=>'x']] as $badStaff) {
    $rejected = false;
    try { validate_staff_profile(array_replace($staffValid, $badStaff)); } catch (PortalError $e) { $rejected = $e->status === 422; }
    profile_check($rejected, 'invalid staff profile rejected for '.implode(',', array_keys($badStaff)));
}

$coordAccount = ['id'=>'10','username'=>'BZI-251-0000001','name'=>'Nadia Pembina','role'=>'coordinator','roleLabel'=>'Koordinator Beasiswa','scope'=>['2','3'],'institution'=>null,'photoUrl'=>'/api.php?action=profile-photo&raw=1&v=12'];
$staffPageHtml = view('StaffAccountPage', ['account'=>$coordAccount,'staffProfile'=>$staffClean + ['code'=>'KOOR-01','photoName'=>'nadia.jpg']])->value;
foreach (['data-staff-profile-form','data-photo-input','data-own-avatar','name="fullName"','name="region"','name="phone"','name="email"','Simpan Perubahan'] as $needle) {
    profile_check(str_contains($staffPageHtml, $needle), 'StaffAccountPage contains '.$needle);
}

$_GET['edit'] = '1';
$detailHtml = view('StaffPeriodDetail', [
    'account'=>$coordAccount,
    'period'=>array_merge($exportPeriod, ['reportStatus'=>'revision','reportId'=>'100']),
    'profile'=>$exportProfile,
    'connected'=>true,
    'persistReview'=>true,
])->value;
unset($_GET['edit']);
profile_check(str_contains($detailHtml, 'data-action="finish-edit"'), 'StaffPeriodDetail uses finish-edit action when editing');
echo $checks.' profile checks passed'.PHP_EOL;
