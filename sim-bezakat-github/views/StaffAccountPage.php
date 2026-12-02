<?php
declare(strict_types=1);
$account = $props['account'] ?? null;
$staffProfile = is_array($props['staffProfile'] ?? null) ? $props['staffProfile'] : [];
$preview = !empty($GLOBALS['preview']);
$isCoordinator = (string)jget($account, 'role') === 'coordinator';
$fullName = trim((string)($staffProfile['fullName'] ?? jget($account, 'name') ?? ''));
$region = trim((string)($staffProfile['region'] ?? ''));
$phone = trim((string)($staffProfile['phone'] ?? ''));
$email = trim((string)($staffProfile['email'] ?? ''));
$code = trim((string)($staffProfile['code'] ?? ''));
$photoName = trim((string)($staffProfile['photoName'] ?? jget($account, 'photoName') ?? ''));
$photoUrl = safe_photo_url((string)(jget($account, 'photoUrl') ?? ''));
$saved = ($_GET['saved'] ?? '') === '1';

extract(view_context('StaffAccountPage', get_defined_vars()), EXTR_OVERWRITE);
ob_start(); ?>
<?=view('PageHeading', [
    'eyebrow' => 'Akun',
    'title' => 'Profil Saya',
    'description' => $isCoordinator ? 'Kelola informasi profil dan foto koordinator beasiswa.' : 'Informasi akun yang sedang digunakan.',
])?>
<div class="grid max-w-4xl gap-6 xl:grid-cols-[20rem_1fr]">
  <section class="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
    <div class="flex flex-col items-center text-center">
      <span data-own-avatar="Foto <?=h($fullName)?>" class="grid h-28 w-28 place-items-center overflow-hidden rounded-full border-2 border-emerald-200 bg-gradient-to-br from-emerald-100 to-amber-50 text-2xl font-extrabold text-emerald-800">
        <?php if ($photoUrl !== ''): ?>
          <img src="<?=h($photoUrl)?>" alt="Foto <?=h($fullName)?>" class="h-full w-full object-cover">
        <?php else: ?>
          <?=h(helper('initials', $fullName))?>
        <?php endif ?>
      </span>
      <h2 class="mt-4 text-base font-extrabold text-slate-900"><?=h($fullName)?></h2>
      <p class="mt-1 text-xs font-semibold text-emerald-700"><?=h(jget($account, 'roleLabel'))?></p>
      <p data-photo-name class="mt-2 break-all text-[10px] text-slate-400"><?=h($photoName !== '' ? $photoName : 'Belum ada foto profil')?></p>
      <?php if ($isCoordinator): ?>
      <label class="mt-4 inline-flex cursor-pointer items-center gap-2 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-2.5 text-xs font-extrabold text-emerald-800 hover:bg-emerald-100">
        <?=view('Icon', ['name' => 'upload', 'class' => 'h-4 w-4'])?>
        <span>Ubah foto profil</span>
        <input type="file" data-photo-input accept="image/png,image/jpeg,image/webp" class="sr-only" <?=$preview ? 'disabled' : ''?>>
      </label>
      <p class="mt-2 text-[10px] text-slate-400">PNG, JPG, atau WebP · Maksimal 2 MiB</p>
      <p data-photo-status role="status" class="mt-2 text-xs font-semibold text-emerald-800"></p>
      <?php endif ?>
    </div>
    <dl class="mt-6 space-y-3 border-t border-slate-100 pt-5 text-xs">
      <div class="flex items-center justify-between gap-2">
        <dt class="text-slate-500">ID beasiswa</dt>
        <dd class="font-extrabold text-slate-800"><?=h(jget($account, 'username'))?></dd>
      </div>
      <?php if ($code !== ''): ?>
      <div class="flex items-center justify-between gap-2">
        <dt class="text-slate-500">Kode koordinator</dt>
        <dd class="font-extrabold text-slate-800"><?=h($code)?></dd>
      </div>
      <?php endif ?>
      <div class="flex items-center justify-between gap-2">
        <dt class="text-slate-500">Peran</dt>
        <dd class="font-extrabold text-slate-800"><?=h(jget($account, 'roleLabel'))?></dd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <dt class="text-slate-500">Lembaga</dt>
        <dd class="font-extrabold text-slate-800"><?=h(jget($account, 'institution') ?? (jget($account, 'role') === 'ministry' ? 'Kementerian Agama' : '—'))?></dd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <dt class="text-slate-500">Awardee binaan</dt>
        <dd class="font-extrabold text-slate-800"><?=h((string)(jlen(jget($account, 'scope')) ?? 0))?></dd>
      </div>
    </dl>
  </section>

  <?php if ($isCoordinator): ?>
  <section class="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
    <h3 class="text-base font-extrabold text-slate-900">Edit Data Profil Koordinator</h3>
    <p class="mt-1 text-xs text-slate-500">Perubahan nama dan kontak akan langsung diperbarui pada header, sidebar, dan akun koordinator Anda.</p>
    <?php if ($saved): ?>
    <p role="status" class="mt-4 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-xs font-bold text-emerald-800">Profil koordinator berhasil diperbarui.</p>
    <?php endif ?>
    <form data-staff-profile-form class="mt-5">
      <fieldset class="space-y-4">
        <div>
          <label for="staff-full-name" class="block text-xs font-extrabold text-slate-700">Nama lengkap <span class="text-rose-600">*</span></label>
          <input id="staff-full-name" name="fullName" type="text" required maxlength="150" value="<?=h($fullName)?>" class="form-input mt-2" placeholder="Nama lengkap koordinator">
        </div>
        <div>
          <label for="staff-region" class="block text-xs font-extrabold text-slate-700">Wilayah binaan <span class="text-rose-600">*</span></label>
          <input id="staff-region" name="region" type="text" required maxlength="150" value="<?=h($region)?>" class="form-input mt-2" placeholder="Contoh: Jawa Barat / DKI Jakarta">
        </div>
        <div class="grid gap-4 sm:grid-cols-2">
          <div>
            <label for="staff-phone" class="block text-xs font-extrabold text-slate-700">Nomor telepon / WhatsApp <span class="text-rose-600">*</span></label>
            <input id="staff-phone" name="phone" type="tel" required maxlength="40" value="<?=h($phone)?>" class="form-input mt-2" placeholder="08xxxxxxxxxx">
          </div>
          <div>
            <label for="staff-email" class="block text-xs font-extrabold text-slate-700">Email kontak</label>
            <input id="staff-email" name="email" type="email" maxlength="160" value="<?=h($email)?>" class="form-input mt-2" placeholder="nama@contoh.id">
          </div>
        </div>
      </fieldset>
      <div class="mt-6 flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-5">
        <p data-staff-profile-status role="status" class="text-xs font-semibold text-slate-600"></p>
        <button type="submit" class="rounded-xl bg-emerald-800 px-5 py-3 text-xs font-extrabold text-white shadow-lg shadow-emerald-200 hover:bg-emerald-900 disabled:opacity-50">Simpan Perubahan</button>
      </div>
    </form>
  </section>
  <?php else: ?>
  <section class="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
    <h3 class="text-base font-extrabold text-slate-900">Informasi Akun</h3>
    <dl class="mt-5 grid gap-4 sm:grid-cols-2">
      <?=view('Info', ['label' => 'ID beasiswa', 'value' => jget($account, 'username')])?>
      <?=view('Info', ['label' => 'Peran', 'value' => jget($account, 'roleLabel')])?>
      <?=view('Info', ['label' => 'Lembaga', 'value' => jget($account, 'institution') ?? (jget($account, 'role') === 'ministry' ? 'Kementerian Agama' : '—')])?>
      <?=view('Info', ['label' => 'Jumlah awardee dalam cakupan', 'value' => (string)(jlen(jget($account, 'scope')) ?? 0)])?>
    </dl>
  </section>
  <?php endif ?>
</div>
<?php return new Html(ob_get_clean());
