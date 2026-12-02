<?php
declare(strict_types=1);
define('NO_SESSION', true);
require dirname(__DIR__).'/app/bootstrap.php';
function allowance_check(bool $ok, string $label): void {
    if (!$ok) throw new RuntimeException('FAIL '.$label);
    echo 'PASS '.$label."\n";
}
foreach ([[], ['periodId'=>null], ['periodId'=>[]], ['periodId'=>1], ['periodId'=>'0'],
    ['periodId'=>'1;SELECT 1'], ['periodId'=>'1','ownerId'=>'2']] as $input) {
    $rejected=false;
    try { confirm_allowance(['id'=>'-101','role'=>'awardee'], $input); }
    catch (PortalError $e) { $rejected=$e->status===422; }
    allowance_check($rejected, 'invalid receipt rejected before database access');
}
try { confirm_allowance(['id'=>'-2','role'=>'coordinator'], ['periodId'=>'-1']); $rejected=false; }
catch (PortalError $e) { $rejected=$e->status===403; }
allowance_check($rejected, 'staff cannot confirm for an awardee');
$_SESSION['receipt']['-101:-1']=true;
$period=['id'=>'-1','ownerId'=>'-101','month'=>11,'year'=>2026,'allowanceReceived'=>null];
allowance_check(!view_context('AllowanceConfirmationCard',['period'=>$period])['confirmed'], 'obsolete session flag cannot fake database confirmation');
$period['allowanceReceived']=true;
allowance_check(view_context('AllowanceConfirmationCard',['period'=>$period])['confirmed'], 'database confirmation is displayed');
$period['id']='-2'; $period['allowanceReceived']=null;
allowance_check(!view_context('AllowanceConfirmationCard',['period'=>$period])['confirmed'], 'another period starts unconfirmed');
allowance_check(view_context('AllowanceConfirmationCard',[])['locked'], 'no monitoring period keeps confirmation disabled');
