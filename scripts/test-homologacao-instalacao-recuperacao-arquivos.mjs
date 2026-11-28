// Offline contract checker: synthetic self-test or two explicitly exported isolated trees.
// Never connects to Supabase; does not export users, secrets or storage objects.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { mkdtemp, mkdir, writeFile, readFile, readdir, lstat, rm, cp, symlink } from 'node:fs/promises';
import { join, resolve, relative, sep } from 'node:path';
import { tmpdir } from 'node:os';
const sha=b=>createHash('sha256').update(b).digest('hex');
const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const key=x=>typeof x==='string'&&x.length>0&&x.length<=1024&&!x.includes('\\')&&!x.includes('\0')&&!x.startsWith('/')&&x.split('/').every(p=>p&&p!=='.'&&p!=='..');
async function walk(root,dir=root){
 const out=[];
 for(const entry of await readdir(dir,{withFileTypes:true})){
  const p=join(dir,entry.name);
  assert.ok(!entry.isSymbolicLink(),'Symlink não permitido');
  if(entry.isDirectory())out.push(...await walk(root,p));
  else {assert.ok(entry.isFile(),'Objeto não regular');out.push(relative(root,p).split(sep).join('/'));}
 }
 return out.sort();
}
async function manifest(dir){
 const root=resolve(dir);
 assert.ok((await lstat(root)).isDirectory(),'Raiz inválida');
 const metaPath=join(root,'metadata.json');
 assert.ok((await lstat(metaPath)).isFile(),'Metadados devem ser arquivo regular');
 const meta=JSON.parse(await readFile(metaPath,'utf8'));
 assert.deepEqual(Object.keys(meta).sort(),['buckets','identities','memberships','objects','users','version']);
 assert.equal(meta.version,1);
 const unique=(rows,id)=>{const m=new Map();for(const x of rows){const k=id(x);assert.ok(!m.has(k),'Identificador duplicado');m.set(k,x);}return m;};
 const users=unique(meta.users,x=>x.id);for(const x of users.values()){assert.deepEqual(Object.keys(x),['id']);assert.ok(uuid(x.id));}
 const identities=unique(meta.identities,x=>x.id);
 for(const x of identities.values()){assert.deepEqual(Object.keys(x).sort(),['id','provider','user_id']);assert.ok(uuid(x.id)&&users.has(x.user_id)&&typeof x.provider==='string'&&x.provider.length>0);}
 const memberships=unique(meta.memberships,x=>x.user_id+'|'+x.empresa_id);
 for(const x of memberships.values()){assert.deepEqual(Object.keys(x).sort(),['empresa_id','nivel','user_id']);assert.ok(users.has(x.user_id)&&uuid(x.empresa_id)&&Number.isInteger(x.nivel)&&x.nivel>=1&&x.nivel<=8);}
 const buckets=unique(meta.buckets,x=>x.id);
 for(const x of buckets.values()){assert.deepEqual(Object.keys(x).sort(),['id','public']);assert.ok(key(x.id)&&!x.id.includes('/')&&typeof x.public==='boolean');}
 const objects=unique(meta.objects,x=>x.bucket+'/'+x.path);
 for(const x of objects.values()){assert.deepEqual(Object.keys(x).sort(),['bucket','path','sha256','size']);assert.ok(buckets.has(x.bucket)&&key(x.path)&&Number.isSafeInteger(x.size)&&x.size>=0&&/^[a-f0-9]{64}$/.test(x.sha256));}
 const bytesRoot=join(root,'objects');assert.ok((await lstat(bytesRoot)).isDirectory());
 assert.deepEqual(await walk(bytesRoot),[...objects.keys()].sort(),'Objetos ausentes ou excedentes');
 for(const [k,x] of objects){
  const file=join(bytesRoot,k),stat=await lstat(file);
  assert.ok(stat.isFile(),'Objeto não regular');
  assert.equal(stat.size,x.size,'Tamanho divergente');
  const hash=createHash('sha256');let length=0;
  for await(const chunk of createReadStream(file)){length+=chunk.length;hash.update(chunk);}
  assert.equal(length,x.size,'Tamanho divergente');
  assert.equal(hash.digest('hex'),x.sha256,'Hash divergente');
 }
 const stable=rows=>rows.map(x=>JSON.stringify(Object.fromEntries(Object.entries(x).sort(([a],[b])=>a.localeCompare(b))))).sort();
 return Object.fromEntries(Object.entries(meta).map(([k,v])=>[k,Array.isArray(v)?stable(v):v]));
}
async function verify(a,b){assert.deepEqual(await manifest(a),await manifest(b),'Metadados restaurados divergem');}
async function selfTest(){
 const root=await mkdtemp(join(tmpdir(),'ewgest-recovery-ci-'));
 try{
 const a=join(root,'source'),b=join(root,'restored');
 const u='10000000-0000-0000-0000-000000000001',e='20000000-0000-0000-0000-000000000001';
 const bytes=Buffer.from('Anexo sintético CI\n');
 const meta={version:1,users:[{id:u}],identities:[{id:'30000000-0000-0000-0000-000000000001',user_id:u,provider:'email'}],memberships:[{user_id:u,empresa_id:e,nivel:3}],buckets:[{id:'privado',public:false}],objects:[{bucket:'privado',path:'obras/arquivo.txt',size:bytes.length,sha256:sha(bytes)}]};
 await mkdir(join(a,'objects/privado/obras'),{recursive:true});
 await writeFile(join(a,'metadata.json'),JSON.stringify(meta));await writeFile(join(a,'objects/privado/obras/arquivo.txt'),bytes);
 await cp(a,b,{recursive:true});await verify(a,b);
 await writeFile(join(b,'objects/privado/obras/arquivo.txt'),Buffer.alloc(bytes.length));await assert.rejects(()=>verify(a,b),/Hash divergente/);
 await writeFile(join(b,'objects/privado/obras/arquivo.txt'),bytes);
 await writeFile(join(b,'metadata.json'),JSON.stringify({...meta,memberships:[{...meta.memberships[0],nivel:1}]}));await assert.rejects(()=>verify(a,b),/Metadados restaurados divergem/);
 await writeFile(join(b,'metadata.json'),JSON.stringify({...meta,objects:[{...meta.objects[0],path:'../arquivo.txt'}]}));await assert.rejects(()=>verify(a,b));
 await writeFile(join(b,'metadata.json'),JSON.stringify(meta));await rm(join(b,'objects/privado/obras/arquivo.txt'));await assert.rejects(()=>verify(a,b),/Objetos ausentes/);
 await symlink(join(a,'objects/privado/obras/arquivo.txt'),join(b,'objects/privado/obras/arquivo.txt'));await assert.rejects(()=>verify(a,b),/Symlink/);
 await rm(join(b,'objects/privado/obras/arquivo.txt'));await writeFile(join(b,'objects/privado/obras/arquivo.txt'),bytes);
 await rm(join(b,'metadata.json'));await symlink(join(a,'metadata.json'),join(b,'metadata.json'));await assert.rejects(()=>verify(a,b),/arquivo regular/);
 console.log('PASS: contrato offline sintético, hash, ausência de arquivo, alteração de nível, caminhos inválidos e symlinks');
 }finally{await rm(root,{recursive:true,force:true});}
}
const args=process.argv.slice(2);
if(args.length===1&&args[0]==='--self-test')await selfTest();
else if(args.length===2){await verify(args[0],args[1]);console.log('PASS: manifests and bytes equivalent; authentication not tested');}
else throw Error('Uso: --self-test ou <exportacao-original> <exportacao-restaurada>');
