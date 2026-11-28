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
\ir ../database/test_support/20261128_proposta_homologacao_vinculos_custos_industriais.sql
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';outra uuid:=gen_random_uuid();g uuid:=gen_random_uuid();g2 uuid:=gen_random_uuid();g3 uuid:=gen_random_uuid();g4 uuid:=gen_random_uuid();folha uuid:=gen_random_uuid();h uuid:=gen_random_uuid();t uuid:=gen_random_uuid();t2 uuid:=gen_random_uuid();t3 uuid:=gen_random_uuid();t4 uuid:=gen_random_uuid();x uuid:=gen_random_uuid();oc uuid:=gen_random_uuid();at uuid:=gen_random_uuid();dep uuid:=gen_random_uuid();op uuid:=gen_random_uuid();op2 uuid:=gen_random_uuid();est uuid:=gen_random_uuid();o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();l uuid:=gen_random_uuid();rid uuid;dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=date_trunc('month',dia)::date;fim date:=(date_trunc('month',dia)+interval '1 month - 1 day')::date;r jsonb;antes jsonb;negado boolean;
BEGIN
 INSERT INTO public.ew_locais_fisicos VALUES(e,g,'AFOGADOS',true),(e,g2,'IMBIRIBEIRA',true),(e,g3,'Sem folha',true),(e,g4,'Sem horas',true);
 PERFORM public.ew_industrial_cadastrar(e,folha,'FOLHA',jsonb_build_object('galpao_id',g,'data',mes,'salarios',10000,'encargos',3000,'beneficios',2000,'referencia','Folha sintética'));
 PERFORM public.ew_industrial_cadastrar(e,gen_random_uuid(),'FOLHA',jsonb_build_object('galpao_id',g2,'data',mes,'salarios',9000,'encargos',0,'beneficios',0,'referencia','Folha sintética'));
 PERFORM public.ew_industrial_cadastrar(e,gen_random_uuid(),'FOLHA',jsonb_build_object('galpao_id',g4,'data',mes,'salarios',1000,'encargos',0,'beneficios',0,'referencia','Folha sintética'));
 PERFORM public.ew_industrial_registrar_horas(e,h,g,dia,120,'Horas sintéticas');
 PERFORM public.ew_industrial_registrar_horas(e,gen_random_uuid(),g2,dia,180,'Horas sintéticas');
 PERFORM public.ew_industrial_registrar_horas(e,gen_random_uuid(),g3,dia,60,'Horas sintéticas');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.homem_hora_conferencia(e,mes) z WHERE z.galpao_id=g AND z.custo_hora_centavos=7500 AND z.situacao='BASE_INFORMADA') OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.homem_hora_conferencia(e,mes) z WHERE z.galpao_id=g2 AND z.custo_hora_centavos=3000) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.homem_hora_conferencia(e,mes) z WHERE z.galpao_id=g3 AND z.situacao='SEM_FOLHA' AND z.custo_hora_centavos IS NULL) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.homem_hora_conferencia(e,mes) z WHERE z.galpao_id=g4 AND z.situacao='SEM_HORAS' AND z.custo_hora_centavos IS NULL) THEN RAISE EXCEPTION 'Custo hora ou ausência de base';END IF;
 PERFORM public.ew_ferramenta_cadastrar(e,x,'F','Furadeira','MAQUINA',g);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'MANUTENCAO_PREVENTIVA','Manutenção sintética',0);
 PERFORM public.ew_ferramenta_ocorrencia(e,oc,x,'DISPONIVEL','Encerramento sintético',500);
 PERFORM public.ew_industrial_cadastrar(e,at,'ATIVO',jsonb_build_object('galpao_id',g,'data',mes,'codigo','AT','nome','Ativo sintético','valor',1101,'residual',100,'vida',3));
 PERFORM public.ew_industrial_depreciar(e,dep,at,mes);
 INSERT INTO ew_financeiro_interna.titulos VALUES(t,e,'PAGAR','MANUAL',NULL,mes,'Salários','AFOGADOS',15000,'Folha conciliada',g),(t2,e,'PAGAR','MANUAL',NULL,mes,'Salários','AFOGADOS',15000,'Outro título sintético',g),(t3,e,'PAGAR','MANUAL',NULL,mes,'Manutenção','AFOGADOS',500,'Manutenção conciliada',g),(t4,e,'PAGAR','MANUAL',NULL,mes,'Salários','IMBIRIBEIRA',15000,'Fábrica incorreta',g2);
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha conciliada');
 PERFORM public.ew_dre_classificar_titulo(e,t2,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Título sintético');
 PERFORM public.ew_dre_classificar_titulo(e,t3,gen_random_uuid(),0,'CUSTO_INDIRETO','Manutenção conciliada');
 PERFORM public.ew_dre_classificar_titulo(e,t4,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Fábrica incorreta');
 antes:=public.ew_dre_consultar(e,mes,fim);
 IF ew_financeiro_interna.vinculo_industrial_criar(e,op,'FOLHA',folha,t,'Conferência sintética')<>'VINCULADO' THEN RAISE EXCEPTION 'Vínculo';END IF;
 IF ew_financeiro_interna.vinculo_industrial_criar(e,op,'FOLHA',folha,t,'Conferência sintética')<>'REPETIDO' THEN RAISE EXCEPTION 'Repetição';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.vinculo_industrial_criar(e,gen_random_uuid(),'FOLHA',folha,t2,'Duplicidade teste');EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Origem duplicada';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.vinculo_industrial_criar(e,gen_random_uuid(),'FOLHA',folha,t4,'Fábrica incorreta');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Título não corresponde integralmente à origem' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Fábrica incorreta';END IF;
 IF ew_financeiro_interna.vinculo_industrial_criar(e,op2,'MANUTENCAO',oc,t3,'Conferência sintética')<>'VINCULADO' THEN RAISE EXCEPTION 'Vínculo manutenção';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.vinculo_industrial_criar(e,gen_random_uuid(),'DEPRECIACAO',dep,t3,'Depreciação teste');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Vínculo inválido ou origem sem política definida' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Depreciação virou obrigação financeira';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=e AND estado='CONCILIADO')<>2 OR (public.ew_dre_consultar(e,mes,fim)->'classes') IS DISTINCT FROM antes->'classes' THEN RAISE EXCEPTION 'Vínculo criou lançamento';END IF;
 INSERT INTO public.obras VALUES(o,e,'Obra sintética','A');
 INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1000,1000);
 INSERT INTO public.liberacoes_corte VALUES(l,a,NULL,'AFOGADOS',1,'completo',dia);
 r:=public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),10000,'Rateio sintético');rid:=(r->>'id')::uuid;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.vinculo_industrial_estornar(e,est,op,'Estorno sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne primeiro os rateios e apropriações ativos' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Desvínculo com rateio ativo';END IF;
 r:=public.ew_rentabilidade_obra_consultar(e,mes,fim);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') j WHERE j->>'id'=o::text AND (j->>'industrial')::int=10000) THEN RAISE EXCEPTION 'Rateio na rentabilidade';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 IF ew_financeiro_interna.vinculo_industrial_estornar(e,est,op,'Estorno sintético')<>'ESTORNADO' THEN RAISE EXCEPTION 'Desvínculo';END IF;
 IF ew_financeiro_interna.vinculo_industrial_estornar(e,est,op,'Estorno sintético')<>'REPETIDO' THEN RAISE EXCEPTION 'Estorno repetido';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=e AND id=op AND estado='ESTORNADO') THEN RAISE EXCEPTION 'Histórico perdido';END IF;
 PERFORM public.ew_dre_classificar_titulo(e,t3,gen_random_uuid(),1,'CUSTO_INDIRETO','Revisão sintética');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=e AND id=op2 AND estado='DIVERGENTE') THEN RAISE EXCEPTION 'Reclassificação não sinalizada';END IF;
 PERFORM public.ew_industrial_estornar_horas(e,gen_random_uuid(),h,'Estorno sintético');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.homem_hora_conferencia(e,mes) z WHERE z.galpao_id=g AND z.situacao='SEM_HORAS' AND z.custo_hora_centavos IS NULL) THEN RAISE EXCEPTION 'Horas estornadas usadas';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.titulos WHERE empresa_id=e)<>4 OR has_table_privilege('authenticated','ew_financeiro_interna.vinculos_origens_industriais','SELECT') OR has_function_privilege('service_role','ew_financeiro_interna.vinculo_industrial_criar(uuid,uuid,text,uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Títulos ou ACL';END IF;
 SET LOCAL test.perm='no';
 negado:=false;BEGIN PERFORM ew_financeiro_interna.homem_hora_conferencia(outra,mes);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Acesso indevido';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: vínculo único, manutenção, depreciação separada, homem-hora por fábrica, estorno, DRE e rentabilidade' resultado;
