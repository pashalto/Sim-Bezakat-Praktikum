<?php
declare(strict_types=1);
define('NO_SESSION',true);
require dirname(__DIR__).'/app/bootstrap.php';
require dirname(__DIR__).'/app/finance.php';
$checks=0;
function finance_check(bool $ok,string $label): void {global $checks;if(!$ok)throw new RuntimeException($label);$checks++;echo "PASS $label\n";}
$valid=['periodId'=>'-1','category'=>'current','documentId'=>'9007199254740993'];
finance_check(finance_delete_input($valid)===$valid,'bigint document ID stays string');
foreach ([['ownerId'=>'other'],['category'=>'other'],['documentId'=>1],['documentId'=>'1 OR 1=1'],['periodId'=>null]] as $change) {
 $rejected=false;try {finance_delete_input(array_replace($valid,$change));}catch(PortalError $e){$rejected=$e->status===422;}
 finance_check($rejected,'reject invalid deletion '.json_encode(array_keys($change)));
}
$rejected=false;try{finance_delete(['role'=>'coordinator']);}catch(PortalError $e){$rejected=$e->status===403;}
finance_check($rejected,'coordinator cannot delete awardee documents');

$resubmitValid=['periodId'=>'-1','revisionNote'=>'LPJ sudah diperbaiki'];
finance_check(finance_resubmit_input($resubmitValid)===$resubmitValid,'valid finance resubmit payload passes');
finance_check(finance_resubmit_input(['periodId'=>'-1'])['revisionNote']==='','optional finance resubmit note defaults to empty string');
foreach ([['periodId'=>'abc'],['periodId'=>'-1','extra'=>'x'],['periodId'=>'-1','revisionNote'=>str_repeat('a',2001)]] as $bad) {
 $rejected=false;try{finance_resubmit_input($bad);}catch(PortalError $e){$rejected=$e->status===422;}
 finance_check($rejected,'reject invalid finance resubmit '.json_encode(array_keys($bad)));
}
$rejected=false;try{finance_resubmit(['role'=>'coordinator']);}catch(PortalError $e){$rejected=$e->status===403;}
finance_check($rejected,'coordinator cannot resubmit awardee finance');

$revHtml = view('FinancePage', [
 'period'=>['id'=>'-1','month'=>11,'year'=>2026,'reportStatus'=>'revision','financeDocuments'=>[['id'=>'55','category'=>'current','name'=>'lpj-revisi.pdf','size'=>10240,'uploadedAt'=>'2026-12-02T10:00:00Z','version'=>2,'status'=>'draft']]],
 'isActivePeriod'=>true,
])->value;
finance_check(str_contains($revHtml,'data-finance-resubmit-panel') && str_contains($revHtml,'Kirim Ulang ke Koordinator'),'FinancePage renders resubmit panel for revision status');
echo "$checks checks passed\n";
