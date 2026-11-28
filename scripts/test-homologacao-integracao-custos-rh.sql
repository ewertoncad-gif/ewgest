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
\ir ../database/test_support/20261128_proposta_homologacao_conferencia_industrial.sql
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';g uuid:=gen_random_uuid();o1 uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();a uuid:=gen_random_uuid();b uuid:=gen_random_uuid();l1 uuid:=gen_random_uuid();l2 uuid:=gen_random_uuid();f1 uuid:=gen_random_uuid();f2 uuid:=gen_random_uuid();rom1 uuid:=gen_random_uuid();rom2 uuid:=gen_random_uuid();t1 uuid:=gen_random_uuid();t2 uuid:=gen_random_uuid();t3 uuid:=gen_random_uuid();ativo uuid:=gen_random_uuid();x uuid:=gen_random_uuid();rid uuid;dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=date_trunc('month',dia)::date;fim date:=(date_trunc('month',dia)+interval '1 month - 1 day')::date;r jsonb;antes jsonb;depois jsonb;negado boolean;
BEGIN
 INSERT INTO public.ew_locais_fisicos VALUES(e,g,'AFOGADOS',true);
 INSERT INTO public.obras VALUES(o1,e,'Obra sintética A','A'),(o2,e,'Obra sintética B','B');
 INSERT INTO public.esquadrias VALUES(a,e,o1,'EA',1000,2000),(b,e,o2,'EB',1000,1000);
 -- Fatos físicos e fiscais de fixture, não executam RPC de expedição ou numeração #186.
 INSERT INTO public.liberacoes_corte VALUES(l1,a,NULL,'AFOGADOS',1,'completo',dia),(l2,b,NULL,'AFOGADOS',1,'completo',dia);
 INSERT INTO public.romaneios VALUES(rom1,e,o1,'emitido',NULL,dia,now()-interval '1 hour'),(rom2,e,o2,'emitido',NULL,dia,now()-interval '1 hour');
 INSERT INTO public.romaneios_itens VALUES(rom1,'esquadria',a,'AFOGADOS',2),(rom2,'esquadria',b,'AFOGADOS',1);
 INSERT INTO public.ew_obra_faturamentos VALUES(f1,e,o1,'fabricacao',300,'emitido',NULL,dia,now(),'TEST-A'),(f2,e,o2,'fabricacao',200,'emitido',NULL,dia,now(),'TEST-B');
 INSERT INTO public.ew_obra_faturamentos_itens VALUES(f1,e,a,1,300,2),(f2,e,b,1,200,1);
 PERFORM public.ew_industrial_cadastrar(e,gen_random_uuid(),'FOLHA',jsonb_build_object('galpao_id',g,'data',mes,'salarios',10000,'encargos',3000,'beneficios',2000,'referencia','Folha sintética'));
 PERFORM public.ew_industrial_registrar_horas(e,gen_random_uuid(),g,dia,120,'Horas sintéticas');
 PERFORM public.ew_industrial_cadastrar(e,ativo,'ATIVO',jsonb_build_object('galpao_id',g,'data',mes,'codigo','AT','nome','Ativo sintético','valor',1101,'residual',100,'vida',3));
 r:=public.ew_industrial_depreciar(e,gen_random_uuid(),ativo,mes);
 IF (r->>'valor_centavos')::int<>334 THEN RAISE EXCEPTION 'Depreciação';END IF;
 PERFORM public.ew_ferramenta_cadastrar(e,x,'F','Furadeira','MAQUINA',g);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'MANUTENCAO_PREVENTIVA','Manutenção sintética',0);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'DISPONIVEL','Encerramento sintético',500);
 r:=public.ew_industrial_horas_consultar(e,mes,fim);
 IF (r->'totais'->0->>'minutos')::int IS DISTINCT FROM 120 THEN RAISE EXCEPTION 'Horas não conciliadas';END IF;
 r:=public.ew_industrial_conferencia_mes(e,mes);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'fabrica') j WHERE j->>'fabrica'='AFOGADOS' AND (j->>'folha_centavos')::int=15000 AND (j->>'diferenca_folha_centavos')::int=15000 AND (j->>'depreciacao_centavos')::int=334 AND (j->>'manutencao_informada_centavos')::int=500) THEN RAISE EXCEPTION 'Conferência inicial %',r;END IF;
 -- Títulos manuais sintéticos representam evidência financeira independente; não duplicar fontes RH.
 INSERT INTO ew_financeiro_interna.titulos VALUES(t1,e,'PAGAR','MANUAL',NULL,mes,'Salários','AFOGADOS',15000,'Folha conciliada',g),(t2,e,'PAGAR','MANUAL',NULL,mes,'Manutenção','AFOGADOS',500,'Manutenção conciliada',g),(t3,e,'PAGAR','MANUAL',NULL,mes,'Depreciação','AFOGADOS',334,'Depreciação gerencial',g);
 PERFORM public.ew_dre_classificar_titulo(e,t1,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha conciliada');
 PERFORM public.ew_dre_classificar_titulo(e,t2,gen_random_uuid(),0,'CUSTO_INDIRETO','Manutenção conciliada');
 PERFORM public.ew_dre_classificar_titulo(e,t3,gen_random_uuid(),0,'CUSTO_INDIRETO','Depreciação gerencial');
 antes:=public.ew_dre_consultar(e,mes,fim);
 r:=public.ew_rateio_industrial_criar(e,t1,l1,1,gen_random_uuid(),10000,'Critério sintético');rid:=(r->>'id')::uuid;
 PERFORM public.ew_rateio_industrial_criar(e,t1,l2,1,gen_random_uuid(),5000,'Critério sintético');
 PERFORM public.ew_rateio_industrial_criar(e,t2,l1,1,gen_random_uuid(),300,'Critério sintético');
 PERFORM public.ew_rateio_industrial_criar(e,t2,l2,1,gen_random_uuid(),200,'Critério sintético');
 PERFORM public.ew_rateio_industrial_criar(e,t3,l1,1,gen_random_uuid(),200,'Critério sintético');
 PERFORM public.ew_rateio_industrial_criar(e,t3,l2,1,gen_random_uuid(),134,'Critério sintético');
 depois:=public.ew_dre_consultar(e,mes,fim);
 IF antes->'classes' IS DISTINCT FROM depois->'classes' OR (depois->'classes'->>'CUSTO_MAO_OBRA')::int<>15000 OR (depois->'classes'->>'CUSTO_INDIRETO')::int<>834 THEN RAISE EXCEPTION 'DRE duplicado';END IF;
 r:=public.ew_industrial_conferencia_mes(e,mes);
 IF (r->>'rateio_pendente_centavos')::int IS DISTINCT FROM 0 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'fabrica') j WHERE j->>'fabrica'='AFOGADOS' AND (j->>'diferenca_folha_centavos')::int=0 AND (j->>'rateio_centavos')::int=15834 AND (j->>'area_m2')::numeric=3) THEN RAISE EXCEPTION 'Conferência conciliada %',r;END IF;
 r:=public.ew_rentabilidade_obra_consultar(e,mes,fim);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') j WHERE j->>'id'=o1::text AND (j->>'receita_fabricacao')::int=30000 AND (j->>'industrial')::int=10500) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') j WHERE j->>'id'=o2::text AND (j->>'receita_fabricacao')::int=20000 AND (j->>'industrial')::int=5334) THEN RAISE EXCEPTION 'Rentabilidade divergente %',r;END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 r:=public.ew_industrial_conferencia_mes(e,mes);
 IF (r->>'rateio_pendente_centavos')::int IS DISTINCT FROM 10000 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'fabrica') j WHERE j->>'fabrica'='AFOGADOS' AND (j->>'diferenca_folha_centavos')::int=10000) THEN RAISE EXCEPTION 'Estorno não sinalizado';END IF;
 IF (public.ew_dre_consultar(e,mes,fim)->'classes') IS DISTINCT FROM antes->'classes' THEN RAISE EXCEPTION 'Estorno duplicou DRE';END IF;
 SET LOCAL test.perm='no';
 negado:=false;BEGIN PERFORM public.ew_industrial_conferencia_mes(e,mes);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Permissão indevida';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: folha, horas, manutenção, depreciação, rateio, DRE sem duplicidade e rentabilidade de duas obras em fixture' resultado;
