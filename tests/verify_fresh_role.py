"""Run from the service desk root. No installation or arguments required."""
from pathlib import Path
ROOT=Path.cwd()  # Run from the repository root.
import json, math, http.client
import re, secrets, subprocess, sys, time

from contextlib import contextmanager

PG='pgvector/pgvector:1.0.0-pg17'

REF='4356a90'
class Check(Exception): pass
def need(ok,msg):
    if not ok: raise Check(msg)
def run(*cmd,data=b'',timeout=120):
    r=subprocess.run(cmd,input=data,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=timeout)
    if r.returncode:
        msg=(r.stderr+r.stdout).decode(errors='replace')
        line=re.search(r'(?:psql:<stdin>:|LINE )(\d+)',msg)
        hint=next((s for s in ('password authentication failed','credentials could not be decrypted','blocked','ECONNREFUSED','task runner','unknown node type','does not exist','permission denied','syntax error','already exists','not-null constraint','SQLITE_CONSTRAINT','Unknown command','Cannot connect','No such image','not running','not found','invalid input') if s.lower() in msg.lower()),'command failed')
        raise Check(cmd[0]+' '+cmd[1]+' / '+hint+(' / line '+line[1] if line else ''))
    return r.stdout
def git(*a):return run('git',*a)
def docker(*a,**k):return run('docker',*a,**k)
@contextmanager
def isolated(image,*opts,network='none'):
    tag='desk-check-'+secrets.token_hex(7)
    print('Temporary container',tag,flush=True)
    cid=docker('run','-d','--pull=never','--network='+network,'--name',tag,*opts).decode().strip()
    need(re.fullmatch('[0-9a-f]{64}',cid),'Unexpected temporary container ID')
    try: yield cid
    finally:
        docker('rm','-f','-v',cid)
        print('Removed',tag)
def check_db(files):
    print('DB image',PG)
    docker('image','inspect',PG)
    with isolated(PG,
            '-e','POSTGRES_INITDB_ARGS=--auth-host=scram-sha-256',
            '-e','POSTGRES_HOST_AUTH_METHOD=scram-sha-256',
            '-e','POSTGRES_DB=it_service_desk','-e','POSTGRES_USER=service_desk_admin','-e','POSTGRES_PASSWORD='+secrets.token_hex(24),PG) as cid:
        def sql(q):
            return docker('exec','-i',cid,'psql','-X','-qAt','-v','ON_ERROR_STOP=1','-U','service_desk_admin','-d','it_service_desk','-f','-',data=q if isinstance(q,bytes) else q.encode()).decode().strip()
        for _ in range(60):
            try:
                docker('exec',cid,'pg_isready','-h','127.0.0.1','-U','service_desk_admin','-d','it_service_desk')
                break
            except Check: time.sleep(1)
        else: raise Check('Postgres startup timeout')
        # Validate the complete TCP ruleset of this fresh cluster before the login tests.
        method=sql("""SELECT CASE
            WHEN count(*) FILTER (WHERE error IS NOT NULL)>0 THEN 'invalid'
            WHEN count(*) FILTER (WHERE type LIKE 'host%')=0 THEN 'missing'
            WHEN bool_and(auth_method IS NOT DISTINCT FROM 'scram-sha-256')
                FILTER (WHERE type LIKE 'host%') THEN 'scram-sha-256'
            ELSE 'other' END FROM pg_catalog.pg_hba_file_rules;""")
        need(method=='scram-sha-256','Temporary TCP authentication rules: '+method)
        print('PASS TCP authentication rules: SCRAM-SHA-256')
        for i,path in enumerate(files,1):
            if i==5:
                print('Applying 004a service role in disposable database')
                sql((ROOT/'database/004a_service_role.sql').read_bytes())
            print('Applying',path,flush=True)
            sql(git('show',REF+':'+path))
        tables='support_requests ai_decisions business_rule_audits support_tickets failure_logs human_reviews knowledge_documents knowledge_chunks notification_logs rag_outcomes flow_start ticket_actions runtime_errors'.split()
        actual=sql("SELECT tablename FROM pg_tables WHERE schemaname='service_desk';").splitlines()
        need(set(tables)<=set(actual),'Missing tables')
        sql('SET ROLE n8n_service_desk; SELECT count(*) FROM service_desk.approved_demo_chunks; SELECT count(*) FROM service_desk.live_demo_queue; SELECT count(*) FROM service_desk.demo_review_queue;')
        print('PASS migrations 001-010 | 13 required tables | 3 readable views')
        pw=secrets.token_hex(24)
        sql("SET password_encryption='scram-sha-256'; ALTER ROLE n8n_service_desk PASSWORD '"+pw+"';")
        print('Checking application role over temporary container loopback',flush=True)
        def app(password,query):
            return docker('exec','-i',cid,'sh','-c',
                'IFS= read -r PGPASSWORD && export PGPASSWORD && exec psql -X -w -qAt -h 127.0.0.1 -v ON_ERROR_STOP=1 -U n8n_service_desk -d it_service_desk -f -',
                data=password.encode()+b'\n'+query).strip()
        need(app(pw,b"SELECT current_user WHERE inet_client_addr() = inet '127.0.0.1';")==b'n8n_service_desk','TCP login check failed')
        print('PASS correct password over TCP')
        try: app(secrets.token_hex(24),b'SELECT current_user;')
        except Check as exc:
            if 'password authentication failed' not in str(exc):raise
        else:raise Check('Loopback accepted incorrect password')
        print('PASS application login and incorrect password rejection')
        need(app(pw,(ROOT/'tests/check_service_role.sql').read_bytes())==b'ACCESS_OK','Role check failed')
        need(sql("SELECT count(*) FROM service_desk.knowledge_documents WHERE source_ref='KB-TEST';")=='0','Rollback check failed')
        print('PASS role grants, synthetic writes, blocked approval and direct ticket update, rollback')
        RESULT['DB authentication and grants']='PASS'
        attempt('Database lifecycle and duplicate claim',lambda:ticket(app,pw))
        attempt('Direct ingestion SQL twice',lambda:direct(app,pw,WORK[1],FIX))
        attempt('n8n isolated session and cleanup',lambda:workflow(cid,pw,sql,WORK[1],FIX))
N8='n8nio/n8n:3.6.6'
MODEL='nomic-embed-text:v1.5'
def batch():
    docs=json.loads(git('show',REF+':knowledge-base/demo-v1.json'))
    need(len(docs)==10 and all(len(a)==3 for a in docs),'Unexpected KB shape')
    return ['search_document: '+title+' — '+section for title,*items in docs for section in items]
def vectors(source,real):
    if not real:
        print('Mode: synthetic vectors (no model call)')
        return [[int(i==j) for j in range(768)] for i in range(20)]
    print('Mode: local Ollama once, replay the verified batch in isolated n8n')
    conn=http.client.HTTPConnection('127.0.0.1',11434,timeout=180)
    try:
        conn.request('POST','/api/embed',json.dumps(dict(model=MODEL,input=source,truncate=False)),{'Content-Type':'application/json'})
        resp=conn.getresponse()
        need(resp.status==200,'Local Ollama HTTP '+str(resp.status)+' | check installed model')
        result=json.loads(resp.read(4000000))
    except OSError:raise Check('Local Ollama unavailable on 127.0.0.1:11434')
    finally:conn.close()
    need(result.get('model')==MODEL,'Ollama model mismatch')
    vs=result['embeddings']
    need(len(vs)==20 and all(len(row)==768 and any(row) and all(math.isfinite(x) for x in row) for row in vs),'Invalid embedding batch')
    return vs
SERVER="""
const fs=require('fs'), http=require('http');
const fixture=JSON.parse(fs.readFileSync('/tmp/batch.json','utf8'));
let calls=0;
http.createServer((req,res)=>{
 let text='';req.setEncoding('utf8');req.on('data',chunk=>text+=chunk);
 req.on('end',()=>{
 try{
 const b=JSON.parse(text);
 if(req.method!=='POST'||req.url!=='/api/embed'||b.model!==fixture.model||
 b.truncate!==false||JSON.stringify(b.input)!==JSON.stringify(fixture.input))throw Error();
 fs.writeFileSync('/tmp/calls',String(++calls));
 res.setHeader('Content-Type','application/json');
 res.end(JSON.stringify({model:b.model,embeddings:fixture.embeddings}));
 }catch{res.writeHead(422);res.end('Unexpected embedding request');}
 });
}).listen(11434,'127.0.0.1',()=>fs.writeFileSync('/tmp/calls','0'));
"""
TICKET="BEGIN;\nSET LOCAL search_path=service_desk,public;\nDO $$\nDECLARE r uuid; t uuid; h uuid; action_name text; st text; a jsonb;\nBEGIN\nFOREACH action_name IN ARRAY ARRAY['APPROVE','REJECT'] LOOP\n INSERT INTO support_requests(request_id,employee_email,subject,description,request_channel,affected_users)\n VALUES(gen_random_uuid()::text,'demo@example.com','Demo','Synthetic review case','Email',0) RETURNING id INTO r;\n INSERT INTO support_tickets(support_request_id,priority,assigned_team,status)\n VALUES(r,'P4','IT Helpdesk','PENDING_HUMAN_REVIEW') RETURNING id INTO t;\n INSERT INTO human_reviews(support_request_id,execution_id,review_reasons,assigned_team)\n VALUES(r,'test',ARRAY['INSUFFICIENT_EVIDENCE'],'IT Helpdesk') RETURNING id INTO h;\n a:=act_demo_ticket(t,'PENDING_HUMAN_REVIEW',h::text,'PREVIEW','');\n IF a->>'result' IS DISTINCT FROM 'PREVIEW_ONLY' THEN RAISE EXCEPTION 'preview'; END IF;\n a:=reserve_stage_mail();\n IF (a->>'stage') IS DISTINCT FROM 'REVIEW' OR (reserve_stage_mail()->>'skip') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'duplicate'; END IF;\n st:=CASE WHEN action_name='APPROVE' THEN 'IN_PROGRESS' ELSE 'OPEN' END;\n a:=act_demo_ticket(t,'PENDING_HUMAN_REVIEW',h::text,action_name,'Test investigation note');\n IF (a->>'ticket_status') IS DISTINCT FROM st THEN RAISE EXCEPTION 'review'; END IF;\n IF (act_demo_ticket(t,'PENDING_HUMAN_REVIEW',h::text,action_name,'Test investigation note')->>'result') IS DISTINCT FROM 'STALE_NO_CHANGE' THEN RAISE EXCEPTION 'stale'; END IF;\n IF (act_demo_ticket(t,st,h::text,'RESOLVE','Test resolution note')->>'ticket_status') IS DISTINCT FROM 'RESOLVED' THEN RAISE EXCEPTION 'resolve'; END IF;\n IF (act_demo_ticket(t,'RESOLVED',h::text,'CLOSE','Test closure note')->>'ticket_status') IS DISTINCT FROM 'CLOSED' THEN RAISE EXCEPTION 'close'; END IF;\nEND LOOP;\nEND $$;\nROLLBACK;\nSELECT 'FLOW_OK';\n"
import copy,datetime,io,os
from collections import Counter
from contextlib import redirect_stdout
from tempfile import gettempdir
RESULT={}
def attempt(name,fn):
    print('\n-- '+name,flush=True)
    try:
        value=fn()
        RESULT[name]='PASS'
        print('PASS',name,flush=True)
        return value
    except Exception as ex:
        RESULT[name]='FAIL'
        print('FAIL',name,'|',str(ex) if isinstance(ex,Check) else type(ex).__name__,flush=True)
def detail(proc):
    # Only report short diagnostic prose from the disposable instance. No payloads.
    text=(proc.stderr+b'\n'+proc.stdout).decode(errors='replace')
    text=re.sub(r'\x1b\[[0-9;]*m','',text)
    lines=[]
    for line in text.splitlines():
        line=line.strip()
        if not line or len(line)>390 or line.startswith(('at ','[','{','"','Starting migration','Finished migration')):continue
        if re.search(r'(?i)password\s*[:=]|token\s*[:=]|secret\s*[:=]|authorization|private key|encryptedData|bearer |postgres://|\bdata\s*:',line):continue
        if re.search(r'(?i)error|failed|invalid|required|cannot|missing|not |denied|disabled|unknown|license|encrypt|refused|unsupported|couldn|expected|must |please|flag|only |import|project|problem|issue|credential|unable|needs|config|provided|mismatch|no such',line):
            line=re.sub(r'[\w.+-]+@[\w.-]+|[\w/+_.=-]{28,}|https?://\S+','[redacted]',line)
            lines.append(line[:240])
    print('CLI exit',proc.returncode)
    if not lines:print('No shareable error text. Output bytes:',len(proc.stdout)+len(proc.stderr))
    for x in list(dict.fromkeys(lines))[-7:]:print('  ',x)
def cli(cid,*args):
    print('n8n',args[0],flush=True)
    r=subprocess.run(['docker','exec',cid,'n8n',*args],input=b'',capture_output=True,timeout=220)
    if r.returncode:
        detail(r)
        raise Check('n8n '+args[0]+' failed')
def put(cid,path,data):
    b=data.encode() if isinstance(data,str) else json.dumps(data,allow_nan=False).encode()
    docker('exec','-i',cid,'sh','-c','umask 077; cat > "$1"','write',path,data=b)
def tempn8(net='none'):
    return isolated(N8,'-e','N8N_ENCRYPTION_KEY='+secrets.token_hex(32),'-e','N8N_DIAGNOSTICS_ENABLED=false','-e','N8N_VERSION_NOTIFICATIONS_ENABLED=false','-e','N8N_TEMPLATES_ENABLED=false','--entrypoint','/bin/sh',N8,'-c','sleep 1800',network=net)
def sig(w):
    need(w.get('active') is False and not w.get('pinData') and not any(n.get('credentials') for n in w['nodes']),'Unexpected active state, credential binding or pins')
    return w['name'],tuple(sorted((n['name'],n['type'],float(n['typeVersion'])) for n in w['nodes'])),json.dumps(w.get('connections',{}),sort_keys=True)
def inventory(work):
    need([len(w['nodes']) for w in work]==[55,10,12,13,6,4],'Unexpected node counts')
    expected=Counter(map(sig,work))
    with tempn8() as cid:
        put(cid,'/tmp/all.json',work)
        cli(cid,'import:workflow','--input=/tmp/all.json')
        cli(cid,'export:workflow','--all','--output=/tmp/check.json')
        saved=json.loads(docker('exec',cid,'cat','/tmp/check.json'))
        need(Counter(map(sig,saved))==expected,'Round-trip mismatch')
        print('6 inactive workflows, 100 nodes, connections and versions verified')
def direct(app,pw,w,fixture):
    rows=[]
    for j,(text,v) in enumerate(zip(fixture['input'],fixture['embeddings'])):
        text=text[len('search_document: '):]
        rows.append(dict(source_ref='KB-%03d'%(1+j//2),revision='demo-v1',title=text.split(' — ')[0],chunk_index=j%2,content=text,embedding=json.dumps(v),embedding_model=MODEL))
    node,=[n for n in w['nodes'] if n['type']=='n8n-nodes-base.postgres']
    q=node['parameters']['query'].strip().rstrip(';')
    need(q.startswith('WITH src AS') and '$1::jsonb' in q,'Unexpected ingestion SQL')
    payload=json.dumps(rows,ensure_ascii=False,allow_nan=False)
    need('$batch$' not in payload,'Batch delimiter conflict')
    query='BEGIN; PREPARE test_ingest(jsonb) AS '+q+';\nEXECUTE test_ingest($batch$'+payload+'$batch$);\nEXECUTE test_ingest($batch$'+payload+'$batch$);\nROLLBACK;'
    got=app(pw,query.encode()).splitlines()
    need(got==[b'10|20|0',b'0|0|10'],'Unexpected SQL counts')
    print('Application role: 10 documents, 20 chunks, repeat skipped 10, rolled back')
def ticket(app,pw):
    need(app(pw,TICKET.encode())==b'FLOW_OK','Lifecycle check did not complete')
BOOT=r'''// Executed in the isolated, newly created n8n container only.
const cp=require('node:child_process'), crypto=require('node:crypto'), fs=require('node:fs');
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms))
const base='http://127.0.0.1:5678';
const env={...process.env,N8N_LISTEN_ADDRESS:'127.0.0.1',N8N_PORT:'5678',N8N_HOST:'localhost'};
const instance=cp.spawn('n8n',['start'],{env,stdio:['ignore','pipe','pipe']})
let closed=false,log='',code=0;
for(const stream of [instance.stdout,instance.stderr])stream.on('data',b=>log=(log+b.toString()).slice(-16000));
instance.on('error',()=>{closed=true})
instance.on('close',()=>{closed=true})
async function request(path,data,cookie){
 const headers={'Content-Type':'application/json','Origin':base}
 if(cookie)headers.Cookie=cookie
 return fetch(base+path,{method:data?'POST':'GET',body:data?JSON.stringify(data):undefined,
   headers,redirect:'error',signal:AbortSignal.timeout(data?15000:3000)})
}
async function run(){
 let ready=false,deadline=Date.now()+130000;
 while(!closed&&Date.now()<deadline){
   try{const r=await request('/healthz/readiness');if(r.status===200){ready=true;break}}catch{}
   await delay(700)
 }
 if(!ready)throw Error('startup')
 console.log('READY')
 await delay(1800)
 const path='/tmp/desk-owner-test.json'
 const first=!fs.existsSync(path)
 const owner=first?{email:'owner@example.com',firstName:'Demo',lastName:'Reviewer',password:'Aa8!'+crypto.randomBytes(22).toString('hex')}:JSON.parse(fs.readFileSync(path))
 if(first)fs.writeFileSync(path,JSON.stringify(owner),{mode:0o600,flag:'wx'})
 if(first){
   try{let r=await request('/rest/owner/setup',owner);console.log('OWNER_HTTP '+r.status)}
   catch{console.log('OWNER_HTTP unavailable')}
 }
 if(process.argv[2]==='fallback'){
   const login=await request('/rest/login',{emailOrLdapLoginId:owner.email,password:owner.password})
   if(!login.ok)throw Error('login')
   const cookie=login.headers.getSetCookie().map(c=>c.split(';')[0]).join('; ')
   if(!cookie)throw Error('login')
   const {name,type,data}=JSON.parse(fs.readFileSync('/tmp/desk-fallback.json'))
   const resp=await request('/rest/credentials',{name,type,data},cookie)
   console.log('CREATE_HTTP '+resp.status)
   if(!resp.ok)throw Error('create')
   const result=await resp.json()
   const item=result.data||result
   if(!item.id||item.type!==type||item.name!==name)throw Error('create')
   fs.writeFileSync('/tmp/desk-ref.json',JSON.stringify({id:item.id,name}),{flag:'wx',mode:0o600})
 }
}
run().catch(e=>{
 const kind=['startup','login','create'].includes(e.message)?e.message:'service'
 console.log('FAILED '+kind)
 for(const hint of ['Mismatching encryption keys','No active encryption key found','EADDRINUSE','SQLITE_ERROR','EACCES','migration failed'])if(log.includes(hint))console.log('SIGNAL '+hint)
 code=1
}).finally(async()=>{
 if(!closed)instance.kill('SIGTERM')
 for(let i=0;i<140&&!closed;i++)await delay(250)
 if(!closed){instance.kill('SIGKILL');code=1;console.log('FAILED shutdown')}
 else console.log('STOPPED')
 process.exitCode=code
})
'''
def start_main(cid,mode='init'):
    put(cid,'/tmp/desk-boot.cjs',BOOT)
    print('Starting temporary n8n on private loopback',flush=True)
    p=subprocess.run(['docker','exec',cid,'node','/tmp/desk-boot.cjs',mode],capture_output=True,timeout=240)
    status=p.stdout.decode(errors='replace').splitlines()
    for line in status:
        if re.fullmatch(r'READY|STOPPED|(?:OWNER|CREATE)_HTTP (?:[0-9]{3}|unavailable)|FAILED (?:startup|login|create|service|shutdown)|SIGNAL (?:Mismatching encryption keys|No active encryption key found|EADDRINUSE|SQLITE_ERROR|EACCES|migration failed)',line): print('  '+line)
    need(p.returncode==0 and 'READY' in status and 'STOPPED' in status,'Temporary n8n startup or shutdown failed')
def creds(cid,pw):
    c=dict(id=secrets.token_hex(8),name='TestPG',type='postgres',data=dict(host='127.0.0.1',port=5432,database='it_service_desk',user='n8n_service_desk',password=pw,ssl='disable',sshTunnel=False))
    try:
        put(cid,'/tmp/pg.json',[c])
        cli(cid,'import:credentials','--input=/tmp/pg.json')
        cli(cid,'export:credentials','--all','--output=/tmp/checked.json')
        docker('exec',cid,'node','-e',"""const a=JSON.parse(require('fs').readFileSync('/tmp/checked.json','utf8'));if(!a.some(x=>x.name==='TestPG'&&x.type==='postgres'&&x.id===process.argv[1]))process.exit(2)""",c['id'])
        RESULT['CLI credential import and export']='PASS'
        return dict(id=c['id'],name=c['name'])
    except Check:
        RESULT['CLI credential import and export']='FAIL'
        print('CLI check failed. Trying normal owner login and temporary credential creation in the same disposable container.')
        c['name']='DemoPG2'
        put(cid,'/tmp/desk-fallback.json',c)
        start_main(cid,'fallback')
        ref=json.loads(docker('exec',cid,'cat','/tmp/desk-ref.json'))
        need(ref.get('name')=='DemoPG2' and ref.get('id'),'Missing temporary credential reference')
        RESULT['Owner-created credential fallback']='PASS'
        return ref
    finally:
        docker('exec',cid,'rm','-f','/tmp/pg.json','/tmp/checked.json','/tmp/desk-owner-test.json','/tmp/desk-fallback.json','/tmp/desk-ref.json')
def do_flow(cid,w,fixture,credential,sql):
    flow=copy.deepcopy(w)
    nodes=[n for n in flow['nodes'] if not n['type'].endswith('.stickyNote')]
    need([n['type'].split('.')[-1] for n in nodes]==['manualTrigger','code','httpRequest','code','postgres'] and flow['active'] is False,'Unexpected ingestion workflow')
    nodes[2]['parameters']['url']='http://127.0.0.1:11434/api/embed'
    if credential:
        nodes[4]['credentials']={'postgres':credential}
    else:
        print('Partial workflow only. No PostgreSQL node in this test copy.')
        flow['nodes'].remove(nodes[4])
        flow['connections'].pop(nodes[3]['name'],None)
        flow['connections'].pop(nodes[4]['name'],None)
        nodes[3]['parameters']['jsCode']='const result=(function(){\n'+nodes[3]['parameters']['jsCode']+'\n})(); if(result[0].json.batch.length!==20)throw Error("Invalid batch"); return [{json:{ok:true}}];'
    flow['id']=secrets.token_hex(8)
    put(cid,'/tmp/run.json',[flow])
    cli(cid,'import:workflow','--input=/tmp/run.json')
    cli(cid,'export:workflow','--all','--output=/tmp/saved.json')
    saved=json.loads(docker('exec',cid,'cat','/tmp/saved.json'))
    chosen,=[x for x in saved if x.get('id')==flow['id'] or x.get('name')==flow['name']]
    need(chosen['active'] is False,'Unexpected active state')
    put(cid,'/tmp/batch.json',fixture)
    put(cid,'/tmp/server.js',SERVER)
    docker('exec','-d',cid,'node','/tmp/server.js')
    for _ in range(30):
        try:
            if docker('exec',cid,'cat','/tmp/calls').strip()==b'0':break
        except Check:pass
        time.sleep(.4)
    else:raise Check('Local replay server unavailable')
    expected=fixture['input']
    query="""SELECT json_agg(json_build_array(d.id,c.id,d.source_ref,d.revision,c.chunk_index,c.content,c.embedding_model,vector_dims(c.embedding),d.approved_for_use) ORDER BY d.source_ref,c.chunk_index)
    FROM service_desk.knowledge_documents d JOIN service_desk.knowledge_chunks c ON d.id=c.document_id;"""
    counts="SELECT (SELECT count(*) FROM service_desk.knowledge_documents),(SELECT count(*) FROM service_desk.knowledge_chunks);"
    if credential:need(sql(counts)=='0|0','Expected empty knowledge tables')
    first=None
    for i in [1,2]:
        cli(cid,'execute','--id='+str(chosen['id']))
        need(docker('exec',cid,'cat','/tmp/calls').strip()==str(i).encode(),'Unexpected embedding call count')
        if not credential:continue
        need(sql(counts)=='10|20','Unexpected document or chunk count')
        rows=json.loads(sql(query))
        need(len(rows)==20 and all(r[2:]==['KB-%03d'%(1+j//2),'demo-v1',j%2,expected[j][len('search_document: '):],MODEL,768,False] for j,r in enumerate(rows)),'Stored content or draft state mismatch')
        if first is not None:need(rows==first,'Repeated run changed IDs or content')
        first=rows
        print('Run',i,'| 10 drafts | 20 matching chunks | 768 dimensions')
def workflow(db,pw,sql,w,fixture):
    with tempn8('container:'+db) as cid:
        start_main(cid)
        RESULT['Temporary n8n startup and shutdown']='PASS'
        cred=attempt('Temporary credential available',lambda:creds(cid,pw))
        if cred:
            attempt('Full n8n ingestion twice',lambda:do_flow(cid,w,fixture,cred,sql))

def partial(w,fixture):
    with tempn8() as cid:attempt('Partial n8n without storage',lambda:do_flow(cid,w,fixture,None,None))
def main():
    global WORK, FIX
    print('IT Service Desk | startup fix v3 | 4356a90 + local 004a and role test')
    print('No live database or SMTP. Local Ollama input is the demo KB only.')
    need(git('rev-parse','--verify',REF+'^{commit}').decode().startswith(REF),'Wrong repository')
    paths=git('ls-tree','-r','--name-only',REF).decode().splitlines()
    sql=sorted(p for p in paths if re.fullmatch(r'database/0(?:0[1-9]|10)_[^/]+[.]sql',p))
    wf=sorted(p for p in paths if re.fullmatch(r'workflows/0[1-6]-[^/]+[.]json',p))
    need([p[9:12] for p in sql]==['%03d'%i for i in range(1,11)] and len(wf)==6,'Unexpected project structure')
    WORK=[json.loads(git('show',REF+':'+p)) for p in wf]
    need(all(sig(w) for w in WORK),'Unexpected input')
    expected=batch()
    vs=attempt('Local Ollama embeddings',lambda:vectors(expected,True))
    if vs is None:
        vs=vectors(expected,False)
        print('Using synthetic vectors only for downstream tests. Ollama remains FAIL.')
    FIX=dict(input=expected,model=MODEL,embeddings=vs)
    need(docker('info','--format','{{.OSType}}').strip()==b'linux','Start Docker Desktop Linux containers')
    attempt('Six-workflow round trip',lambda:inventory(WORK))
    attempt('Isolated DB session and cleanup',lambda:check_db(sql))
    if RESULT.get('Full n8n ingestion twice')!='PASS':
        attempt('Fallback isolation',lambda:partial(WORK[1],FIX))
class Log:
    def __init__(self,f):self.f=f
    def write(self,data):
        self.f.write(data)
        try:sys.__stdout__.write(data)
        except UnicodeEncodeError:sys.__stdout__.write(data.encode('ascii','replace').decode())
    def flush(self):self.f.flush();sys.__stdout__.flush()
def report():
    try:main()
    except Exception as e:
        RESULT['Preflight']='FAIL'
        print('Preflight error:',str(e) if isinstance(e,Check) else type(e).__name__)
    for test in ('Local Ollama embeddings','Six-workflow round trip','DB authentication and grants','Database lifecycle and duplicate claim','Direct ingestion SQL twice','Temporary n8n startup and shutdown','CLI credential import and export','Temporary credential available','Full n8n ingestion twice','Isolated DB session and cleanup'):
        RESULT.setdefault(test,'SKIP')
    print('\n========== FINAL REPORT ==========')
    for label,status in RESULT.items():print(status.ljust(5),label)
    ok=all(x=='PASS' for x in RESULT.values())
    print('OVERALL:', 'PASS' if ok else 'REVIEW NEEDED')
    if RESULT.get('Full n8n ingestion twice')=='PASS' and RESULT.get('CLI credential import and export')=='FAIL':
        print('Ingestion worked with the temporary owner credential. The CLI import/export check remains open.')
    print('Scope: demo embedding replay, not full agent inference or email delivery.')
    return 0 if ok else 1
if __name__=='__main__':
    path=Path(__file__).resolve().with_name('Desk-Final-'+time.strftime('%Y%m%d-%H%M%S')+'.txt')
    path=Path.home()/path.name
    print('Report:',path)
    with path.open('x',encoding='utf8') as out,redirect_stdout(Log(out)):
        code=report()
    sys.exit(code)
