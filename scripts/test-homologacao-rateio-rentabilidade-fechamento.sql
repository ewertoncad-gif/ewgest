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
\ir ../database/test_support/20261128_proposta_homologacao_dre_custos.sql
\ir ../database/test_support/20261128_proposta_homologacao_rateio_rentabilidade_fechamento.sql
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';
CREATE TABLE public.test_rateio_race(titulo_id uuid,liberacao_id uuid,versao int);
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';e2 uuid:=gen_random_uuid();o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();b uuid:=gen_random_uuid();l uuid:=gen_random_uuid();l2 uuid:=gen_random_uuid();t uuid:=gen_random_uuid();t2 uuid:=gen_random_uuid();g uuid:=gen_random_uuid();f uuid:=gen_random_uuid();rom uuid:=gen_random_uuid();m uuid:=gen_random_uuid();op uuid:=gen_random_uuid();lt uuid:=gen_random_uuid();item uuid:=gen_random_uuid();orig uuid:=gen_random_uuid();op_id uuid:=gen_random_uuid();rid uuid;r jsonb;negado boolean;
BEGIN
 IF has_function_privilege('anon','public.ew_rateio_industrial_consultar(uuid,date,date)','EXECUTE') OR has_table_privilege('authenticated','ew_financeiro_interna.rateios_industriais','SELECT') THEN RAISE EXCEPTION 'acesso direto indevido';END IF;
 INSERT INTO public.obras VALUES(o,e,'Obra A','A');
 INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1000,1000),(b,e,o,'EB',1000,1000);
 INSERT INTO public.liberacoes_corte VALUES(l,a,NULL,'AFOGADOS',1,'completo','2026-11-01'),(l2,b,NULL,'IMBIRIBEIRA',1,'completo','2026-11-01');
 INSERT INTO public.romaneios VALUES(rom,e,o,'emitido',NULL,'2026-11-09','2026-11-09T10:00:00Z');
 INSERT INTO public.romaneios_itens VALUES(rom,'esquadria',a,'AFOGADOS',1);
 INSERT INTO public.ew_obra_faturamentos VALUES(f,e,o,'fabricacao',100,'emitido',NULL,'2026-11-10','2026-11-10T10:00:00Z','001');
 INSERT INTO public.ew_obra_faturamentos_itens VALUES(f,e,a,1,100,1);
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(m,e,o,'PLANO_CORTE',-2,l,NULL,'ESTOQUE CENTRAL',NULL,'2026-11-05T10:00:00Z');
 INSERT INTO ew_compras_interna.custo_consumos_integrados VALUES(e,m,op,2,NULL);
 INSERT INTO ew_compras_interna.custo_lotes VALUES(e,lt,'NFE_DIRETA',item,orig,10,10000,'aluminio',NULL);
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'NFE_DIRETA',item,orig,10,10000,'aluminio');
 INSERT INTO ew_compras_interna.custo_eventos VALUES(e,lt,op,2,'PRODUCAO',o,'ESTOQUE CENTRAL',2000,NULL);
 PERFORM public.ew_dre_reconhecer_material(e,m,f,gen_random_uuid(),2000,'Material vendido');
 INSERT INTO ew_financeiro_interna.titulos VALUES(t,e,'PAGAR','MANUAL',NULL,'2026-11-30','Salários','AFOGADOS',5000,'Folha industrial',g),(t2,e,'PAGAR','MANUAL',NULL,'2026-11-30','Energia','GERAL',3000,'Energia industrial',NULL);
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha reconhecida');
 PERFORM public.ew_dre_classificar_titulo(e,t2,gen_random_uuid(),0,'CUSTO_INDIRETO','Energia reconhecida');
 r:=public.ew_rateio_industrial_consultar(e,'2026-11-01','2026-11-30');
 IF (r->>'receita_centavos')::bigint<>10000 OR (r->>'material_centavos')::bigint<>2000 OR (r->>'industrial_classificado_centavos')::bigint<>8000 OR (r->>'rateado_centavos')::bigint<>0 THEN RAISE EXCEPTION 'base incorreta: %',r;END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l2,1,gen_random_uuid(),100,'Fábrica errada');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'A fábrica não corresponde%';END;
 IF NOT negado THEN RAISE EXCEPTION 'centro de custo desrespeitado';END IF;
 r:=public.ew_rateio_industrial_criar(e,t,l,1,op_id,3000,'Horas trabalhadas');rid:=(r->>'id')::uuid;
 r:=public.ew_rateio_industrial_criar(e,t,l,1,op_id,3000,'Horas trabalhadas');IF NOT (r->>'repetido')::boolean THEN RAISE EXCEPTION 'idempotência';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),2001,'Acima do saldo');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Rateio supera%';END;
 IF NOT negado THEN RAISE EXCEPTION 'rateio excedente';END IF;
 PERFORM public.ew_rateio_industrial_criar(e,t2,l,1,gen_random_uuid(),1000,'Rateio de energia');
 r:=public.ew_rateio_industrial_consultar(e,'2026-11-01','2026-11-30');
 IF (r->>'rateado_centavos')::bigint<>4000 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'itens') x WHERE x->>'codigo'='EA' AND (x->>'receita_centavos')::bigint=10000 AND (x->>'material_centavos')::bigint=2000 AND (x->>'rateio_centavos')::bigint=4000) THEN RAISE EXCEPTION 'contribuição por código incorreta: %',r;END IF;
 r:=public.ew_dre_consultar(e,'2026-11-01','2026-11-30');IF (r->'classes'->>'CUSTO_MAO_OBRA')::bigint<>5000 OR (r->'classes'->>'CUSTO_INDIRETO')::bigint<>3000 THEN RAISE EXCEPTION 'rateio duplicou DRE';END IF;
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),1,'CUSTO_MAO_OBRA','Revisão de classificação');
 r:=public.ew_rateio_industrial_consultar(e,'2026-11-01','2026-11-30');IF (r->>'rateios_pendentes')::int<>1 OR (r->>'rateado_centavos')::bigint<>1000 THEN RAISE EXCEPTION 'classificação alterada não sinalizada';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l,2,gen_random_uuid(),100,'Versão revisada');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Revise e estorne%';END;
 IF NOT negado THEN RAISE EXCEPTION 'rateio anterior não reservado';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Revisão de rateio');
 INSERT INTO public.test_rateio_race VALUES(t,l,2);
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_consultar(e2,'2026-11-01','2026-11-30');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'acesso cruzado';END IF;
END $$;
SELECT 'OK: rateio por liberação, classificação, centro de custo, contribuição e DRE sem duplicidade' AS resultado;

DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';t uuid:=gen_random_uuid();a uuid;b uuid;op uuid:=gen_random_uuid();sel jsonb;p jsonb;r jsonb;negado boolean;
BEGIN
 SELECT id INTO a FROM public.liberacoes_corte WHERE fabrica='AFOGADOS' LIMIT 1;
 SELECT id INTO b FROM public.liberacoes_corte WHERE fabrica='IMBIRIBEIRA' LIMIT 1;
 UPDATE public.esquadrias SET largura_mm=2000 WHERE id=(SELECT esquadria_id FROM public.liberacoes_corte WHERE id=b);
 INSERT INTO ew_financeiro_interna.titulos VALUES(t,e,'PAGAR','MANUAL',NULL,'2026-11-30','Energia','GERAL',101,'Energia lote',NULL);
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),0,'CUSTO_INDIRETO','Energia reconhecida');
 sel:=jsonb_build_array(jsonb_build_object('id',a,'peso_kg',1),jsonb_build_object('id',b,'peso_kg',3));
 IF has_function_privilege('anon','public.ew_rateio_industrial_lote(uuid,uuid,int,uuid,text,jsonb,text,boolean,jsonb)','EXECUTE') OR has_table_privilege('authenticated','ew_financeiro_interna.rateios_lotes','SELECT') THEN RAISE EXCEPTION 'acesso direto indevido';END IF;
 p:=public.ew_rateio_industrial_lote(e,t,1,op,'PESO_INFORMADO',sel,'Peso informado',false,NULL);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'linhas') x WHERE (x->>'id')::uuid=b AND (x->>'centavos')::int=76) THEN RAISE EXCEPTION 'peso incorreto %',p;END IF;
 p:=public.ew_rateio_industrial_lote(e,t,1,op,'QUANTIDADE',sel,'Quantidade',false,NULL);
 IF (SELECT sum((x->>'centavos')::int) FROM jsonb_array_elements(p->'linhas') x)<>101 THEN RAISE EXCEPTION 'centavos';END IF;
 p:=public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Área liberada',false,NULL);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'linhas') x WHERE (x->>'id')::uuid=b AND (x->>'centavos')::int=67) THEN RAISE EXCEPTION 'area incorreta %',p;END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE titulo_id=t) THEN RAISE EXCEPTION 'previa gravou';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Área liberada',true,'[]');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Saldo ou critérios%';END;
 IF NOT negado THEN RAISE EXCEPTION 'previa divergente aceita';END IF;
 r:=public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Área liberada',true,p->'linhas');
 IF (SELECT sum(valor_centavos) FROM ew_financeiro_interna.rateios_industriais WHERE titulo_id=t)<>101 THEN RAISE EXCEPTION 'lote não fecha';END IF;
 r:=public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Área liberada',true,p->'linhas');
 IF NOT (r->>'repetido')::boolean OR (SELECT count(*) FROM ew_financeiro_interna.rateios_industriais WHERE titulo_id=t)<>2 THEN RAISE EXCEPTION 'repetição duplicou';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Outra justificativa',true,p->'linhas');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Identificador do lote%';END;
 IF NOT negado THEN RAISE EXCEPTION 'reuso de lote alterado';END IF;
 SET LOCAL test.perm='no';
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_lote(e,t,1,op,'AREA',sel,'Área liberada',true,p->'linhas');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'permissao indevida';END IF;
 SET LOCAL test.perm='yes';
END $$;
SELECT 'OK: lote atomico, area, peso informado, previa, centavos e idempotencia' AS resultado;
SET test.perm='yes';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';o uuid;l uuid;t uuid:=gen_random_uuid();td uuid:=gen_random_uuid();op uuid:=gen_random_uuid();r jsonb;negado boolean;antes jsonb;depois jsonb;
BEGIN
 SELECT id INTO o FROM public.obras WHERE empresa_id=e AND codigo='A';
 SELECT id INTO l FROM public.liberacoes_corte WHERE fabrica='AFOGADOS' LIMIT 1;
 INSERT INTO ew_financeiro_interna.titulos VALUES(t,e,'PAGAR','MANUAL',NULL,'2026-11-30','Instalação','GERAL',4000,'Equipe de instalação',NULL),(td,e,'PAGAR','MANUAL',NULL,'2026-11-30','Comercial','GERAL',1000,'Comissão',NULL);
 PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),0,'CUSTO_SERVICOS','Serviço de instalação');
 PERFORM public.ew_dre_classificar_titulo(e,td,gen_random_uuid(),0,'DESPESA_COMERCIAL','Comissão da obra');
 antes:=public.ew_dre_consultar(e,'2026-11-01','2026-11-30');
 PERFORM public.ew_apropriacao_obra_criar(e,op,t,o,1,'INSTALACAO',3000,'Equipe de instalação');
 r:=public.ew_apropriacao_obra_criar(e,op,t,o,1,'INSTALACAO',3000,'Equipe de instalação');
 IF NOT (r->>'repetido')::boolean THEN RAISE EXCEPTION 'idempotência';END IF;
 negado:=false;BEGIN PERFORM public.ew_apropriacao_obra_criar(e,gen_random_uuid(),t,o,1,'INSTALACAO',1001,'Acima do saldo');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Apropriação supera%';END;
 IF NOT negado THEN RAISE EXCEPTION 'saldo excedido';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),100,'Rateio duplicado');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Título reservado%';END;
 IF NOT negado THEN RAISE EXCEPTION 'título usado duas vezes';END IF;
 PERFORM public.ew_apropriacao_obra_criar(e,gen_random_uuid(),td,o,1,'DESPESA_OBRA',1000,'Comissão atribuída');
 INSERT INTO public.ew_obra_faturamentos VALUES(gen_random_uuid(),e,o,'instalacao',50,'emitido',NULL,'2026-11-20','2026-11-20T10:00:00Z','INST-001');
 r:=public.ew_rentabilidade_obra_consultar(e,'2026-11-01','2026-11-30');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') x WHERE x->>'id'=o::text AND (x->>'receita_instalacao')::bigint=5000 AND (x->>'custo_instalacao')::bigint=3000 AND (x->>'despesas')::bigint=1000) THEN RAISE EXCEPTION 'resultado incorreto %',r;END IF;
 depois:=public.ew_dre_consultar(e,'2026-11-01','2026-11-30');
 IF antes->'classes' IS DISTINCT FROM depois->'classes' THEN RAISE EXCEPTION 'apropriação duplicou DRE';END IF;
 PERFORM public.ew_apropriacao_obra_estornar(e,gen_random_uuid(),op,'Estorno de teste');
 r:=public.ew_rentabilidade_obra_consultar(e,'2026-11-01','2026-11-30');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') x WHERE x->>'id'=o::text AND (x->>'custo_instalacao')::bigint=0) THEN RAISE EXCEPTION 'estorno incorreto';END IF;
 IF has_function_privilege('anon','public.ew_rentabilidade_obra_consultar(uuid,date,date)','EXECUTE') OR has_table_privilege('authenticated','ew_financeiro_interna.apropriacoes_obra','SELECT') THEN RAISE EXCEPTION 'acesso indevido';END IF;
END $$;
SELECT 'OK: apropriação e rentabilidade sem duplicidade' AS resultado;
SET test.perm='yes';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';mes date:='2026-11-01'::date;op uuid:=gen_random_uuid();r jsonb;negado boolean;foto jsonb;
BEGIN
 -- Mês sintético deve estar encerrado para testar a fotografia com receitas reais da fixture.
 IF mes>=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN
  mes:=(date_trunc('month',now() AT TIME ZONE 'America/Recife')-interval '1 month')::date;
  UPDATE public.ew_obra_faturamentos SET data_faturamento=mes+9 WHERE empresa_id=e;
 END IF;
 PERFORM public.ew_dre_fechamento_salvar(e,op,mes,0,'Consolidação gerencial');
 r:=public.ew_dre_fechamento_salvar(e,op,mes,0,'Consolidação gerencial');
 IF NOT (r->>'repetido')::boolean THEN RAISE EXCEPTION 'duplicidade';END IF;
 r:=public.ew_dre_fechamento_consultar(e,mes);foto:=r->0->'dados';
 IF jsonb_array_length(r)<>1 OR foto->'dre' IS NULL OR foto->'rentabilidade' IS NULL OR (foto->'dre'->>'fabricacao_centavos')::bigint IS DISTINCT FROM 10000::bigint OR (foto->'dre'->>'instalacao_centavos')::bigint IS DISTINCT FROM 5000::bigint THEN RAISE EXCEPTION 'fotografia incompleta';END IF;
 PERFORM public.ew_dre_fechamento_salvar(e,gen_random_uuid(),mes,1,'Revisão gerencial');
 r:=public.ew_dre_fechamento_consultar(e,mes);
 IF jsonb_array_length(r)<>2 OR (r->0->>'versao')::int<>2 OR r->1->'dados' IS DISTINCT FROM foto THEN RAISE EXCEPTION 'histórico perdido';END IF;
 negado:=false;BEGIN PERFORM public.ew_dre_fechamento_salvar(e,gen_random_uuid(),date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,0,'Mês ainda aberto');EXCEPTION WHEN OTHERS THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'mês em curso aceito';END IF;
 IF has_function_privilege('anon','public.ew_dre_fechamento_consultar(uuid,date)','EXECUTE') OR has_table_privilege('authenticated','ew_financeiro_interna.fechamentos_dre','SELECT') THEN RAISE EXCEPTION 'acesso indevido';END IF;
END $$;
SET test.perm='yes';
DO $peso$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';o uuid;l uuid;v uuid:=gen_random_uuid();p uuid:=gen_random_uuid();m uuid:=gen_random_uuid();peso numeric;
BEGIN
 SELECT es.obra_id,lc.id INTO o,l FROM public.liberacoes_corte lc JOIN public.esquadrias es ON es.id=lc.esquadria_id WHERE lc.fabrica='IMBIRIBEIRA' LIMIT 1;
 INSERT INTO public.ew_perfis VALUES(p,e,0.5);
 INSERT INTO public.ew_materiais_variacoes VALUES(v,e,'perfil',p);
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,origem,quantidade_delta,liberacao_id,criado_em,variacao_id,comprimento_mm,unidade) VALUES(m,e,o,'PLANO_CORTE',-2,l,'2026-11-05T10:00:00Z',v,6000,'BARRA');
 peso:=ew_compras_interna.peso_liberacao(e,l,'2026-11-30');
 IF peso IS DISTINCT FROM 6::numeric THEN RAISE EXCEPTION 'Peso congelado incorreto: %',peso;END IF;
 UPDATE public.ew_perfis SET peso_kg_m=1 WHERE id=p;
 IF ew_compras_interna.peso_liberacao(e,l,'2026-11-30') IS DISTINCT FROM 6::numeric THEN RAISE EXCEPTION 'Cadastro mudou peso histórico';END IF;
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,origem,quantidade_delta,estorno_de_id,criado_em) VALUES(gen_random_uuid(),e,o,'ESTORNO',1,m,'2026-11-06T10:00:00Z');
 IF ew_compras_interna.peso_liberacao(e,l,'2026-11-30') IS DISTINCT FROM 3::numeric THEN RAISE EXCEPTION 'Estorno não conservou peso';END IF;
END;$peso$;
ROLLBACK;
SELECT 'PASS: rateio, apropriação, rentabilidade, fechamento e peso histórico em fixture descartável' resultado;
