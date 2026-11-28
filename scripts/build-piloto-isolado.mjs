import {readFile,writeFile,mkdir,lstat,readdir} from 'node:fs/promises';
import {resolve,dirname,basename,sep} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const approved='evvoqgkldmpesmyyivzt',production='knsmefqcdvxacvdauezu';
const die=m=>{throw Error(m)};
const origin='https://'+approved+'.supabase.co';
const target=process.env.EWGEST_PILOT_PROJECT_REF;
if(target!==approved||target===production)die('Destino não autorizado. Use exclusivamente o projeto isolado de restauração.');
const key=process.env.EWGEST_PILOT_PUBLIC_KEY||'';
if(!key)die('Chave pública de homologação ausente.');
// Legacy anon JWT: check its public payload, not its signature; never accept service_role.
if(key.startsWith('eyJ')){
 let payload;try{payload=JSON.parse(Buffer.from(key.split('.')[1],'base64url').toString('utf8'))}catch{die('JWT inválido.')}
 if(payload?.role!=='anon'||payload?.ref!==approved)die('JWT não é a chave anon do projeto de homologação.');
}else if(!/^sb_publishable_[A-Za-z0-9_-]{20,200}$/.test(key))die('Somente chave anon/publishable. Segredos são proibidos.');
const out=resolve(process.argv[2]||resolve(root,'dist-piloto-isolado'));
if(out===root||!out.startsWith(root+sep)||basename(out)!=='dist-piloto-isolado')die('Use um diretório novo, dist-piloto-isolado, dentro do repositório.');
// Never overwrite previous files or remove directories.
await mkdir(out,{recursive:false});
const appOriginal=await readFile(resolve(root,'app.html'),'utf8');
const exactly=(s,re,value)=>{const matches=[...s.matchAll(re)];if(matches.length!==1)die('Contrato de compilação divergente: '+re.source);return s.replace(re,()=>value)};
let app=exactly(appOriginal,/const API_BASE\s*=\s*['"][^'"]+['"];/g,'const API_BASE = '+JSON.stringify(origin)+';');
app=exactly(app,/const PUBLIC_KEY\s*=\s*['"][^'"]+['"];/g,'const PUBLIC_KEY = '+JSON.stringify(key)+';');
app=app.replaceAll('ewgest_session_v3','ewgest_piloto_session_v1');
app=app.replace(/<script\b[^>]*src="\/pwa-install\.js[^"]*"[^>]*><\/script>/gi,'').replace(/<link\b[^>]*rel="manifest"[^>]*>/gi,'');
app=exactly(app,/<section id="financeiroEmpresa" class="hidden">/g,'<section id="financeiroEmpresa" class="hidden" data-endpoint-piloto="1">');
// Installation-specific fixture endpoints are not yet consolidated: do not activate installation pilot.
app=exactly(app,/<\/head>\s*\n<body>\s*\n<div class="wrap">/g,'</head>\n<body>'+'<div role="status" style="position:sticky;top:0;z-index:10000;background:#673e10;color:white;padding:9px;text-align:center;font-weight:700">EWGEST — HOMOLOGAÇÃO ISOLADA. Não utilize dados nem credenciais de produção.</div>\n<div class="wrap">');
const guard=s=>{if(s.includes(production)||s.includes('https://ewgest.com.br/rest/')||s.includes('sb_secret_'))die('Referência de produção ou segredo encontrada em arquivo piloto.');};
guard(app);
const csp="default-src 'self'; connect-src 'self' "+origin+" wss://"+approved+".supabase.co; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; media-src 'self' blob:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'";
app=exactly(app,/^([\s\S]{0,100}?)<head>/gi,app.slice(0,app.indexOf('<head>'))+'<head><meta name="robots" content="noindex,nofollow"><meta http-equiv="Content-Security-Policy" content="'+csp.replace("; frame-ancestors 'none'","")+'">');
await writeFile(resolve(out,'app.html'),app,{flag:'wx'});
await mkdir(resolve(out,'app'));await writeFile(resolve(out,'app','index.html'),app,{flag:'wx'});
await writeFile(resolve(out,'index.html'),'<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="robots" content="noindex,nofollow"><title>EWGEST — Piloto</title><meta http-equiv="refresh" content="0;url=/app"><a href="/app">Abrir homologação</a></html>',{flag:'wx'});
const files=new Set([...app.matchAll(/(?:src|href)="(\/(?:assets|icons)\/[^"?#]+)(?:\?[^"]*)?"/g)].map(m=>m[1].slice(1)));
if(files.size<20)die('Lista de assets incompleta.');
for(const relative of files){
 if(!/^(assets|icons)\/[a-zA-Z0-9_.\/-]+$/.test(relative)||relative.includes('..'))die('Caminho inválido: '+relative);
 const from=resolve(root,relative),to=resolve(out,relative);
 if(!(await lstat(from)).isFile())die('Asset não regular: '+relative);
 const data=await readFile(from);
 if(/\.(js|css|html|json|svg)$/i.test(relative))guard(data.toString('utf8'));
 await mkdir(dirname(to),{recursive:true});await writeFile(to,data,{flag:'wx'});
}
await writeFile(resolve(out,'_headers'),'/*\n  Content-Security-Policy: '+csp+'\n  Cache-Control: no-store\n  X-Robots-Tag: noindex, nofollow\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: no-referrer\n',{flag:'wx'});
console.log('Piloto estático isolado gerado; nenhuma publicação ou chamada ao Supabase realizada.');
