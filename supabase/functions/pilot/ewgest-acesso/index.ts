// PILOTO: only for ewgest-restauracao-teste; never deploy to production.
import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
const url = Deno.env.get('SUPABASE_URL');
const key = Deno.env.get('SUPABASE_ANON_KEY');
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const origin = 'https://ewgest-piloto-gvg.pages.dev';
if (url !== 'https://evvoqgkldmpesmyyivzt.supabase.co' || !key || !service) throw new Error('Destino de homologação inválido');
const opts = {auth:{persistSession:false,autoRefreshToken:false}};
const admin = createClient(url,service,opts);
const fields = 'usuario_id,empresa_id,login,nome,perfil,nivel_acesso,ativo,criado_em,excluido_em';
function response(req:Request,status:number,data:unknown) {
 const headers = new Headers({'Cache-Control':'no-store, private','Content-Type':'application/json; charset=utf-8','Vary':'Origin','X-Content-Type-Options':'nosniff','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info'});
 if(req.headers.get('origin')===origin) headers.set('Access-Control-Allow-Origin',origin);
 return new Response(status===204?null:JSON.stringify(data),{status,headers});
}
function publicAccount(a:any) {
 return {usuario_id:a.usuario_id,login:a.login,nome:a.nome,perfil:a.perfil,nivel_acesso:a.nivel_acesso,ativo:a.ativo,criado_em:a.criado_em};
}
async function syntheticCompany(id:string) {
 const {data,error}=await admin.from('empresas').select('nome').eq('id',id).maybeSingle();
 return !error && ['EWGEST PILOTO SINTETICO A','EWGEST PILOTO SINTETICO B'].includes(data?.nome);
}
Deno.serve(async (req:Request)=>{
 const send=(status:number,data:unknown)=>response(req,status,data);
 if(req.headers.get('origin')!==origin) return send(403,{error:'Origem não autorizada.'});
 if(req.method==='OPTIONS') return send(204,null);
 if(req.method!=='POST') return send(405,{error:'Método não permitido.'});
 let body:any;
 try {
  const raw=await req.text(); if(raw.length>18000) return send(413,{error:'Requisição muito grande.'});
  body=JSON.parse(raw); if(!body || typeof body!=='object'||Array.isArray(body)) throw Error();
 } catch {return send(400,{error:'Requisição inválida.'});}
 try {
  if(body.acao==='entrar'){
   const invalid=()=>send(401,{error:'Usuário ou senha inválidos.'});
   if(typeof body.login!=='string'||typeof body.senha!=='string'||body.senha.length>128) return invalid();
   const login=body.login.normalize('NFKC').trim().replace(/\s+/g,' ').toLocaleLowerCase('pt-BR');
   if(login.length<3||login.length>100||!/^[\p{L}\p{N} ._@-]+$/u.test(login)) return invalid();
   const {data:a,error}=await admin.from('usuarios_login').select('usuario_id,empresa_id,ativo,excluido_em').eq('login_chave',login).maybeSingle();
   if(error||!a?.ativo||a.excluido_em||!await syntheticCompany(a.empresa_id)) return invalid();
   const {data:u,error:ue}=await admin.auth.admin.getUserById(a.usuario_id);
   if(ue||!u?.user?.email) return invalid();
   const {data:s,error:se}=await createClient(url,key,opts).auth.signInWithPassword({email:u.user.email,password:body.senha});
   if(se||!s?.session?.access_token) return invalid();
   return send(200,{access_token:s.session.access_token,refresh_token:s.session.refresh_token,expires_in:s.session.expires_in,token_type:s.session.token_type,user:s.session.user});
  }
  const authorization=req.headers.get('authorization')||'';
  if(!authorization.startsWith('Bearer ')) return send(401,{error:'Acesse sua conta novamente.'});
  const client=createClient(url,key,{...opts,global:{headers:{Authorization:authorization}}});
  const {data:{user},error:authError}=await client.auth.getUser(authorization.slice(7));
  if(authError||!user) return send(401,{error:'Sessão inválida. Entre novamente.'});
  const {data:sessionOk,error:sessionError}=await client.rpc('ew_sessao_eh_atual');
  if(sessionError||sessionOk!==true) return send(401,{error:'Sessão substituída ou inválida. Entre novamente.'});
  const {data:a,error:accountError}=await client.from('usuarios_login').select(fields).eq('usuario_id',user.id).maybeSingle();
  if(accountError||!a?.ativo||a.excluido_em||!await syntheticCompany(a.empresa_id)) return send(403,{error:'Usuário sem acesso ativo ao piloto.'});
  const {data:m,error:me}=await client.from('usuarios_empresas').select('empresa_id,perfil,nivel_acesso').eq('usuario_id',user.id).eq('empresa_id',a.empresa_id).maybeSingle();
  if(me||!m||m.perfil!==a.perfil||m.nivel_acesso!==a.nivel_acesso) return send(403,{error:'Vínculo não autorizado.'});
  if(body.acao==='meu_perfil') return send(200,{usuario:publicAccount(a)});
  const {data:access,error:ae}=await client.rpc('ew_meu_nivel',{p_empresa_id:a.empresa_id});
  if(ae||access?.nivel!==a.nivel_acesso||access?.flags?.['usuarios.gerenciar']!==true) return send(403,{error:'Sem permissão para administrar usuários.'});
  if(body.acao==='listar'){
   const {data:rows,error:re}=await client.from('usuarios_login').select(fields).eq('empresa_id',a.empresa_id).is('excluido_em',null).order('login');
   if(re) return send(503,{error:'Falha ao consultar usuários.'});
   return send(200,{usuarios:(rows||[]).map(publicAccount)});
  }
  // Explicit hold: account mutations require atomic membership and real cross-company tests.
  return send(409,{error:'Alterações de usuários temporariamente bloqueadas na homologação.'});
 } catch {return send(503,{error:'Não foi possível concluir a operação. Tente novamente.'});}
});
