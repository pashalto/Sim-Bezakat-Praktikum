<?php
declare(strict_types=1);

function confirm_allowance(array $user, array $input): array {
    if ($user['role'] !== 'awardee') throw new PortalError(403, 'Hanya awardee dapat mengonfirmasi penerimaan uang bulanannya.');
    if (array_keys($input) !== ['periodId'] || !is_string($input['periodId']) ||
        !preg_match('/^-?[1-9][0-9]{0,17}$/D', $input['periodId'])) {
        throw new PortalError(422, 'Periode konfirmasi tidak valid.');
    }
    try {
        // Pemilik selalu berasal dari current_user(), tidak dari permintaan browser.
        $receipt = sql_json('SELECT sim_bezakat.portal_konfirmasi_uang_bulanan(?::bigint,?::bigint) AS receipt',
            [$user['id'], $input['periodId']], 'receipt');
    } catch (PDOException $error) {
        throw match ($error->errorInfo[0] ?? (string)$error->getCode()) {
            '42883' => new PortalError(503, 'Konfirmasi belum disimpan. Administrator perlu menerapkan migrasi database 019 dan 020.'),
            '22023' => new PortalError(422, 'Periode konfirmasi tidak ditemukan.'),
            '23514' => new PortalError(409, 'Periode konfirmasi belum tersedia atau tidak dapat dikonfirmasi oleh akun ini.'),
            default => $error,
        };
    }
    if (!is_array($receipt) || ($receipt['periodId'] ?? null) !== $input['periodId'] ||
        ($receipt['allowanceReceived'] ?? null) !== true || empty($receipt['confirmedAt'])) {
        throw new PortalError(503, 'Database belum mengembalikan bukti penyimpanan konfirmasi. Muat ulang lalu coba kembali.');
    }
    return $receipt;
}
