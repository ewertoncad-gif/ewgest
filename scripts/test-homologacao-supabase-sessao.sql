-- Isolated synthetic tables; never apply this file to a hosted database.
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'postgres' OR to_regclass('public.usuarios_login') IS NOT NULL THEN RAISE EXCEPTION 'Fixture exige stack Supabase descartável vazia';END IF;
END $guard$;
CREATE TABLE public.usuarios_login(usuario_id uuid,empresa_id uuid,perfil text,ativo boolean,excluido_em timestamptz,nivel_acesso smallint,PRIMARY KEY(usuario_id,empresa_id));
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint,PRIMARY KEY(usuario_id,empresa_id));
CREATE TABLE public.ew_niveis_permissoes(empresa_id uuid,nivel smallint,chave text,permitido boolean,PRIMARY KEY(empresa_id,nivel,chave));
CREATE TABLE public.ew_sessoes_unicas(usuario_id uuid PRIMARY KEY,sessao_auth_id uuid,assumida_em timestamptz,ultima_verificacao_em timestamptz);
CREATE TABLE public.ew_ci_documentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,descricao text NOT NULL);
ALTER TABLE public.usuarios_login ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.usuarios_empresas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_niveis_permissoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_sessoes_unicas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_ci_documentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.usuarios_login,public.usuarios_empresas,public.ew_niveis_permissoes,public.ew_sessoes_unicas,public.ew_ci_documentos FROM PUBLIC,anon,authenticated,service_role;
-- Actual definitions read from the isolated hosted restoration catalog; only the session check is hardened.
CREATE OR REPLACE FUNCTION public.ew_sessao_eh_atual()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select (select auth.uid()) is not null
 and nullif((select auth.jwt())->>'session_id','') is not null
 and exists (
  select 1 from auth.sessions a where a.user_id=(select auth.uid())
    and a.id=((select auth.jwt())->>'session_id')::uuid
 )
 and exists (
  select 1 from public.ew_sessoes_unicas s where s.usuario_id=(select auth.uid())
    and s.sessao_auth_id=((select auth.jwt())->>'session_id')::uuid
 );
$function$
;
CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (select auth.uid()) is null or not public.ew_sessao_eh_atual() then
   raise exception 'EWGEST_SESSAO_SUBSTITUIDA: esta conta está conectada em outro dispositivo.'
     using errcode='P0001';
 end if;
end;$function$
;
CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(
 SELECT 1 FROM public.usuarios_login ul
 JOIN public.usuarios_empresas ue ON ue.usuario_id=ul.usuario_id AND ue.empresa_id=ul.empresa_id
 JOIN public.ew_niveis_permissoes np ON np.empresa_id=ue.empresa_id
  AND np.nivel=ue.nivel_acesso AND np.chave=p_chave AND np.permitido
 WHERE ul.usuario_id=(SELECT auth.uid()) AND ul.empresa_id=p_empresa_id
  AND ul.ativo AND ul.excluido_em IS NULL AND ue.perfil=ul.perfil
  AND ue.nivel_acesso=ul.nivel_acesso
  AND public.ew_sessao_eh_atual()
 );
$function$
;
CREATE OR REPLACE FUNCTION public.ew_controlar_sessao_unica(p_acao text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=(select auth.uid());v_session uuid;
 v_active uuid;v_login_ativo boolean;
begin
 if v_uid is null then raise exception 'Sessão não autenticada.';end if;
 if nullif((select auth.jwt())->>'session_id','') is null
 then raise exception 'Token sem identidade de sessão.';end if;
 v_session:=((select auth.jwt())->>'session_id')::uuid;
 if p_acao not in ('consultar','assumir','validar','sair')
 then raise exception 'Operação de sessão inválida.';end if;
 -- Evita criar controle para contas suspensas ou desvinculadas.
 select exists (
  select 1 from public.usuarios_login ul
  join public.usuarios_empresas ue on ue.usuario_id=ul.usuario_id and ue.empresa_id=ul.empresa_id
  where ul.usuario_id=v_uid and ul.ativo
 ) into v_login_ativo;
 if not v_login_ativo then raise exception 'Usuário sem acesso ativo.';end if;
 -- Não confundir um token assinado já encerrado com sessão ativa no Auth.
 if not exists(select 1 from auth.sessions a where a.id=v_session and a.user_id=v_uid)
 then raise exception 'Sessão de autenticação expirada ou encerrada.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text,776661));
 select sessao_auth_id into v_active from public.ew_sessoes_unicas
 where usuario_id=v_uid for update;
 if p_acao='validar' then
   return jsonb_build_object('autorizado',v_active is not distinct from v_session and v_active is not null,
    'estado',case when v_active=v_session then 'ativa' else 'substituida' end);
 end if;
 if p_acao='sair' then
   delete from public.ew_sessoes_unicas where usuario_id=v_uid and sessao_auth_id=v_session;
   return jsonb_build_object('autorizado',true,'estado','saida_registrada');
 end if;
 if v_active=v_session then
   update public.ew_sessoes_unicas set ultima_verificacao_em=now() where usuario_id=v_uid;
   return jsonb_build_object('autorizado',true,'estado','ativa');
 end if;
 if v_active is not null and p_acao='consultar' then
   return jsonb_build_object('autorizado',false,'estado','outro_dispositivo');
 end if;
 insert into public.ew_sessoes_unicas(usuario_id,sessao_auth_id,assumida_em,ultima_verificacao_em)
 values(v_uid,v_session,now(),now())
 on conflict(usuario_id) do update set sessao_auth_id=excluded.sessao_auth_id,
 assumida_em=excluded.assumida_em,ultima_verificacao_em=excluded.ultima_verificacao_em;
 return jsonb_build_object('autorizado',true,'estado',
  case when v_active is null then 'iniciada' else 'substituida_anterior' end);
end;$function$
;
REVOKE ALL ON FUNCTION public.ew_sessao_eh_atual(),public.ew_exigir_sessao_atual(),public.ew_pode(uuid,text),public.ew_controlar_sessao_unica(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_sessao_eh_atual(),public.ew_exigir_sessao_atual(),public.ew_pode(uuid,text),public.ew_controlar_sessao_unica(text) TO authenticated;
GRANT SELECT ON public.ew_ci_documentos TO authenticated;
CREATE POLICY ci_documentos_leitura ON public.ew_ci_documentos FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'financeiro.consultar'));
NOTIFY pgrst,'reload schema';
COMMIT;
