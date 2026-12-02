"""Integration test: a NEW disposable local PostgreSQL cluster, never Neon.
Requires Python 3 + Pillow, PHP with pdo_pgsql, PostgreSQL binaries.
Run: python tests/allowance-staff-isolated.py --isolated
Optional: --php PATH --pg-bin DIRECTORY. No existing database credentials used.
"""
from pathlib import Path
import argparse, base64, hashlib, http.cookiejar, io, json, os, re, secrets
import shutil, socket, subprocess, tempfile, time, urllib.error, urllib.request

APP = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--isolated', action='store_true', required=True)
parser.add_argument('--php', default=shutil.which('php') or r'C:\xampp\php\php.exe')
parser.add_argument('--pg-bin', default=r'C:\Program Files\PostgreSQL\18\bin' if os.name == 'nt' else '')
args = parser.parse_args()
from PIL import Image

def binary(name):
    file = Path(args.pg_bin) / (name + ('.exe' if os.name == 'nt' else ''))
    return str(file) if file.is_file() else (shutil.which(name) or name)

def unused_port():
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return str(sock.getsockname()[1])

passed = 0
def check(condition, label):
    global passed
    if not condition: raise RuntimeError('FAIL ' + label)
    passed += 1
    print('PASS ' + label, flush=True)

# These credentials exist only for this new cluster and in process memory.
passwords = {role: secrets.token_hex(24) for role in ('postgres','sim_bezakat_app','sim_bezakat_migrator')}
login_password = secrets.token_hex(24)
pg_port, http_port = unused_port(), unused_port()
base_env = {k:v for k,v in os.environ.items() if not k.startswith(('PG','BEZAKAT_','QA_'))}
base_env.update(PGHOST='127.0.0.1', PGPORT=pg_port, PGDATABASE='sim_bezakat_dev',
                PGSSLMODE='disable', PGCLIENTENCODING='UTF8')

def command(argv, env=None, text=None):
    result = subprocess.run([str(x) for x in argv], input=text, text=True, encoding='utf8',
                            capture_output=True, env=env or base_env, timeout=90)
    if result.returncode:
        state = re.search(r'(?:ERROR|FATAL):\s+([A-Z0-9]{5})', result.stderr)
        raise RuntimeError('Command failed: ' + Path(str(argv[0])).name +
                           '; SQLSTATE=' + (state[1] if state else 'unavailable') + '; details withheld')
    return result.stdout.strip()

def pg(sql, role='sim_bezakat_migrator', database='sim_bezakat_dev'):
    env = dict(base_env, PGUSER=role, PGPASSWORD=passwords[role], PGDATABASE=database)
    return command([binary('psql'),'-X','-w','-qAt','-v','ON_ERROR_STOP=1',
                    '-v','VERBOSITY=sqlstate','-f','-'], env, sql)

class Client:
    def __init__(self):
        self.base = 'http://127.0.0.1:' + http_port
        self.opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
        self.csrf = ''
    def request(self, path='/', method='GET', body=None, csrf=True):
        headers = {'Origin':self.base, 'Content-Type':'application/json'}
        if csrf: headers['X-CSRF-Token'] = self.csrf
        req = urllib.request.Request(self.base+path, method=method, headers=headers,
                                     data=json.dumps(body).encode() if body is not None else None)
        try:
            with self.opener.open(req, timeout=30) as response: status, raw = response.status, response.read()
        except urllib.error.HTTPError as error: status, raw = error.code, error.read()
        if raw.startswith((b'\x89PNG', b'\xff\xd8', b'RIFF')): return status, raw
        text = raw.decode(errors='replace')
        match = re.search(r'name="csrf-token" content="([^"]+)"', text)
        if match: self.csrf = match[1]
        try: return status, json.loads(text)
        except ValueError: return status, text
    def api(self, action, method='GET', body=None, csrf=True):
        return self.request('/api.php?action='+action, method, body, csrf)
    def login(self, identity):
        check(self.request()[0] == 200, 'login page')
        status, result = self.api('login','POST',{'idBeasiswa':identity,'password':login_password})
        check(status == 200, 'login fictitious account')
        self.csrf = result['csrf']
    def logout(self):
        check(self.api('logout','POST',{})[0] == 200, 'logout')

def photo(format='PNG', color=(20,120,80)):
    output = io.BytesIO(); Image.new('RGB',(24,24),color).save(output, format=format)
    return output.getvalue()

def receipt(state, owner, period):
    return next((p for p in state['state']['periods'] if p['ownerId']==owner and p['id']==period), {})

def run_checks():
    a, b, coordinator, other = Client(), Client(), Client(), Client()
    for client, identity in [(a,'BZI-251-0000001'),(b,'BZI-251-0000002'),
                             (coordinator,'BZI-251-0000004'),(other,'BZI-251-0000008')]: client.login(identity)
    period = next(d['periodId'] for d in a.api('drafts')[1]['drafts'] if d['isOpen'])
    payload = {'fullName':'Koordinator Uji Baru','region':'Wilayah Uji Baru','phone':'081200001111','email':'koor-uji@example.invalid'}
    image = photo()
    upload = {'name':'foto-uji.png','content':base64.b64encode(image).decode()}
    check(a.api('receipt','POST',{'periodId':period})[0] == 503, 'schema 18: receipt fails instead of simulated success')
    check(not receipt(a.api('session')[1],'-101',period).get('allowanceReceived'), 'failed receipt does not mark dashboard confirmed')
    check(coordinator.api('staff-profile','PUT',payload)[0] == 503, 'schema 18: staff profile reports missing migration')
    check(coordinator.api('profile-photo','POST',upload)[0] == 503, 'schema 18: staff photo reports missing migration')
    pg((APP/'database/migrations/019_reviews_allowance_staff_profile_and_finance_resubmit.sql').read_text(encoding='utf-8-sig'))
    check(pg('SELECT max(version) FROM sim_bezakat.schema_version') == '19', 'corrected migration 019 applies transactionally')
    # Existing records must survive the subsequent migration.
    pg("SELECT sim_bezakat.portal_konfirmasi_uang_bulanan(-104,"+period+")")
    pg((APP/'database/migrations/020_allowance_confirmation_guard.sql').read_text(encoding='utf-8-sig'))
    check(pg('SELECT max(version) FROM sim_bezakat.schema_version') == '20', 'migration 020 applies after 019')
    check(pg('SELECT count(*) FROM sim_bezakat.konfirmasi_uang_bulanan WHERE id_awardee=-104') == '1', '020 preserves existing confirmation')
    check(pg("SELECT has_table_privilege('sim_bezakat_app','sim_bezakat.konfirmasi_uang_bulanan','SELECT') OR has_table_privilege('sim_bezakat_app','sim_bezakat.konfirmasi_uang_bulanan','INSERT')") == 'f', 'application cannot access receipt table directly')
    check(pg("SELECT has_function_privilege('sim_bezakat_app','sim_bezakat.portal_konfirmasi_uang_bulanan(bigint,bigint)','EXECUTE')") == 't', 'application can execute receipt function')
    try: pg((APP/'database/migrations/020_allowance_confirmation_guard.sql').read_text(encoding='utf-8-sig')); blocked=False
    except RuntimeError: blocked=True
    check(blocked, 'migration cannot be rerun on version 20')
    check(a.api('receipt','POST',{'periodId':period},csrf=False)[0] == 403, 'receipt requires CSRF')
    check(coordinator.api('receipt','POST',{'periodId':period})[0] == 403, 'staff cannot confirm awardee receipt')
    for invalid in [{'periodId':period,'ownerId':'-102'}, {'periodId':[]}, {'periodId':'0'}, {'periodId':'1;SELECT 1'}]:
        check(a.api('receipt','POST',invalid)[0] == 422, 'invalid receipt or client identity rejected')
    check(a.api('receipt','POST',{'periodId':'999999999'})[0] == 422, 'unknown period rejected')
    status, result = a.api('receipt','POST',{'periodId':period})
    check(status == 200 and result.get('receipt',{}).get('allowanceReceived') is True, 'receipt saved through PHP API')
    timestamp = result['receipt']['confirmedAt']
    check(pg('SELECT count(*) FROM sim_bezakat.konfirmasi_uang_bulanan WHERE id_awardee=-101 AND id_periode_monitoring='+period) == '1', 'receipt exists in PostgreSQL')
    check(a.api('receipt','POST',{'periodId':period})[1]['receipt']['confirmedAt'] == timestamp, 'repeated receipt keeps first confirmation time')
    check(pg('SELECT count(*) FROM sim_bezakat.konfirmasi_uang_bulanan WHERE id_awardee=-101') == '1', 'repeated receipt does not duplicate row')
    check(receipt(a.api('session')[1],'-101',period).get('allowanceReceived') is True, 'dashboard reload reads confirmed status from PostgreSQL')
    check(not receipt(b.api('session')[1],'-102',period).get('allowanceReceived'), 'other awardee remains unconfirmed')
    a.logout(); fresh = Client(); fresh.login('BZI-251-0000001')
    check(receipt(fresh.api('session')[1],'-101',period).get('allowanceReceived') is True, 'confirmation survives logout and entirely new session')
    check('sudah dikonfirmasi diterima.' in fresh.request()[1], 'confirmation feedback rendered after fresh login')
    # All clock changes below are confined to this disposable test cluster.
    pg("CREATE OR REPLACE FUNCTION sim_bezakat.waktu_sekarang() RETURNS timestamptz LANGUAGE sql VOLATILE AS $$ SELECT '2026-12-10 00:00:00+07'::timestamptz $$;")
    pg("INSERT INTO sim_bezakat.periode_monitoring(id_pengelola_kemenag,bulan,tahun_anggaran) SELECT -1,12,2026 WHERE NOT EXISTS(SELECT 1 FROM sim_bezakat.periode_monitoring WHERE bulan=12 AND tahun_anggaran=2026)")
    next_period = pg("SELECT id_periode_monitoring FROM sim_bezakat.periode_monitoring WHERE bulan=12 AND tahun_anggaran=2026")
    state = fresh.api('session')[1]
    check(not receipt(state,'-101',next_period).get('allowanceReceived'), 'new monitoring month starts unconfirmed')
    check(fresh.api('receipt','POST',{'periodId':next_period})[0] == 200, 'new period can be confirmed independently')
    check(pg('SELECT count(*) FROM sim_bezakat.konfirmasi_uang_bulanan WHERE id_awardee=-101') == '2', 'two periods produce two separate records')
    check(fresh.api('receipt','POST',{'periodId':period})[1]['receipt']['confirmedAt'] == timestamp, 'late repeat keeps original confirmation time')
    d = Client(); d.login('BZI-251-0000007')
    check(d.api('receipt','POST',{'periodId':period})[0] == 200, 'late repeat without an existing report succeeds')
    future = pg("INSERT INTO sim_bezakat.periode_monitoring(id_pengelola_kemenag,bulan,tahun_anggaran) VALUES(-1,1,2027) RETURNING id_periode_monitoring")
    check(fresh.api('receipt','POST',{'periodId':future})[0] == 409, 'future period rejected')
    pg('INSERT INTO sim_bezakat.laporan_bulanan(id_awardee,id_periode_monitoring) VALUES(-101,'+future+')')
    check(fresh.api('receipt','POST',{'periodId':future})[0] == 409, 'future period remains blocked even with an existing draft')
    closed = pg("INSERT INTO sim_bezakat.periode_monitoring(id_pengelola_kemenag,bulan,tahun_anggaran) VALUES(-1,10,2026) RETURNING id_periode_monitoring")
    check(b.api('receipt','POST',{'periodId':closed})[0] == 409, 'closed period with no own report or prior receipt rejected')
    check(b.api('receipt','POST',{'periodId':period})[0] == 200, 'late confirmation for an existing own report remains allowed')
    # Coordinator edit roundtrip, isolation, validation and private photo storage.
    relations = pg('SELECT json_agg(json_build_array(id_awardee,id_koordinator) ORDER BY id_awardee) FROM sim_bezakat.awardee')
    other_before = pg('SELECT nama_pembina FROM sim_bezakat.koordinator_beasiswa WHERE id_koordinator=-4')
    check(coordinator.api('staff-profile','PUT',payload)[0] == 200, 'coordinator profile saved through API')
    check(pg("SELECT nama_pembina || '|' || wilayah_binaan FROM sim_bezakat.koordinator_beasiswa WHERE id_koordinator=-2") == payload['fullName']+'|'+payload['region'], 'name and region persisted in coordinator table')
    check(pg("SELECT nomor_telepon || '|' || email_kontak FROM sim_bezakat.akun_pengguna WHERE id_akun=-2") == payload['phone']+'|'+payload['email'], 'phone and email persisted in account table')
    for bad in [payload|{'fullName':'   '},payload|{'email':'invalid'},payload|{'accountId':'-4'},payload|{'region':'x'*151}]:
        check(coordinator.api('staff-profile','PUT',bad)[0] == 422, 'invalid staff profile rejected')
    check(coordinator.api('staff-profile','PUT',payload,csrf=False)[0] == 403, 'staff edit requires CSRF')
    check(fresh.api('staff-profile','PUT',payload)[0] == 403, 'awardee cannot edit coordinator profile')
    check(pg('SELECT nama_pembina FROM sim_bezakat.koordinator_beasiswa WHERE id_koordinator=-4') == other_before, 'second coordinator unchanged')
    for format, extension in [('PNG','png'),('JPEG','jpg'),('WEBP','webp')]:
        data = photo(format)
        status,_ = coordinator.api('profile-photo','POST',{'name':'foto-uji.'+extension,'content':base64.b64encode(data).decode()})
        check(status == 200, 'valid '+format+' coordinator photo uploaded')
        check(pg("SELECT encode(sha256(isi),'hex') FROM sim_bezakat.foto_profil_akun WHERE id_akun=-2") == hashlib.sha256(data).hexdigest(), format+' bytes persisted privately in PostgreSQL')
    previous = coordinator.api('profile-photo')[1]
    for invalid, status in [(upload|{'content':base64.b64encode(b'not an image').decode()},415),
                            (upload|{'content':base64.b64encode(b'x'*2097153).decode()},413),
                            (upload|{'name':'wrong.jpg'},415),
                            (upload|{'content':base64.b64encode(image[:-12]).decode()},422),
                            (upload|{'ownerId':'-4'},422)]:
        check(coordinator.api('profile-photo','POST',invalid)[0] == status, 'invalid, oversized or impersonating photo upload rejected')
        check(coordinator.api('profile-photo')[1] == previous, 'failed replacement preserves previous photo')
    check(coordinator.api('profile-photo','POST',upload,csrf=False)[0] == 403, 'photo upload requires CSRF')
    check(other.api('profile-photo&owner=-2&raw=1')[0] in (403,404), 'other coordinator cannot download private staff photo')
    check(fresh.api('profile-photo&owner=-2&raw=1')[0] in (403,404), 'awardee cannot download private staff photo')
    coordinator.logout(); new_co = Client(); new_co.login('BZI-251-0000004')
    status, state = new_co.api('session')
    check(status == 200 and state['user']['name'] == payload['fullName'], 'new session reads saved coordinator name')
    check(bool(state['user'].get('photoUrl')), 'new session exposes authorized own avatar URL')
    status, html = new_co.request('/?page=account')
    check(status == 200 and html.count(payload['fullName']) >= 3, 'profile, header and sidebar show updated name')
    check('data-own-avatar' in html and 'action=profile-photo' in html, 'profile, header and sidebar use private avatar')
    check(new_co.api('profile-photo')[1] == previous, 'photo survives logout and fresh login')
    check(isinstance(new_co.api('profile-photo&raw=1')[1], bytes), 'private photo can be opened after fresh login')
    check(pg('SELECT count(*) FROM sim_bezakat.foto_profil_akun WHERE id_akun=-2') == '1', 'replacement leaves one current staff photo, no orphan files')
    check(pg('SELECT json_agg(json_build_array(id_awardee,id_koordinator) ORDER BY id_awardee) FROM sim_bezakat.awardee') == relations, 'awardee coordinator relationships preserved')
    # Basic regression checks using own awardee account and existing draft API.
    for page in ['profile','report','transcript','finance','recap']:
        check(b.request('/?page='+page)[0] == 200, 'awardee '+page+' page loads')
    check(b.api('profile-photo','POST',upload)[0] == 200, 'awardee photo upload still works')
    check(b.api('profile-photo&owner=-101')[1]['photo'] is None, 'awardee cannot read another awardee photo')
    draft = next(d for d in b.api('drafts')[1]['drafts'] if d['isOpen'])
    status,_ = b.api('drafts','PUT',{'periodId':draft['periodId'],'version':draft['version'],
                                  'answers':{'executive_summary':'Ringkasan uji parsial'},'activities':[]})
    check(status == 200, 'partial awardee report still saves')
    for path in ['/app/database.php','/.env.local','/storage/php.log']:
        check(b.request(path)[0] == 404, 'private application file remains inaccessible')

with tempfile.TemporaryDirectory(prefix='bezakat-allowance-staff-') as directory:
    temp = Path(directory); cluster = temp/'pgdata'; pw = temp/'init-password'
    (APP/'storage').mkdir(exist_ok=True)
    pw.write_text(passwords['postgres'],encoding='utf8')
    try: command([binary('initdb'),'-D',cluster,'-U','postgres','--pwfile',pw,
                  '--auth-host=scram-sha-256','--auth-local=trust','--encoding=UTF8','--locale=C'])
    finally: pw.unlink(missing_ok=True)
    pg_log = (temp/'postgres.log').open('w',encoding='utf8')
    web_log = (temp/'web.log').open('w',encoding='utf8')
    server = None
    postgres = subprocess.Popen([binary('postgres'),'-D',str(cluster),'-h','127.0.0.1','-p',pg_port],
                                stdout=pg_log,stderr=pg_log,env=base_env)
    try:
        for _ in range(100):
            if subprocess.run([binary('pg_isready'),'-h','127.0.0.1','-p',pg_port],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode == 0: break
            if postgres.poll() is not None: raise RuntimeError('Disposable PostgreSQL failed to start')
            time.sleep(.1)
        else: raise RuntimeError('Disposable PostgreSQL startup timed out')
        pg("CREATE ROLE sim_bezakat_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '"+passwords['sim_bezakat_migrator']+"'; CREATE ROLE sim_bezakat_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT PASSWORD '"+passwords['sim_bezakat_app']+"'; CREATE DATABASE sim_bezakat_dev OWNER sim_bezakat_migrator;", 'postgres','postgres')
        for file in sorted((APP/'database/migrations').glob('*.sql')):
            if int(file.name[:3]) <= 18: pg(file.read_text(encoding='utf-8-sig'))
        pg((APP/'database/deploy/008_serverless_state.sql').read_text(encoding='utf-8-sig'))
        env = dict(base_env, QA_LOGIN_PASSWORD=login_password)
        hash = command([args.php,'-r',"echo password_hash(getenv('QA_LOGIN_PASSWORD'),PASSWORD_BCRYPT,['cost'=>12]);"],env)
        pg("SELECT set_config('sim_bezakat.seed_hashes','"+json.dumps([hash]*9)+"',false);\n"+(APP/'database/seeds/001_demo.sql').read_text(encoding='utf-8-sig'))
        # Fixed clock and periods make tests independent of the calendar.
        pg("CREATE OR REPLACE FUNCTION sim_bezakat.waktu_sekarang() RETURNS timestamptz LANGUAGE sql VOLATILE AS $$ SELECT '2026-12-02 13:00:00+07'::timestamptz $$;")
        pg("INSERT INTO sim_bezakat.periode_monitoring(id_pengelola_kemenag,bulan,tahun_anggaran) SELECT -1,11,2026 WHERE NOT EXISTS(SELECT 1 FROM sim_bezakat.periode_monitoring WHERE bulan=11 AND tahun_anggaran=2026)")
        env.update(BEZAKAT_DB_HOST='127.0.0.1',BEZAKAT_DB_PORT=pg_port,BEZAKAT_DB_NAME='sim_bezakat_dev',
                   BEZAKAT_DB_USER='sim_bezakat_app',BEZAKAT_DB_PASSWORD=passwords['sim_bezakat_app'],
                   BEZAKAT_DB_SSLMODE='disable',BEZAKAT_DB_SSLROOTCERT='',BEZAKAT_SESSION_DRIVER='postgres',
                   BEZAKAT_ENABLE_PREVIEW='0',VERCEL='0')
        server = subprocess.Popen([args.php,'-d','display_errors=0','-d','upload_tmp_dir='+str(temp),
                                   '-S','127.0.0.1:'+http_port,'-t','public','router.php'],cwd=APP,env=env,stdout=web_log,stderr=web_log)
        for _ in range(100):
            try:
                with socket.create_connection(('127.0.0.1',int(http_port)),timeout=.2): break
            except OSError: time.sleep(.1)
        run_checks()
        print(str(passed)+' isolated HTTP/PostgreSQL checks passed; no Neon changes.',flush=True)
    except Exception as error:
        print(str(error) if isinstance(error,RuntimeError) else 'Test failed: '+type(error).__name__+'; sensitive details withheld',flush=True)
        raise SystemExit(1)
    finally:
        if server:
            server.terminate(); server.wait(timeout=15)
        subprocess.run([binary('pg_ctl'),'-D',str(cluster),'-m','fast','-w','stop'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=20)
        postgres.wait(timeout=15)
        pg_log.close(); web_log.close()
