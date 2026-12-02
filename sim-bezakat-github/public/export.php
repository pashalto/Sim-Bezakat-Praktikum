<?php
declare(strict_types=1);
require dirname(__DIR__).'/app/bootstrap.php';
try{
    $user=current_user();
    $session=portal_session($user);$period=null;
    foreach($session['state']['periods'] as $p)if($p['id']===($_GET['period']??'')){$period=$p;break;}
    if(!$period)throw new PortalError(404,'Periode tidak ditemukan dalam cakupan akun.');
    $profiles=(array)$session['state']['profiles'];$profile=$profiles[$period['ownerId']]??null;
    if(!$profile)throw new PortalError(404,'Profil tidak tersedia.');

    // Ambil seluruh identitas diri awardee sesuai cakupan peran (termasuk untuk koordinator/LAZ/Kemenag).
    $exportProfile=null;
    try{
        $exportProfile=sql_json('SELECT sim_bezakat.portal_ekspor_profil(?::bigint,?::bigint) AS profile',[$user['id'],$period['ownerId']],'profile');
    }catch(Throwable){
        $exportProfile=null;
    }
    if(is_array($exportProfile)){
        $merged=array_merge($profile,array_filter($exportProfile,static fn($v)=>$v!==null&&$v!==''));
        $merged['photoUrl']=awardee_photo_url($merged);
        $profile=$merged;
        if(is_array($period['profileSnapshot']??null)){
            $snap=$period['profileSnapshot'];
            foreach($profile as $k=>$v){
                if(!isset($snap[$k])||$snap[$k]===''||$snap[$k]===[]){
                    $snap[$k]=$v;
                }
            }
            $snap['photoUrl']=awardee_photo_url($snap);
            $period['profileSnapshot']=$snap;
        }
    }

    $html=(string)view('Export',['period'=>$period,'profile'=>$profile]);
    $html=str_replace('onclick="window.print()"','id="print-report"',$html);
    $html=str_replace('</head>','<script src="/assets/export.js" defer></script></head>',$html);
    header('Content-Type: text/html; charset=utf-8');echo $html;
}catch(Throwable $e){[$status,$message]=failure($e);http_response_code($status);echo h($message);}
