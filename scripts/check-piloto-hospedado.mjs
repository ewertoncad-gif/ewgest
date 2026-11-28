// Public static readiness check. No login, secrets, deployment or database writes.
import assert from 'node:assert/strict';
import {readFile,readdir} from 'node:fs/promises';
import {resolve,relative,sep} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const root=fileURLToPath(new URL('../dist-piloto-isolado/',import.meta.url));
const origin='https://ewgest-piloto-gvg.pages.dev';
const api='https://evvoqgkldmpesmyyivzt.supabase.co';
const hash=b=>createHash('sha256').update(b).digest('hex');
async function get(path){
 let u=new URL(path,origin);
 for(let i=0;i<4;i++){
  assert.equal(u.origin,origin,'Redirecionamento fora da origem piloto');
  const r=await fetch(u,{redirect:'manual',signal:AbortSignal.timeout(15000),headers:{'Cache-Control':'no-cache'}});
  if([301,302,303,307,308].includes(r.status)){const next=r.headers.get('location');assert.ok(next,'Redirect sem destino');u=new URL(next,u);continue;}
  assert.equal(r.status,200,'HTTP inesperado para '+path);
  return r;
 }
 throw Error('Excesso de redirecionamentos');
}
async function files(dir){
 const out=[];
 for(const e of await readdir(dir,{withFileTypes:true})){
  const full=resolve(dir,e.name);
  assert.ok(!e.isSymbolicLink(),'Link simbólico proibido');
  if(e.isDirectory())out.push(...await files(full));else if(e.isFile())out.push(full);
 }
 return out;
}
try{
 const local=await readFile(resolve(root,'app.html'));
 const html=local.toString('utf8');
 assert.ok(html.includes('HOMOLOGAÇÃO ISOLADA')&&html.includes(api)&&!html.includes('knsmefqcdvxacvdauezu'),'Build local não isolado');
 const r=await get('/app');
 assert.match(r.headers.get('content-type')||'',/text\/html/i);
 assert.equal(hash(Buffer.from(await r.arrayBuffer())),hash(local),'HTML hospedado diverge do build local');
 const csp=r.headers.get('content-security-policy')||'';
 assert.ok(csp.includes(api)&&!csp.includes('knsmefqcdvxacvdauezu')&&csp.includes("frame-ancestors 'none'"),'CSP hospedada ausente ou divergente');
 const assets=[...await files(resolve(root,'assets')),...await files(resolve(root,'icons'))];
 assert.ok(assets.length>=20,'Build incompleto');
 for(const f of assets){
  const path='/'+relative(root,f).split(sep).map(encodeURIComponent).join('/');
  const response=await get(path);
  assert.equal(hash(Buffer.from(await response.arrayBuffer())),hash(await readFile(f)),'Asset hospedado divergente: '+path);
 }
 console.log('PASS: HTML e '+assets.length+' assets do piloto hospedado iguais ao build isolado; CSP presente. Login não testado.');
}catch(e){console.error('FAIL: verificação estática do piloto: '+e.message);process.exitCode=1;}
