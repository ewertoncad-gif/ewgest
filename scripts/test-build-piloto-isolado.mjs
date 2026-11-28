import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm,readdir,cp} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
import {spawnSync} from 'node:child_process';
const root=process.cwd(),path=resolve(root,'scripts/build-piloto-isolado.mjs'),out=resolve(root,'dist-piloto-isolado');
const key=ref=>'eyJ0eXAiOiJKV1QifQ.'+Buffer.from(JSON.stringify({role:'anon',ref})).toString('base64url')+'.fixture';
const approved='evvoqgkldmpesmyyivzt',production='knsmefqcdvxacvdauezu';
const run=(ref,k)=>spawnSync(process.execPath,[path,out],{encoding:'utf8',env:{...process.env,EWGEST_PILOT_PROJECT_REF:ref,EWGEST_PILOT_PUBLIC_KEY:k}});
assert.notEqual(run(production,key(production)).status,0);
assert.notEqual(run(approved,key(production)).status,0);
assert.notEqual(run(approved,'sb_secret_fixture_not_a_real_key').status,0);
const result=run(approved,key(approved));assert.equal(result.status,0,result.stderr);
try{
 const app=await readFile(resolve(out,'app.html'),'utf8'),headers=await readFile(resolve(out,'_headers'),'utf8');
 assert.ok(app.includes('https://'+approved+'.supabase.co'));
 assert.ok(!app.includes(production)&&!app.includes('ewgest_session_v3'));
 assert.ok(app.includes('ewgest_piloto_session_v1')&&app.includes('HOMOLOGAÇÃO ISOLADA'));
 assert.ok(app.includes('data-endpoint-piloto="1"')&&!app.includes('data-instalacao-piloto="1"'));
 assert.ok(!app.includes('/pwa-install.js')&&!app.includes('rel="manifest"'));
 assert.ok(headers.includes("connect-src 'self' https://"+approved+'.supabase.co'));
 assert.ok(!headers.includes(production)&&headers.includes('no-store'));
 assert.deepEqual((await readdir(out)).sort(),['_headers','app','app.html','assets','icons','index.html']);
 assert.equal(await readFile(resolve(out,'app/index.html'),'utf8'),app);
 assert.notEqual(run(approved,key(approved)).status,0,'Não sobrescrever um piloto existente');
 console.log('PASS: destino isolado, bloqueio de produção e chave secreta, namespace de sessão, CSP e nenhuma publicação.');
}finally{await rm(out,{recursive:true,force:true});}
