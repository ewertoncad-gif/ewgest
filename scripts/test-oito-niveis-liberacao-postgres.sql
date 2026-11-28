\set ON_ERROR_STOP on
-- Banco descartável, sem nomes ou IDs reais de usuários. Flags vigentes na 46.29.94.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('session_id',nullif(current_setting('test.session',true),'')) $$;
CREATE TABLE public.usuarios_login(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint,ativo boolean,excluido_em timestamptz,PRIMARY KEY(usuario_id,empresa_id));
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint,PRIMARY KEY(usuario_id,empresa_id));
CREATE TABLE public.ew_niveis_permissoes(empresa_id uuid,nivel smallint,chave text,permitido boolean,PRIMARY KEY(empresa_id,nivel,chave));
CREATE TABLE public.ew_sessoes_unicas(usuario_id uuid PRIMARY KEY,sessao_auth_id uuid);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,quantidade integer,qtd_liberada integer,descricao text);
CREATE TABLE public.liberacoes_corte(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),esquadria_id uuid,quantidade integer,data_liberacao date,usuario_id uuid,fabrica text,tipo_componente text,cancelado_em timestamptz);
CREATE OR REPLACE FUNCTION public.ew_sessao_eh_atual()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select (select auth.uid()) is not null
 and nullif((select auth.jwt())->>'session_id','') is not null
 and exists (
  select 1 from public.ew_sessoes_unicas s where s.usuario_id=(select auth.uid())
    and s.sessao_auth_id=((select auth.jwt())->>'session_id')::uuid
 );
$function$;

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
$function$;

CREATE OR REPLACE FUNCTION public.ew_pode_atual(p_chave text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS (SELECT 1 FROM public.usuarios_login ul
 WHERE ul.usuario_id=(SELECT auth.uid())
 AND public.ew_pode(ul.empresa_id,p_chave));
$function$;

CREATE OR REPLACE FUNCTION public.ew_exigir_permissao(p_chave text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 BEGIN
 IF NOT public.ew_pode_atual(p_chave) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: acesso % não autorizado para seu nível.',p_chave;
 END IF;
 END;
$function$;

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
end;$function$;

CREATE OR REPLACE FUNCTION public.ew_registrar_liberacao_componente(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text, p_componente text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_e public.esquadrias%rowtype;
 v_tipo text:=lower(btrim(coalesce(p_componente,'')));
 v_fabrica text:=upper(btrim(coalesce(p_fabrica,'')));
 v_c integer;v_m integer;v_f integer;v_frame integer;v_folhas integer;
 v_id uuid;
begin
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
 perform public.ew_exigir_sessao_atual();
 if v_uid is null then raise exception 'Entre no sistema para registrar uma liberação.';end if;
 if p_quantidade is null or p_quantidade<1 or p_quantidade>100000
 then raise exception 'Informe quantidade inteira e positiva.';end if;
 if p_data_liberacao is null or p_data_liberacao>current_date or p_data_liberacao<date '2000-01-01'
 then raise exception 'Data de liberação inválida.';end if;
 if v_tipo<>'completo'
 then raise exception 'A liberação deve ser da esquadria completa.';end if;
 if v_fabrica<>'' and v_fabrica not in ('AFOGADOS','IMBIRIBEIRA')
 then raise exception 'Fábrica inválida.';end if;
 select * into v_e from public.esquadrias where id=p_esquadria_id for update;
 if not found then raise exception 'Esquadria não encontrada.';end if;
 if not exists(select 1 from public.usuarios_empresas ue where ue.usuario_id=v_uid
   and ue.empresa_id=v_e.empresa_id and public.ew_pode(v_e.empresa_id,'liberacoes.criar'))
 then raise exception 'Usuário não autorizado para liberar esta esquadria.';end if;
 if v_tipo<>'completo' and
    (v_e.descricao !~* '[0-9]{1,2}[[:space:]-]*FOLHA' or
     v_e.descricao ~* 'MAXIM[[:space:]-]*AR')
 then raise exception 'Esta esquadria deve ser liberada como conjunto completo.';end if;
 select coalesce(sum(quantidade) filter(where tipo_componente='completo'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='marco'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='folhas'),0)::integer
   into v_c,v_m,v_f from public.liberacoes_corte
  where esquadria_id=p_esquadria_id and cancelado_em is null;
 v_frame:=v_c+v_m+(case when v_tipo in ('completo','marco') then p_quantidade else 0 end);
 v_folhas:=v_c+v_f+(case when v_tipo in ('completo','folhas') then p_quantidade else 0 end);
 if v_frame>v_e.quantidade or v_folhas>v_e.quantidade then
   raise exception 'Quantidade excede o saldo desta parte. Marcos disponíveis: %, conjuntos de folhas disponíveis: %.',
   v_e.quantidade-v_c-v_m,v_e.quantidade-v_c-v_f;
 end if;
 insert into public.liberacoes_corte
  (esquadria_id,quantidade,data_liberacao,usuario_id,fabrica,tipo_componente)
 values(p_esquadria_id,p_quantidade,p_data_liberacao,v_uid,
        nullif(v_fabrica,''),v_tipo)
 returning id into v_id;
 -- qtd_liberada permanece inteira: conta unidades com pelo menos uma parte liberada.
 -- Para a AREA liberada usa-se 100% completo, 50% marco e 50% folhas.
 update public.esquadrias set qtd_liberada=greatest(v_frame,v_folhas)
 where id=p_esquadria_id;
 return jsonb_build_object('registro_id',v_id,'quantidade_liberada',p_quantidade,
  'tipo_componente',v_tipo,'fabrica',nullif(v_fabrica,''),
  'marcos_liberados',v_frame,'conjuntos_folhas_liberados',v_folhas,
  'saldo_marcos',v_e.quantidade-v_frame,'saldo_folhas',v_e.quantidade-v_folhas);
end;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_liberacao_corte_fabrica(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select public.ew_registrar_liberacao_componente(
 p_esquadria_id,p_quantidade,p_data_liberacao,p_fabrica,'completo');
$function$;

INSERT INTO public.ew_niveis_permissoes SELECT '00000000-0000-0000-0000-000000000001'::uuid,v.nivel,v.chave,v.permitido FROM (VALUES
(1,'auditoria.consultar',true),
(1,'cadastros.composicao_consultar',true),
(1,'cadastros.composicao_editar',true),
(1,'cadastros.consultar',true),
(1,'cadastros.editar',true),
(1,'compras.agrupar',true),
(1,'compras.aprovar_pedido',true),
(1,'compras.classificar_nota_avulsa',true),
(1,'compras.consultar',true),
(1,'compras.consultar_valores',true),
(1,'compras.cotacao_excel',true),
(1,'compras.cotar',true),
(1,'compras.gerenciar_grupos',true),
(1,'compras.historico_precos',true),
(1,'compras.pedir',true),
(1,'compras.receber',true),
(1,'compras.replicar_cotacao',true),
(1,'compras.solicitar',true),
(1,'estoque.baixar',true),
(1,'estoque.consultar',true),
(1,'estoque.estornar',true),
(1,'estoque.gerenciar_locais',true),
(1,'estoque.receber',true),
(1,'estoque.transferir_galpoes',true),
(1,'estoque.transferir_obras',true),
(1,'ferramentas.cadastrar',true),
(1,'ferramentas.consultar',true),
(1,'ferramentas.devolver',true),
(1,'ferramentas.entregar',true),
(1,'ferramentas.estornar',true),
(1,'ferramentas.ocorrencias',true),
(1,'financeiro.cancelar_despesas',true),
(1,'financeiro.cancelar_faturamento',true),
(1,'financeiro.consultar',true),
(1,'financeiro.despesas',true),
(1,'financeiro.faturar',true),
(1,'liberacoes.cancelar',true),
(1,'liberacoes.consultar',true),
(1,'liberacoes.criar',true),
(1,'niveis.gerenciar',true),
(1,'obras.consultar',true),
(1,'obras.estornar',true),
(1,'obras.importar',true),
(1,'relatorios.financeiros',true),
(1,'relatorios.operacionais',true),
(1,'rh.consultar',true),
(1,'rh.estornar_folha',true),
(1,'rh.estornar_horas',true),
(1,'rh.folha',true),
(1,'rh.funcionarios',true),
(1,'rh.horas',true),
(1,'romaneios.adiantar_numeracao',true),
(1,'romaneios.cancelar',true),
(1,'romaneios.consultar',true),
(1,'romaneios.emitir',true),
(1,'romaneios.historico_numeracao',true),
(1,'romaneios.juntar',true),
(1,'romaneios.transferir',true),
(1,'usuarios.gerenciar',true),
(2,'auditoria.consultar',true),
(2,'cadastros.composicao_consultar',true),
(2,'cadastros.composicao_editar',true),
(2,'cadastros.consultar',true),
(2,'cadastros.editar',true),
(2,'compras.agrupar',true),
(2,'compras.aprovar_pedido',true),
(2,'compras.classificar_nota_avulsa',true),
(2,'compras.consultar',true),
(2,'compras.consultar_valores',true),
(2,'compras.cotacao_excel',true),
(2,'compras.cotar',true),
(2,'compras.gerenciar_grupos',false),
(2,'compras.historico_precos',true),
(2,'compras.pedir',true),
(2,'compras.receber',true),
(2,'compras.replicar_cotacao',true),
(2,'compras.solicitar',true),
(2,'estoque.baixar',true),
(2,'estoque.consultar',true),
(2,'estoque.estornar',true),
(2,'estoque.gerenciar_locais',true),
(2,'estoque.receber',true),
(2,'estoque.transferir_galpoes',true),
(2,'estoque.transferir_obras',true),
(2,'ferramentas.cadastrar',false),
(2,'ferramentas.consultar',false),
(2,'ferramentas.devolver',false),
(2,'ferramentas.entregar',false),
(2,'ferramentas.estornar',false),
(2,'ferramentas.ocorrencias',false),
(2,'financeiro.cancelar_despesas',false),
(2,'financeiro.cancelar_faturamento',false),
(2,'financeiro.consultar',true),
(2,'financeiro.despesas',true),
(2,'financeiro.faturar',true),
(2,'liberacoes.cancelar',true),
(2,'liberacoes.consultar',true),
(2,'liberacoes.criar',true),
(2,'niveis.gerenciar',false),
(2,'obras.consultar',true),
(2,'obras.estornar',true),
(2,'obras.importar',true),
(2,'relatorios.financeiros',true),
(2,'relatorios.operacionais',true),
(2,'rh.consultar',false),
(2,'rh.estornar_folha',false),
(2,'rh.estornar_horas',false),
(2,'rh.folha',false),
(2,'rh.funcionarios',false),
(2,'rh.horas',false),
(2,'romaneios.adiantar_numeracao',true),
(2,'romaneios.cancelar',true),
(2,'romaneios.consultar',true),
(2,'romaneios.emitir',true),
(2,'romaneios.historico_numeracao',true),
(2,'romaneios.juntar',true),
(2,'romaneios.transferir',true),
(2,'usuarios.gerenciar',true),
(3,'auditoria.consultar',false),
(3,'cadastros.composicao_consultar',true),
(3,'cadastros.composicao_editar',false),
(3,'cadastros.consultar',true),
(3,'cadastros.editar',false),
(3,'compras.agrupar',false),
(3,'compras.aprovar_pedido',false),
(3,'compras.classificar_nota_avulsa',false),
(3,'compras.consultar',true),
(3,'compras.consultar_valores',false),
(3,'compras.cotacao_excel',false),
(3,'compras.cotar',false),
(3,'compras.gerenciar_grupos',false),
(3,'compras.historico_precos',false),
(3,'compras.pedir',false),
(3,'compras.receber',false),
(3,'compras.replicar_cotacao',false),
(3,'compras.solicitar',true),
(3,'estoque.baixar',false),
(3,'estoque.consultar',true),
(3,'estoque.estornar',false),
(3,'estoque.gerenciar_locais',false),
(3,'estoque.receber',false),
(3,'estoque.transferir_galpoes',false),
(3,'estoque.transferir_obras',false),
(3,'ferramentas.cadastrar',false),
(3,'ferramentas.consultar',false),
(3,'ferramentas.devolver',false),
(3,'ferramentas.entregar',false),
(3,'ferramentas.estornar',false),
(3,'ferramentas.ocorrencias',false),
(3,'financeiro.cancelar_despesas',false),
(3,'financeiro.cancelar_faturamento',false),
(3,'financeiro.consultar',false),
(3,'financeiro.despesas',false),
(3,'financeiro.faturar',false),
(3,'liberacoes.cancelar',false),
(3,'liberacoes.consultar',true),
(3,'liberacoes.criar',true),
(3,'niveis.gerenciar',false),
(3,'obras.consultar',true),
(3,'obras.estornar',false),
(3,'obras.importar',true),
(3,'relatorios.financeiros',false),
(3,'relatorios.operacionais',true),
(3,'rh.consultar',false),
(3,'rh.estornar_folha',false),
(3,'rh.estornar_horas',false),
(3,'rh.folha',false),
(3,'rh.funcionarios',false),
(3,'rh.horas',false),
(3,'romaneios.adiantar_numeracao',false),
(3,'romaneios.cancelar',false),
(3,'romaneios.consultar',true),
(3,'romaneios.emitir',true),
(3,'romaneios.historico_numeracao',true),
(3,'romaneios.juntar',false),
(3,'romaneios.transferir',false),
(3,'usuarios.gerenciar',false),
(4,'auditoria.consultar',false),
(4,'cadastros.composicao_consultar',false),
(4,'cadastros.composicao_editar',false),
(4,'cadastros.consultar',false),
(4,'cadastros.editar',false),
(4,'compras.agrupar',false),
(4,'compras.aprovar_pedido',false),
(4,'compras.classificar_nota_avulsa',false),
(4,'compras.consultar',true),
(4,'compras.consultar_valores',false),
(4,'compras.cotacao_excel',false),
(4,'compras.cotar',false),
(4,'compras.gerenciar_grupos',false),
(4,'compras.historico_precos',false),
(4,'compras.pedir',false),
(4,'compras.receber',true),
(4,'compras.replicar_cotacao',false),
(4,'compras.solicitar',false),
(4,'estoque.baixar',true),
(4,'estoque.consultar',true),
(4,'estoque.estornar',false),
(4,'estoque.gerenciar_locais',false),
(4,'estoque.receber',true),
(4,'estoque.transferir_galpoes',true),
(4,'estoque.transferir_obras',true),
(4,'ferramentas.cadastrar',true),
(4,'ferramentas.consultar',true),
(4,'ferramentas.devolver',true),
(4,'ferramentas.entregar',true),
(4,'ferramentas.estornar',false),
(4,'ferramentas.ocorrencias',false),
(4,'financeiro.cancelar_despesas',false),
(4,'financeiro.cancelar_faturamento',false),
(4,'financeiro.consultar',false),
(4,'financeiro.despesas',false),
(4,'financeiro.faturar',false),
(4,'liberacoes.cancelar',false),
(4,'liberacoes.consultar',true),
(4,'liberacoes.criar',false),
(4,'niveis.gerenciar',false),
(4,'obras.consultar',true),
(4,'obras.estornar',false),
(4,'obras.importar',false),
(4,'relatorios.financeiros',false),
(4,'relatorios.operacionais',true),
(4,'rh.consultar',false),
(4,'rh.estornar_folha',false),
(4,'rh.estornar_horas',false),
(4,'rh.folha',false),
(4,'rh.funcionarios',false),
(4,'rh.horas',false),
(4,'romaneios.adiantar_numeracao',false),
(4,'romaneios.cancelar',false),
(4,'romaneios.consultar',true),
(4,'romaneios.emitir',true),
(4,'romaneios.historico_numeracao',true),
(4,'romaneios.juntar',true),
(4,'romaneios.transferir',true),
(4,'usuarios.gerenciar',false),
(5,'auditoria.consultar',false),
(5,'cadastros.composicao_consultar',false),
(5,'cadastros.composicao_editar',false),
(5,'cadastros.consultar',false),
(5,'cadastros.editar',false),
(5,'compras.agrupar',true),
(5,'compras.aprovar_pedido',false),
(5,'compras.classificar_nota_avulsa',true),
(5,'compras.consultar',true),
(5,'compras.consultar_valores',true),
(5,'compras.cotacao_excel',true),
(5,'compras.cotar',true),
(5,'compras.gerenciar_grupos',false),
(5,'compras.historico_precos',true),
(5,'compras.pedir',true),
(5,'compras.receber',false),
(5,'compras.replicar_cotacao',true),
(5,'compras.solicitar',false),
(5,'estoque.baixar',false),
(5,'estoque.consultar',false),
(5,'estoque.estornar',false),
(5,'estoque.gerenciar_locais',false),
(5,'estoque.receber',false),
(5,'estoque.transferir_galpoes',false),
(5,'estoque.transferir_obras',false),
(5,'ferramentas.cadastrar',false),
(5,'ferramentas.consultar',false),
(5,'ferramentas.devolver',false),
(5,'ferramentas.entregar',false),
(5,'ferramentas.estornar',false),
(5,'ferramentas.ocorrencias',false),
(5,'financeiro.cancelar_despesas',true),
(5,'financeiro.cancelar_faturamento',true),
(5,'financeiro.consultar',true),
(5,'financeiro.despesas',true),
(5,'financeiro.faturar',true),
(5,'liberacoes.cancelar',false),
(5,'liberacoes.consultar',false),
(5,'liberacoes.criar',false),
(5,'niveis.gerenciar',false),
(5,'obras.consultar',true),
(5,'obras.estornar',false),
(5,'obras.importar',false),
(5,'relatorios.financeiros',true),
(5,'relatorios.operacionais',true),
(5,'rh.consultar',false),
(5,'rh.estornar_folha',false),
(5,'rh.estornar_horas',false),
(5,'rh.folha',false),
(5,'rh.funcionarios',false),
(5,'rh.horas',false),
(5,'romaneios.adiantar_numeracao',false),
(5,'romaneios.cancelar',false),
(5,'romaneios.consultar',false),
(5,'romaneios.emitir',false),
(5,'romaneios.historico_numeracao',true),
(5,'romaneios.juntar',false),
(5,'romaneios.transferir',false),
(5,'usuarios.gerenciar',false),
(6,'auditoria.consultar',false),
(6,'cadastros.composicao_consultar',true),
(6,'cadastros.composicao_editar',false),
(6,'cadastros.consultar',true),
(6,'cadastros.editar',false),
(6,'compras.agrupar',false),
(6,'compras.aprovar_pedido',false),
(6,'compras.classificar_nota_avulsa',false),
(6,'compras.consultar',true),
(6,'compras.consultar_valores',false),
(6,'compras.cotacao_excel',false),
(6,'compras.cotar',false),
(6,'compras.gerenciar_grupos',false),
(6,'compras.historico_precos',false),
(6,'compras.pedir',false),
(6,'compras.receber',false),
(6,'compras.replicar_cotacao',false),
(6,'compras.solicitar',false),
(6,'estoque.baixar',false),
(6,'estoque.consultar',true),
(6,'estoque.estornar',false),
(6,'estoque.gerenciar_locais',false),
(6,'estoque.receber',false),
(6,'estoque.transferir_galpoes',false),
(6,'estoque.transferir_obras',false),
(6,'ferramentas.cadastrar',false),
(6,'ferramentas.consultar',false),
(6,'ferramentas.devolver',false),
(6,'ferramentas.entregar',false),
(6,'ferramentas.estornar',false),
(6,'ferramentas.ocorrencias',false),
(6,'financeiro.cancelar_despesas',false),
(6,'financeiro.cancelar_faturamento',false),
(6,'financeiro.consultar',true),
(6,'financeiro.despesas',false),
(6,'financeiro.faturar',false),
(6,'liberacoes.cancelar',false),
(6,'liberacoes.consultar',true),
(6,'liberacoes.criar',false),
(6,'niveis.gerenciar',false),
(6,'obras.consultar',true),
(6,'obras.estornar',false),
(6,'obras.importar',false),
(6,'relatorios.financeiros',true),
(6,'relatorios.operacionais',true),
(6,'rh.consultar',false),
(6,'rh.estornar_folha',false),
(6,'rh.estornar_horas',false),
(6,'rh.folha',false),
(6,'rh.funcionarios',false),
(6,'rh.horas',false),
(6,'romaneios.adiantar_numeracao',false),
(6,'romaneios.cancelar',false),
(6,'romaneios.consultar',true),
(6,'romaneios.emitir',false),
(6,'romaneios.historico_numeracao',true),
(6,'romaneios.juntar',false),
(6,'romaneios.transferir',false),
(6,'usuarios.gerenciar',false),
(7,'auditoria.consultar',false),
(7,'cadastros.composicao_consultar',true),
(7,'cadastros.composicao_editar',false),
(7,'cadastros.consultar',true),
(7,'cadastros.editar',false),
(7,'compras.agrupar',false),
(7,'compras.aprovar_pedido',false),
(7,'compras.classificar_nota_avulsa',false),
(7,'compras.consultar',true),
(7,'compras.consultar_valores',false),
(7,'compras.cotacao_excel',false),
(7,'compras.cotar',false),
(7,'compras.gerenciar_grupos',false),
(7,'compras.historico_precos',false),
(7,'compras.pedir',false),
(7,'compras.receber',false),
(7,'compras.replicar_cotacao',false),
(7,'compras.solicitar',false),
(7,'estoque.baixar',false),
(7,'estoque.consultar',true),
(7,'estoque.estornar',false),
(7,'estoque.gerenciar_locais',false),
(7,'estoque.receber',false),
(7,'estoque.transferir_galpoes',false),
(7,'estoque.transferir_obras',false),
(7,'ferramentas.cadastrar',false),
(7,'ferramentas.consultar',false),
(7,'ferramentas.devolver',false),
(7,'ferramentas.entregar',false),
(7,'ferramentas.estornar',false),
(7,'ferramentas.ocorrencias',false),
(7,'financeiro.cancelar_despesas',false),
(7,'financeiro.cancelar_faturamento',false),
(7,'financeiro.consultar',false),
(7,'financeiro.despesas',false),
(7,'financeiro.faturar',false),
(7,'liberacoes.cancelar',false),
(7,'liberacoes.consultar',true),
(7,'liberacoes.criar',false),
(7,'niveis.gerenciar',false),
(7,'obras.consultar',true),
(7,'obras.estornar',false),
(7,'obras.importar',false),
(7,'relatorios.financeiros',false),
(7,'relatorios.operacionais',true),
(7,'rh.consultar',false),
(7,'rh.estornar_folha',false),
(7,'rh.estornar_horas',false),
(7,'rh.folha',false),
(7,'rh.funcionarios',false),
(7,'rh.horas',false),
(7,'romaneios.adiantar_numeracao',false),
(7,'romaneios.cancelar',false),
(7,'romaneios.consultar',true),
(7,'romaneios.emitir',false),
(7,'romaneios.historico_numeracao',true),
(7,'romaneios.juntar',false),
(7,'romaneios.transferir',false),
(7,'usuarios.gerenciar',false),
(8,'auditoria.consultar',false),
(8,'cadastros.composicao_consultar',false),
(8,'cadastros.composicao_editar',false),
(8,'cadastros.consultar',false),
(8,'cadastros.editar',false),
(8,'compras.agrupar',false),
(8,'compras.aprovar_pedido',false),
(8,'compras.classificar_nota_avulsa',false),
(8,'compras.consultar',false),
(8,'compras.consultar_valores',false),
(8,'compras.cotacao_excel',false),
(8,'compras.cotar',false),
(8,'compras.gerenciar_grupos',false),
(8,'compras.historico_precos',false),
(8,'compras.pedir',false),
(8,'compras.receber',false),
(8,'compras.replicar_cotacao',false),
(8,'compras.solicitar',false),
(8,'estoque.baixar',false),
(8,'estoque.consultar',false),
(8,'estoque.estornar',false),
(8,'estoque.gerenciar_locais',false),
(8,'estoque.receber',false),
(8,'estoque.transferir_galpoes',false),
(8,'estoque.transferir_obras',false),
(8,'ferramentas.cadastrar',false),
(8,'ferramentas.consultar',false),
(8,'ferramentas.devolver',false),
(8,'ferramentas.entregar',false),
(8,'ferramentas.estornar',false),
(8,'ferramentas.ocorrencias',false),
(8,'financeiro.cancelar_despesas',false),
(8,'financeiro.cancelar_faturamento',false),
(8,'financeiro.consultar',false),
(8,'financeiro.despesas',false),
(8,'financeiro.faturar',false),
(8,'liberacoes.cancelar',false),
(8,'liberacoes.consultar',false),
(8,'liberacoes.criar',false),
(8,'niveis.gerenciar',false),
(8,'obras.consultar',false),
(8,'obras.estornar',false),
(8,'obras.importar',false),
(8,'relatorios.financeiros',false),
(8,'relatorios.operacionais',false),
(8,'rh.consultar',true),
(8,'rh.estornar_folha',true),
(8,'rh.estornar_horas',true),
(8,'rh.folha',true),
(8,'rh.funcionarios',true),
(8,'rh.horas',true),
(8,'romaneios.adiantar_numeracao',false),
(8,'romaneios.cancelar',false),
(8,'romaneios.consultar',false),
(8,'romaneios.emitir',false),
(8,'romaneios.historico_numeracao',false),
(8,'romaneios.juntar',false),
(8,'romaneios.transferir',false),
(8,'usuarios.gerenciar',false)
) v(nivel,chave,permitido);
-- Outra empresa com permissões distintas, verifica que a flag não é global.
INSERT INTO public.ew_niveis_permissoes SELECT '00000000-0000-0000-0000-000000000002',nivel,chave,false FROM public.ew_niveis_permissoes WHERE empresa_id='00000000-0000-0000-0000-000000000001';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; u uuid; s uuid; x record; n integer; tecnico uuid; sessao uuid; item uuid:=gen_random_uuid(); outro uuid:=gen_random_uuid(); negado boolean; r jsonb;
BEGIN
 FOR n IN 1..8 LOOP
  u:=gen_random_uuid();s:=gen_random_uuid();
  INSERT INTO public.usuarios_login VALUES(u,e,'perfil'||n,n,true,NULL),(u,b,'perfil'||n,n,true,NULL);
  INSERT INTO public.usuarios_empresas VALUES(u,e,'perfil'||n,n),(u,b,'perfil'||n,n);
  INSERT INTO public.ew_sessoes_unicas VALUES(u,s);
  PERFORM set_config('test.uid',u::text,true);PERFORM set_config('test.session',s::text,true);
  FOR x IN SELECT chave,permitido FROM public.ew_niveis_permissoes WHERE empresa_id=e AND nivel=n LOOP
   IF public.ew_pode(e,x.chave) IS DISTINCT FROM x.permitido OR public.ew_pode(b,x.chave) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Falha nível % flag %',n,x.chave;END IF;
  END LOOP;
  PERFORM set_config('test.session',gen_random_uuid()::text,true);
  IF EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=e AND nivel=n AND public.ew_pode(e,chave)) THEN RAISE EXCEPTION 'Sessão substituída autorizada';END IF;
  PERFORM set_config('test.session',s::text,true);
  UPDATE public.usuarios_login SET ativo=false WHERE usuario_id=u AND empresa_id=e;
  IF EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=e AND nivel=n AND public.ew_pode(e,chave)) THEN RAISE EXCEPTION 'Inativo autorizado';END IF;
  UPDATE public.usuarios_login SET ativo=true WHERE usuario_id=u AND empresa_id=e;
  UPDATE public.usuarios_empresas SET nivel_acesso=CASE WHEN n=1 THEN 2 ELSE 1 END WHERE usuario_id=u AND empresa_id=e;
  IF EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=e AND nivel=n AND public.ew_pode(e,chave)) THEN RAISE EXCEPTION 'Nível divergente autorizado';END IF;
  UPDATE public.usuarios_empresas SET nivel_acesso=n WHERE usuario_id=u AND empresa_id=e;
  UPDATE public.usuarios_login SET excluido_em=now() WHERE usuario_id=u AND empresa_id=e;
  IF EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=e AND nivel=n AND public.ew_pode(e,chave)) THEN RAISE EXCEPTION 'Excluído autorizado';END IF;
  UPDATE public.usuarios_login SET excluido_em=NULL WHERE usuario_id=u AND empresa_id=e;
  IF n=3 THEN tecnico:=u;sessao:=s;END IF;
 END LOOP;
 PERFORM set_config('test.uid',tecnico::text,true);PERFORM set_config('test.session',sessao::text,true);
 INSERT INTO public.esquadrias VALUES(item,e,2,0,'JANELA 2 FOLHAS'),(outro,b,2,0,'JANELA 2 FOLHAS');
 negado:=false;BEGIN PERFORM public.ew_registrar_liberacao_componente(item,1,current_date,'AFOGADOS','marco');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'A liberação deve ser%';END;IF NOT negado THEN RAISE EXCEPTION 'Liberação parcial permitida';END IF;
 r:=public.registrar_liberacao_corte_fabrica(item,1,current_date,'AFOGADOS');
 IF (r->>'quantidade_liberada')::int<>1 OR (SELECT qtd_liberada FROM public.esquadrias WHERE id=item)<>1 THEN RAISE EXCEPTION 'Liberação incorreta';END IF;
 negado:=false;BEGIN PERFORM public.registrar_liberacao_corte_fabrica(item,2,current_date,'AFOGADOS');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Quantidade excede%';END;IF NOT negado THEN RAISE EXCEPTION 'Excesso liberado';END IF;
 negado:=false;BEGIN PERFORM public.registrar_liberacao_corte_fabrica(outro,1,current_date,'AFOGADOS');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Usuário não autorizado%';END;IF NOT negado THEN RAISE EXCEPTION 'Liberação cruzada';END IF;
 PERFORM public.registrar_liberacao_corte_fabrica(item,1,current_date,'IMBIRIBEIRA');
 IF (SELECT qtd_liberada FROM public.esquadrias WHERE id=item)<>2 OR (SELECT count(*) FROM public.liberacoes_corte WHERE esquadria_id=item)<>2 THEN RAISE EXCEPTION 'Fechamento de liberação incorreto';END IF;
END $$;
SELECT 'OK: 8 níveis, 472 flags, empresa, sessão, usuário inativo/excluído, nível divergente e liberação completa' AS resultado;
