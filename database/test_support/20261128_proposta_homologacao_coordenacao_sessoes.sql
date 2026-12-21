-- PROPOSTA privada, exclusivamente ensaio. Não substituir RPC implantada.
-- Pré-requisito: esquema e transições do PR #195. Nenhuma concessão às roles API.
CREATE FUNCTION ew_acesso_interna.controlar_sessao_coordenada(p_acao text)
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
 if p_acao is null or p_acao not in ('consultar','assumir','validar','sair')
 then raise exception 'Operação de sessão inválida.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text,776661));
 -- Evita criar controle para contas suspensas ou desvinculadas.
 select exists (
  select 1 from public.usuarios_login ul
  join public.usuarios_empresas ue on ue.usuario_id=ul.usuario_id and ue.empresa_id=ul.empresa_id
  where ul.usuario_id=v_uid and ul.ativo and ul.excluido_em is null
    and ue.perfil=ul.perfil and ue.nivel_acesso=ul.nivel_acesso
 ) into v_login_ativo;
 if not v_login_ativo then raise exception 'Usuário sem acesso ativo.';end if;
 -- Não confundir um token assinado já encerrado com sessão ativa no Auth.
 if not exists(select 1 from auth.sessions a join auth.users u on u.id=a.user_id where a.id=v_session and a.user_id=v_uid and (a.not_after is null or a.not_after>now()) and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now()))
 then raise exception 'Sessão de autenticação expirada ou encerrada.';end if;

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
end;$function$;

REVOKE ALL ON FUNCTION ew_acesso_interna.controlar_sessao_coordenada(text) FROM PUBLIC,anon,authenticated,service_role;

-- Wrapper de ensaio que coordena as transições locais com a mesma trava da sessão.
CREATE FUNCTION ew_acesso_interna.transicao_coordenada(p_empresa uuid,p_operacao uuid,p_usuario uuid,p_acao text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE a uuid:=auth.uid(); x uuid;
BEGIN
 IF a IS NULL OR p_usuario IS NULL OR p_empresa IS NULL OR p_operacao IS NULL OR p_acao IS NULL OR p_acao NOT IN ('desativar','reativar','excluir') THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 -- Ordem determinística de atores e alvos, antes de travas de linhas.
 FOR x IN SELECT DISTINCT id FROM unnest(ARRAY[a,p_usuario]) id ORDER BY id LOOP
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(x::text,776661));
 END LOOP;
 RETURN ew_acesso_interna.transicao_usuario_registrada(p_empresa,p_operacao,p_usuario,p_acao);
END;$fn$;
REVOKE ALL ON FUNCTION ew_acesso_interna.transicao_coordenada(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
