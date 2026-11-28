\set ON_ERROR_STOP on
BEGIN;
-- Banco descartável com estrutura mínima das fontes de relatório.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA ew_compras_interna;
CREATE SCHEMA ew_financeiro_interna;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida';END IF;END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001' AND current_setting('test.perm',true)='yes' $$;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid,nome text,codigo text);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,codigo text,largura_mm numeric,altura_mm numeric);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,categoria text,valor_total numeric,status text,cancelado_em timestamptz,data_faturamento date,criado_em timestamptz,numero_documento text);
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,empresa_id uuid,esquadria_id uuid,quantidade numeric,valor_total numeric,area_m2 numeric);
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,cancelado_em timestamptz,data_saida date,criado_em timestamptz);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,natureza text,esquadria_id uuid,fabrica text,area_m2 numeric);
CREATE TABLE public.liberacoes_corte(id uuid PRIMARY KEY,esquadria_id uuid,cancelado_em timestamptz,fabrica text,quantidade int,tipo_componente text,data_liberacao date);
CREATE TABLE public.ew_liberacoes_lotes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,origem text,quantidade_delta numeric,liberacao_id uuid,lote_id uuid,local_estoque text,estorno_de_id uuid,criado_em timestamptz);
CREATE TABLE public.ew_estornos_parcelas(empresa_id uuid,movimento_original_id uuid,movimento_estorno_id uuid,quantidade numeric);
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,quantidade numeric,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,lote_id uuid,operacao_id uuid,quantidade numeric,destino_tipo text,destino_id uuid,destino_galpao text,custo_centavos bigint,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text,cancelado_em timestamptz);
CREATE TABLE ew_compras_interna.lotes_aquisicao_evidencias(empresa_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text);
CREATE TABLE ew_financeiro_interna.titulos(id uuid PRIMARY KEY,empresa_id uuid,tipo text,origem_tipo text,cancelado_em timestamptz,competencia date,categoria text,centro_custo text,valor_centavos bigint,descricao text,galpao_id uuid,UNIQUE(empresa_id,id));
CREATE FUNCTION ew_financeiro_interna.exigir(p_empresa uuid) RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN PERFORM public.ew_exigir_sessao_atual(); IF NOT public.ew_pode(p_empresa,'financeiro.consultar') OR NOT public.ew_pode(p_empresa,'relatorios.financeiros') THEN RAISE EXCEPTION 'Sem acesso'; END IF; END $$;
ALTER TABLE public.ew_estoque_obras_movimentos ADD COLUMN variacao_id uuid, ADD COLUMN comprimento_mm integer, ADD COLUMN unidade text;
CREATE TABLE public.ew_materiais_variacoes(id uuid PRIMARY KEY,empresa_id uuid,tipo text,perfil_id uuid);
CREATE TABLE public.ew_perfis(id uuid PRIMARY KEY,empresa_id uuid,peso_kg_m numeric);
\ir ../deps192/database/test_support/20261128_proposta_homologacao_dre_custos.sql
\ir ../deps192/database/test_support/20261128_proposta_homologacao_rateio_rentabilidade_fechamento.sql
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';
CREATE TABLE public.ew_locais_fisicos(empresa_id uuid,id uuid,nome text,ativo boolean,PRIMARY KEY(empresa_id,id));
\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_base.sql
\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_consultas.sql
\ir ../deps201/database/test_support/20261128_proposta_homologacao_rh_ferramentas_operacoes.sql
\ir ../deps202/database/test_support/20261128_proposta_homologacao_ativos_movimentos.sql
\ir ../deps203/database/test_support/20261128_proposta_homologacao_conferencia_industrial.sql
\ir ../deps204/database/test_support/20261128_proposta_homologacao_vinculos_custos_industriais.sql
ALTER TABLE ew_financeiro_interna.titulos ADD COLUMN contraparte text, ADD COLUMN numero_documento text, ADD COLUMN vencimento date;
INSERT INTO public.ew_locais_fisicos VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','AFOGADOS',true);
SELECT public.ew_industrial_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000201','FOLHA',jsonb_build_object('galpao_id','00000000-0000-0000-0000-000000000101','data',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,'salarios',10000,'encargos',3000,'beneficios',2000,'referencia','Folha sintética'));
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id,contraparte,numero_documento,vencimento)
SELECT t,'00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,'Salários','AFOGADOS',15000,'Título sintético','00000000-0000-0000-0000-000000000101','Fornecedor sintético','DOC-1',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date+10 FROM unnest(ARRAY['00000000-0000-0000-0000-000000000301'::uuid,'00000000-0000-0000-0000-000000000302'::uuid])t;
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001',id,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha sintética') FROM ew_financeiro_interna.titulos;
\ir ../deps205/database/test_support/20261128_proposta_homologacao_guardas_origens_industriais.sql
\ir ../deps206/database/test_support/20261128_proposta_homologacao_relatorios_origem_divergente.sql
\ir ../database/test_support/20261128_proposta_homologacao_manutencao_vigente.sql
\ir ../database/test_support/20261128_proposta_homologacao_manutencao_autoridade_unica.sql

DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';g uuid:='00000000-0000-0000-0000-000000000101';x uuid:=gen_random_uuid();y uuid:=gen_random_uuid();z uuid:=gen_random_uuid();t uuid:=gen_random_uuid();v uuid:=gen_random_uuid();v2 uuid:=gen_random_uuid();o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();l uuid:=gen_random_uuid();rid uuid;dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=date_trunc('month',dia)::date;fim date:=(mes+interval '1 month - 1 day')::date;r jsonb;antes jsonb;negado boolean;
BEGIN
 PERFORM public.ew_ferramenta_cadastrar(e,x,'F1','Furadeira','MAQUINA',g);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'MANUTENCAO_PREVENTIVA','Manutenção sintética',0);
 PERFORM public.ew_ferramenta_ocorrencia(e,y,x,'DISPONIVEL','Encerramento sintético',500);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'MANUTENCAO_PREVENTIVA','Manutenção sintética',0);
 PERFORM public.ew_ferramenta_ocorrencia(e,z,x,'DISPONIVEL','Encerramento sintético',300);
 INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id,contraparte,numero_documento,vencimento) VALUES(t,e,'PAGAR','MANUAL',mes,'Manutenção','AFOGADOS',1000,'Título manutenção',g,'Fornecedor sintético','MAN-1',mes+10);
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),0,'CUSTO_INDIRETO','Manutenção sintética');
 antes:=public.ew_dre_consultar(e,mes,fim);
 PERFORM public.ew_manutencao_conciliar(e,v,y,t,'Conferência sintética');
 PERFORM public.ew_manutencao_conciliar(e,v2,z,t,'Conferência sintética');
 r:=public.ew_manutencao_conciliar(e,v,y,t,'Conferência sintética');
 IF (r->>'repetido')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Idempotência';END IF;
 r:=public.ew_manutencao_conciliar_consultar(e,mes);
 IF (r->>'conciliado_centavos')::int IS DISTINCT FROM 800 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'titulos')j WHERE j->>'id'=t::text AND (j->>'saldo_centavos')::int=200) THEN RAISE EXCEPTION 'Saldo manutenção %',r;END IF;
 negado:=false;BEGIN INSERT INTO ew_financeiro_interna.vinculos_origens_industriais(empresa_id,id,tipo,origem_id,titulo_id,galpao_id,competencia,valor_centavos,classe,classe_versao,motivo,criado_por) VALUES(e,gen_random_uuid(),'MANUTENCAO',y,t,g,mes,500,'CUSTO_INDIRETO',1,'Vínculo alternativo',auth.uid());EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Título já vinculado à manutenção' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Autoridade duplicada';END IF;
 -- Segundo título sem vínculo: deve alcançar a restrição de tipo, sem contornar a guarda.
 negado:=false;BEGIN INSERT INTO ew_financeiro_interna.vinculos_origens_industriais(empresa_id,id,tipo,origem_id,titulo_id,galpao_id,competencia,valor_centavos,classe,classe_versao,motivo,criado_por) VALUES(e,gen_random_uuid(),'MANUTENCAO',y,'00000000-0000-0000-0000-000000000302',g,mes,500,'CUSTO_INDIRETO',1,'Vínculo alternativo',auth.uid());EXCEPTION WHEN check_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Restrição de autoridade ausente';END IF;
 negado:=false;BEGIN PERFORM public.ew_manutencao_conciliar(e,gen_random_uuid(),y,t,'Vínculo duplicado');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Ocorrência já vinculada.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Ocorrência duplicada';END IF;
 INSERT INTO public.obras VALUES(o,e,'Obra sintética','M');
 INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1000,1000);
 INSERT INTO public.liberacoes_corte VALUES(l,a,NULL,'AFOGADOS',1,'completo',dia);
 r:=public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),800,'Rateio sintético');rid:=(r->>'id')::uuid;
 -- Alterações legadas simuladas, sem modificar dados reais.
 UPDATE ew_financeiro_interna.ferramentas_ocorrencias SET custo_centavos=custo_centavos+1 WHERE empresa_id=e AND id IN(y,z);
 IF (SELECT count(*) FROM ew_financeiro_interna.manutencao_vinculos_estado WHERE empresa_id=e AND estado='DIVERGENTE')<>2 OR (SELECT count(*) FROM ew_financeiro_interna.rateios_origem_pendente WHERE empresa_id=e AND id=rid)<>1 THEN RAISE EXCEPTION 'Divergência múltipla duplicou rateio';END IF;
 r:=public.ew_rateio_industrial_consultar(e,mes,fim);
 IF (r->>'origens_divergentes_centavos')::int IS DISTINCT FROM 800 OR (r->>'rateado_centavos')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Rateio divergente %',r;END IF;
 IF (public.ew_dre_consultar(e,mes,fim)->'classes') IS DISTINCT FROM antes->'classes' THEN RAISE EXCEPTION 'DRE mudou';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 PERFORM public.ew_manutencao_estornar_conciliacao(e,gen_random_uuid(),v,'Estorno sintético');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado WHERE empresa_id=e AND id=v AND estado='ESTORNADO') OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado WHERE empresa_id=e AND id=v2 AND estado='DIVERGENTE') THEN RAISE EXCEPTION 'Histórico';END IF;
 IF has_table_privilege('authenticated','ew_financeiro_interna.manutencao_conciliacoes','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('anon','public.ew_manutencao_conciliar(uuid,uuid,uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 SET LOCAL test.perm='no';
 negado:=false;BEGIN PERFORM public.ew_manutencao_conciliar_consultar(e,mes);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Permissão indevida';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: autoridade única, conciliação parcial de duas ocorrências, divergência sem duplicar rateio, DRE e histórico' resultado;
