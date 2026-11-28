-- Hosted restoration only. No production, no PR 186, no official fiscal issuance.
BEGIN;
SET LOCAL lock_timeout='5s'; SET LOCAL statement_timeout='60s';
DO $guard$ BEGIN
 IF to_regclass('ew_financeiro_interna.piloto_empresas_sinteticas') IS NULL OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas)<>2
 OR EXISTS(SELECT 1 FROM public.usuarios_login) OR EXISTS(SELECT 1 FROM public.obras) THEN RAISE EXCEPTION 'Piloto fora do estado aprovado';END IF;
END $guard$;
CREATE TEMP TABLE piloto_acl_alvo(assinatura text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO piloto_acl_alvo VALUES
 ('public.ew_fin_empresa_consultar_piloto(uuid,date,date)'),
 ('public.ew_fin_empresa_consultar(uuid,date,date)'),
 ('public.ew_fin_empresa_criar_titulo(uuid,uuid,jsonb)'),
 ('public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb)'),
 ('public.ew_fin_empresa_baixar(uuid,uuid,uuid,bigint,date,text,text)'),
 ('public.ew_fin_empresa_estornar_baixa(uuid,uuid,uuid,text)'),
 ('public.ew_fin_empresa_cancelar_titulo(uuid,uuid,uuid,text)'),
 ('public.ew_dre_consultar(uuid,date,date)'),
 ('public.ew_dre_classificar_titulo(uuid,uuid,uuid,integer,text,text)'),
 ('public.ew_dre_reconhecer_material(uuid,uuid,uuid,uuid,bigint,text)'),
 ('public.ew_dre_estornar_material(uuid,uuid,uuid,text)'),
 ('public.ew_resultados_gerenciais(uuid,date,date)'),
 ('public.ew_rateio_industrial_consultar(uuid,date,date)'),
 ('public.ew_rentabilidade_obra_consultar(uuid,date,date)'),
 ('public.ew_dre_fechamento_consultar(uuid,date)'),
 ('public.ew_indicadores_industriais(uuid,date,date)'),
 ('public.ew_industrial_conferencia_mes(uuid,date)'),
 ('public.ew_industrial_horas_consultar(uuid,date,date)'),
 ('public.ew_manutencao_conciliar_consultar(uuid,date)'),
 ('public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer)'),
 ('public.ew_manutencao_conciliar(uuid,uuid,uuid,uuid,text)'),
 ('public.ew_manutencao_estornar_conciliacao(uuid,uuid,uuid,text)'),
 ('public.ew_rh_consultar(uuid,date,date)'),
 ('public.ew_rh_funcoes_listar(uuid)'),
 ('public.ew_rh_funcao_salvar(uuid,uuid,uuid,text,boolean)'),
 ('public.ew_rh_funcionario_cadastrar(uuid,uuid,uuid,jsonb)'),
 ('public.ew_industrial_cadastrar(uuid,uuid,text,jsonb)'),
 ('public.ew_industrial_movimentar(uuid,uuid,text,uuid,text,date,uuid,text)'),
 ('public.ew_industrial_registrar_horas(uuid,uuid,uuid,date,bigint,text)'),
 ('public.ew_industrial_estornar_horas(uuid,uuid,uuid,text)'),
 ('public.ew_industrial_estornar_folha(uuid,uuid,uuid,text)'),
 ('public.ew_industrial_depreciar(uuid,uuid,uuid,date)'),
 ('public.ew_ferramentas_consultar(uuid)'),
 ('public.ew_ferramentas_ocorrencias_consultar(uuid)'),
 ('public.ew_ferramenta_cadastrar(uuid,uuid,text,text,text,uuid)'),
 ('public.ew_ferramenta_compor_maleta(uuid,uuid,uuid[])'),
 ('public.ew_ferramenta_entregar(uuid,uuid,uuid,uuid[],text)'),
 ('public.ew_ferramenta_devolver(uuid,uuid,uuid,jsonb)'),
 ('public.ew_ferramenta_estornar(uuid,uuid,text,uuid,text)'),
 ('public.ew_ferramenta_ocorrencia(uuid,uuid,uuid,text,text,bigint)'),
 ('public.ew_ferramentas_patrimonio_consultar(uuid)'),
 ('public.ew_ferramenta_patrimonio_vincular(uuid,uuid,uuid,uuid,date,date,bigint,bigint,integer)'),
 ('public.ew_niveis_rotulos(uuid)'),
 ('public.ew_renomear_nivel(uuid,smallint,text)'),
 ('public.ew_fiscal_cadastros(uuid)'),
 ('public.ew_fiscal_cadastro_salvar(uuid,uuid,text,uuid,jsonb)'),
 ('public.ew_fiscal_previa_obra(uuid,uuid)');
DO $acl$
DECLARE f record;oid_alvo oid;
BEGIN
 FOR f IN SELECT assinatura FROM pg_temp.piloto_acl_alvo LOOP
  oid_alvo:=to_regprocedure(f.assinatura);
  IF oid_alvo IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=oid_alvo AND p.prosecdef AND 'search_path=""'=ANY(p.proconfig)) THEN RAISE EXCEPTION 'RPC não revisada: %',f.assinatura;END IF;
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',oid_alvo::regprocedure);
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated',oid_alvo::regprocedure);
  IF has_function_privilege('anon',oid_alvo,'EXECUTE') OR NOT has_function_privilege('authenticated',oid_alvo,'EXECUTE') OR has_function_privilege('service_role',oid_alvo,'EXECUTE') THEN RAISE EXCEPTION 'ACL inválida: %',f.assinatura;END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN('ew_financeiro_interna','ew_fiscal_interna') AND c.relkind='r' AND (NOT c.relrowsecurity OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE') OR has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE'))) THEN RAISE EXCEPTION 'Tabela privada exposta';END IF;
END $acl$;
-- Verify role authenticated without Auth session, without impersonating a real user.
SELECT set_config('request.jwt.claims','{}',true);
SET LOCAL ROLE authenticated;
DO $negative$
DECLARE e uuid:=gen_random_uuid();denied boolean;
BEGIN
 denied:=false;
 BEGIN PERFORM public.ew_fin_empresa_consultar_piloto(e,current_date,current_date);EXCEPTION WHEN raise_exception OR insufficient_privilege THEN denied:=SQLERRM LIKE 'EWGEST_SESSAO_SUBSTITUIDA:%' OR SQLERRM LIKE 'Sem acesso%';END;
 IF NOT denied THEN RAISE EXCEPTION 'Financeiro sem sessão não foi negado';END IF;
 denied:=false;
 BEGIN PERFORM public.ew_rh_consultar(e,current_date,current_date);EXCEPTION WHEN raise_exception OR insufficient_privilege THEN denied:=SQLERRM LIKE 'EWGEST_SESSAO_SUBSTITUIDA:%' OR SQLERRM LIKE 'Sem acesso%';END;
 IF NOT denied THEN RAISE EXCEPTION 'RH sem sessão não foi negado';END IF;
 denied:=false;
 BEGIN PERFORM public.ew_ferramentas_consultar(e);EXCEPTION WHEN raise_exception OR insufficient_privilege THEN denied:=SQLERRM LIKE 'EWGEST_SESSAO_SUBSTITUIDA:%' OR SQLERRM LIKE 'Sem acesso%';END;
 IF NOT denied THEN RAISE EXCEPTION 'Ferramentas sem sessão não foi negado';END IF;
 denied:=false;
 BEGIN PERFORM public.ew_fiscal_cadastros(e);EXCEPTION WHEN raise_exception OR insufficient_privilege THEN denied:=SQLERRM LIKE 'EWGEST_SESSAO_SUBSTITUIDA:%' OR SQLERRM LIKE 'PERMISSAO_NEGADA%';END;
 IF NOT denied THEN RAISE EXCEPTION 'Fiscal sem sessão não foi negado';END IF;
END $negative$;
RESET ROLE;
NOTIFY pgrst,'reload schema';
COMMIT;
