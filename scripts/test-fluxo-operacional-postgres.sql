\set ON_ERROR_STOP on
-- EXCLUSIVO CI: fontes físicas e autorização simuladas; funções de custo capturadas do catálogo 46.29.92 e demais funções das migrações versionadas.
-- Banco descartável exclusivo dos testes. Não executar em produção.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_permissao(text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF current_setting('test.perm',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sem permissão'; END IF; END $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida'; END IF; END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND current_setting('test.perm',true)='yes' $$;
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid,arquivada_em timestamptz);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,codigo text,quantidade integer,largura_mm numeric,altura_mm numeric);
CREATE TABLE public.ew_obra_orcamento(empresa_id uuid,obra_id uuid,fabricacao numeric,instalacao numeric);
CREATE TABLE public.ew_precificacao_revisoes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,estado text,versao int,fabricacao_distribuida_centavos bigint,instalacao_distribuida_centavos bigint);
CREATE TABLE public.ew_precificacao_revisoes_itens(revisao_id uuid,empresa_id uuid,obra_id uuid,esquadria_id uuid,quantidade integer,largura_mm numeric,altura_mm numeric,area_m2 numeric(20,6),fabricacao_centavos bigint,instalacao_centavos bigint);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,categoria text,data_faturamento date,numero_documento text,observacoes text,valor_total numeric(14,2) CHECK(valor_total>0),criado_por uuid,operacao_id uuid,status text DEFAULT 'emitido',cancelado_por uuid,cancelado_em timestamptz,UNIQUE(empresa_id,operacao_id));
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,empresa_id uuid,esquadria_id uuid,quantidade numeric(14,6) CHECK(quantidade>0),valor_unitario numeric(14,4) CHECK(valor_unitario>0),valor_total numeric(14,2) CHECK(valor_total>0),area_m2 numeric(18,6),preco_m2 numeric(16,4));
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,cancelado_em timestamptz);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,esquadria_id uuid,natureza text,tipo_saida text,quantidade numeric,composicao_revisao_id uuid,equivalente_expedido numeric);
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid,folhas_por_unidade int);
CREATE SCHEMA ew_compras_interna;
CREATE SCHEMA ew_financeiro_interna;
ALTER TABLE public.obras ADD COLUMN nome text, ADD COLUMN codigo text;
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN criado_em timestamptz DEFAULT clock_timestamp();
ALTER TABLE public.romaneios ADD COLUMN data_saida date,ADD COLUMN criado_em timestamptz;
ALTER TABLE public.romaneios_itens ADD COLUMN fabrica text,ADD COLUMN area_m2 numeric;
CREATE TABLE public.liberacoes_corte(id uuid PRIMARY KEY,esquadria_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_liberacoes_lotes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,origem text,quantidade_delta numeric,liberacao_id uuid,lote_id uuid,local_estoque text,estorno_de_id uuid,criado_em timestamptz);
CREATE TABLE public.ew_estornos_parcelas(empresa_id uuid,movimento_original_id uuid,movimento_estorno_id uuid,quantidade numeric);
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,quantidade numeric,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,lote_id uuid,operacao_id uuid,quantidade numeric,destino_tipo text,destino_id uuid,destino_galpao text,custo_centavos bigint,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text,cancelado_em timestamptz);
CREATE TABLE ew_financeiro_interna.titulos(empresa_id uuid,tipo text,origem_tipo text,cancelado_em timestamptz,competencia date,categoria text,centro_custo text,valor_centavos bigint);
CREATE TABLE public.ew_compras_locais_empresa(empresa_id uuid,id uuid,excluido_em timestamptz,ativo boolean);
CREATE TABLE ew_compras_interna.custo_movimentos_fisicos(empresa_id uuid,id uuid,tipo text,local_id uuid,galpao text,tipo_material text,material_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,estorno_de_id uuid);
CREATE TABLE ew_compras_interna.custo_movimentos_reconhecidos(empresa_id uuid,id uuid,estornado boolean);
CREATE TABLE ew_compras_interna.lotes_aquisicao_evidencias(empresa_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,tipo_material text,material_id uuid,comprimento_mm integer,unidade text,categoria text,quantidade numeric,custo_centavos bigint);
ALTER TABLE ew_compras_interna.custo_eventos ADD COLUMN evento_id uuid DEFAULT gen_random_uuid(),ADD COLUMN parte integer,ADD COLUMN fragmento_origem uuid,ADD COLUMN criado_por uuid,ADD COLUMN estornado_por uuid,ADD COLUMN estorno_operacao uuid,ADD UNIQUE(empresa_id,operacao_id,parte);
CREATE TABLE ew_compras_interna.custo_fragmentos(empresa_id uuid,lote_id uuid,fragmento_id uuid DEFAULT gen_random_uuid(),inicio numeric,fim numeric,tipo text,local_id uuid,galpao text,evento_origem uuid);
CREATE VIEW ew_compras_interna.custo_saldos_fragmentos AS
 SELECT f.empresa_id,
    f.lote_id,
    f.fragmento_id,
    f.inicio,
    f.fim,
    f.tipo,
    f.local_id,
    f.galpao,
    f.evento_origem,
    f.fim - f.inicio AS quantidade,
    (round(l.custo_centavos::numeric * f.fim / l.quantidade) - round(l.custo_centavos::numeric * f.inicio / l.quantidade))::bigint AS custo_centavos
   FROM ew_compras_interna.custo_fragmentos f
     JOIN ew_compras_interna.custo_lotes l USING (empresa_id, lote_id)
  WHERE l.cancelado_em IS NULL AND (f.evento_origem IS NULL OR (EXISTS ( SELECT 1
           FROM ew_compras_interna.custo_eventos e
          WHERE e.empresa_id = f.empresa_id AND e.lote_id = f.lote_id AND e.evento_id = f.evento_origem AND e.estornado_em IS NULL))) AND NOT (EXISTS ( SELECT 1
           FROM ew_compras_interna.custo_eventos e
          WHERE e.empresa_id = f.empresa_id AND e.lote_id = f.lote_id AND e.fragmento_origem = f.fragmento_id AND e.estornado_em IS NULL));
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_estornar_evento(p_empresa uuid, p_lote uuid, p_evento uuid, p_op uuid, p_usuario uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e ew_compras_interna.custo_eventos%ROWTYPE;
BEGIN
 IF p_op IS NULL OR p_usuario IS NULL THEN RAISE EXCEPTION 'Estorno inválido'; END IF;
 PERFORM 1 FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote AND cancelado_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
 IF NOT FOUND THEN RAISE EXCEPTION 'Evento inexistente'; END IF;
 IF e.estornado_em IS NOT NULL THEN IF e.estorno_operacao=p_op THEN RETURN; END IF; RAISE EXCEPTION 'Evento já estornado'; END IF;
 IF EXISTS(SELECT 1 FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_eventos z ON z.empresa_id=f.empresa_id AND z.lote_id=f.lote_id AND z.fragmento_origem=f.fragmento_id AND z.estornado_em IS NULL WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.evento_origem=p_evento) THEN RAISE EXCEPTION 'Estorne primeiro as movimentações dependentes'; END IF;
 UPDATE ew_compras_interna.custo_eventos SET estornado_em=clock_timestamp(),estornado_por=p_usuario,estorno_operacao=p_op WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
END;$function$;
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_mover_fragmento(p_empresa uuid, p_lote uuid, p_fragmento uuid, p_op uuid, p_parte integer, p_qtd numeric, p_tipo text, p_local uuid, p_galpao text, p_usuario uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE l ew_compras_interna.custo_lotes%ROWTYPE; a ew_compras_interna.custo_fragmentos%ROWTYPE; e ew_compras_interna.custo_eventos%ROWTYPE; v uuid; cent bigint;
BEGIN
 IF p_usuario IS NULL OR p_op IS NULL OR p_qtd IS NULL OR p_qtd<=0 OR p_qtd>1000000 OR p_qtd<>round(p_qtd,3) THEN RAISE EXCEPTION 'Operação inválida'; END IF;
 SELECT * INTO l FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote FOR UPDATE;
 IF NOT FOUND OR l.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND operacao_id=p_op AND parte=p_parte;
 IF FOUND THEN
  IF e.estornado_em IS NOT NULL OR (e.lote_id,e.fragmento_origem,e.quantidade,e.destino_tipo,e.destino_id,e.destino_galpao) IS DISTINCT FROM (p_lote,p_fragmento,p_qtd,p_tipo,p_local,p_galpao) THEN RAISE EXCEPTION 'Operação reutilizada'; END IF;
  RETURN e.evento_id;
 END IF;
 SELECT f.* INTO a FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_saldos_fragmentos s USING(empresa_id,lote_id,fragmento_id)
 WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.fragmento_id=p_fragmento;
 IF NOT FOUND OR a.tipo='PRODUCAO' OR p_qtd>a.fim-a.inicio OR (a.tipo,a.local_id,a.galpao)=(p_tipo,p_local,p_galpao)
 OR (p_tipo='PRODUCAO' AND (a.tipo<>'OBRA' OR a.local_id<>p_local)) THEN RAISE EXCEPTION 'Fragmento indisponível ou destino inválido'; END IF;
 cent:=(round(l.custo_centavos::numeric*(a.inicio+p_qtd)/l.quantidade)-round(l.custo_centavos::numeric*a.inicio/l.quantidade))::bigint;
 INSERT INTO ew_compras_interna.custo_eventos(empresa_id,lote_id,operacao_id,parte,fragmento_origem,quantidade,destino_tipo,destino_id,destino_galpao,custo_centavos,criado_por)
 VALUES(p_empresa,p_lote,p_op,p_parte,p_fragmento,p_qtd,p_tipo,p_local,p_galpao,cent,p_usuario) RETURNING evento_id INTO v;
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio,a.inicio+p_qtd,p_tipo,p_local,p_galpao,v);
 IF a.inicio+p_qtd<a.fim THEN
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio+p_qtd,a.fim,a.tipo,a.local_id,a.galpao,v);
 END IF;
 RETURN v;
END;$function$;
\ir ../database/proposals/20261128_faturamento_flexivel_v462937.sql
\ir ../database/proposals/20261128_estoque_valorizado_resumo_v462938.sql
\ir ../database/proposals/20261128_resultados_gerenciais_v462940.sql
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); u uuid:=auth.uid(); o uuid:=gen_random_uuid(); local uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); rev uuid:=gen_random_uuid(); mat uuid:=gen_random_uuid(); l1 uuid:=gen_random_uuid(); l2 uuid:=gen_random_uuid(); m1 uuid:=gen_random_uuid(); m2 uuid:=gen_random_uuid(); it1 uuid:=gen_random_uuid(); it2 uuid:=gen_random_uuid(); f1 uuid:=gen_random_uuid(); f2 uuid:=gen_random_uuid(); tr uuid:=gen_random_uuid(); tr2 uuid:=gen_random_uuid(); ev uuid; ev2 uuid; frag uuid; consumo uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); lib uuid:=gen_random_uuid(); rom uuid:=gen_random_uuid(); fat uuid; inst uuid; instop uuid:=gen_random_uuid(); fatop uuid:=gen_random_uuid(); est uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); r jsonb; negado boolean; hoje date:=(clock_timestamp() AT TIME ZONE 'America/Recife')::date; h timestamptz:=clock_timestamp()-interval '1 minute';
BEGIN
 INSERT INTO public.usuarios_empresas VALUES(u,e),(u,b);
 INSERT INTO public.obras(id,empresa_id,nome,codigo) VALUES(o,e,'Obra sintética homologação','HOMOLOG');
 INSERT INTO public.esquadrias VALUES(s,e,o,'EA01',1,1000,1000);
 INSERT INTO public.ew_compras_locais_empresa VALUES(e,local,NULL,true);
 INSERT INTO public.ew_obra_orcamento VALUES(e,o,1000,200);
 INSERT INTO public.ew_precificacao_revisoes VALUES(rev,e,o,'aprovada',1,100000,20000);
 INSERT INTO public.ew_precificacao_revisoes_itens VALUES(rev,e,o,s,1,1000,1000,1,100000,20000);
 -- Recebimentos parciais simulados: 6 e 4 barras, custo total R$ 1.000.
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,m1,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',6,'COMPRA',NULL);
 INSERT INTO ew_compras_interna.custo_lotes(empresa_id,lote_id,fonte,item_fiscal_id,movimento_id,quantidade,custo_centavos,categoria) VALUES(e,l1,'PEDIDO_EMPRESA',it1,m1,6,60000,'aluminio');
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'PEDIDO_EMPRESA',it1,m1,'TECNICO',mat,6000,'BARRA','aluminio',6,60000);
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l1,f1,0,6,'EMPRESA',local,'IMBIRIBEIRA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,m1,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 60000 THEN RAISE EXCEPTION 'Primeira entrega parcial: %',r;END IF;
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,m2,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',4,'COMPRA',NULL);
 INSERT INTO ew_compras_interna.custo_lotes(empresa_id,lote_id,fonte,item_fiscal_id,movimento_id,quantidade,custo_centavos,categoria) VALUES(e,l2,'PEDIDO_EMPRESA',it2,m2,4,40000,'aluminio');
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'PEDIDO_EMPRESA',it2,m2,'TECNICO',mat,6000,'BARRA','aluminio',4,40000);
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l2,f2,0,4,'EMPRESA',local,'IMBIRIBEIRA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,m2,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Recebimento completo: %',r;END IF;
 -- Executa funções reais de fracionamento e estorno (snapshot de definições do banco 46.29.92).
 ev:=ew_compras_interna.custo_mover_fragmento(e,l1,f1,tr,1,4,'OBRA',o,'AFOGADOS',u);
 IF ew_compras_interna.custo_mover_fragmento(e,l1,f1,tr,1,4,'OBRA',o,'AFOGADOS',u) IS DISTINCT FROM ev THEN RAISE EXCEPTION 'Duplicidade de transferência';END IF;
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,tr,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',-4,'TRANSFERENCIA',NULL),(e,tr2,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',4,'TRANSFERENCIA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,tr,false),(e,tr2,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Transferência alterou valor: %',r;END IF;
 SELECT fragmento_id INTO STRICT frag FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND lote_id=l1 AND tipo='OBRA';
 ev2:=ew_compras_interna.custo_mover_fragmento(e,l1,frag,op,1,2,'PRODUCAO',o,'AFOGADOS',u);
 INSERT INTO public.liberacoes_corte VALUES(lib,s,NULL,'AFOGADOS');
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(consumo,e,o,'PLANO_CORTE',-2,lib,NULL,'AFOGADOS',NULL,h);
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,consumo,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',-2,'PLANO_CORTE',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,consumo,false);
 INSERT INTO ew_compras_interna.custo_consumos_integrados VALUES(e,consumo,op,2,NULL);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 80000 THEN RAISE EXCEPTION 'Consumo não baixado: %',r;END IF;
 negado:=false;BEGIN PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev,gen_random_uuid(),u);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Estorne primeiro%';END;IF NOT negado THEN RAISE EXCEPTION 'Transferência com consumo não bloqueada';END IF;
 negado:=false;BEGIN PERFORM public.ew_registrar_faturamento_financeiro(e,o,'fabricacao',hoje,'HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',1000,'area_m2',1,'preco_m2',1000,'modo_preco','auto','valor_centavos',100000,'saldo_antes_centavos',100000)),fatop,true);EXCEPTION WHEN OTHERS THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Faturamento antes da expedição';END IF;
 INSERT INTO public.romaneios(id,empresa_id,obra_id,status,data_saida,criado_em) VALUES(rom,e,o,'emitido',hoje,h);
 INSERT INTO public.romaneios_itens(romaneio_id,esquadria_id,natureza,tipo_saida,quantidade,fabrica,area_m2) VALUES(rom,s,'esquadria','completo',1,'AFOGADOS',1);
 r:=public.ew_registrar_faturamento_financeiro(e,o,'fabricacao',hoje,'HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',1000,'area_m2',1,'preco_m2',1000,'modo_preco','auto','valor_centavos',100000,'saldo_antes_centavos',100000)),fatop,true);
 fat:=(r->>'id')::uuid;IF (r->>'valor_total')::numeric IS DISTINCT FROM 1000 THEN RAISE EXCEPTION 'Faturamento errado';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'consumos_pendentes')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Resultado material gerencial incorreto: %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'fabrica') a WHERE a->>'fabrica'='AFOGADOS' AND (a->>'faturamento_centavos')::bigint=100000 AND (a->>'material_centavos')::bigint=20000) THEN RAISE EXCEPTION 'Fábrica incorreta';END IF;
 -- A mesma esquadria também deve faturar instalação, sem duplicar o custo industrial.
 negado:=false;BEGIN PERFORM public.ew_registrar_faturamento_financeiro(e,o,'instalacao',hoje,'INST-HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',200,'area_m2',1,'preco_m2',200,'modo_preco','auto','valor_centavos',20000,'saldo_antes_centavos',20000)),instop,false);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM ILIKE '%instala%';END;IF NOT negado THEN RAISE EXCEPTION 'Instalação sem confirmação não bloqueada';END IF;
 r:=public.ew_registrar_faturamento_financeiro(e,o,'instalacao',hoje,'INST-HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',200,'area_m2',1,'preco_m2',200,'modo_preco','auto','valor_centavos',20000,'saldo_antes_centavos',20000)),instop,true);
 inst:=(r->>'id')::uuid;
 IF (r->>'valor_total')::numeric IS DISTINCT FROM 200 THEN RAISE EXCEPTION 'Faturamento instalação incorreto';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Receita ou custo duplicado: %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') a WHERE a->>'obra_id'=o::text AND (a->>'faturamento_centavos')::bigint=120000 AND (a->>'material_centavos')::bigint=20000) THEN RAISE EXCEPTION 'Contribuição material da obra não conciliada';END IF;
 PERFORM public.ew_cancelar_faturamento_financeiro(e,inst,'Estorno instalação homologação');
 IF NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos WHERE id=inst AND cancelado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico instalação perdido';END IF;
 PERFORM public.ew_cancelar_faturamento_financeiro(e,fat,'Estorno homologação');
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 0 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Cancelamento financeiro alterou custo físico';END IF;
 -- Cancelamento de ambos os documentos não pode apagar suas linhas nem o consumo.
 IF (SELECT count(*) FROM public.ew_obra_faturamentos WHERE empresa_id=e AND obra_id=o AND id IN (fat,inst) AND status='cancelado' AND cancelado_em IS NOT NULL)<>2 THEN RAISE EXCEPTION 'Histórico dos documentos cancelados';END IF;
 IF (SELECT count(*) FROM public.ew_obra_faturamentos_itens WHERE empresa_id=e AND faturamento_id IN (fat,inst))<>2 THEN RAISE EXCEPTION 'Histórico de itens faturados perdido';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 0 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Estorno instalação interferiu no custo';END IF;
 -- Reversão do consumo antes da transferência. Movimentos físicos são simulados.
 PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev2,est,u);PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev2,est,u);
 UPDATE ew_compras_interna.custo_consumos_integrados SET estornado_em=now() WHERE empresa_id=e AND movimento_id=consumo;
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(z,e,o,'ESTORNO',2,lib,NULL,'AFOGADOS',consumo,h);
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,z,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',2,'ESTORNO',consumo);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,z,false);
 UPDATE ew_compras_interna.custo_movimentos_reconhecidos SET estornado=true WHERE empresa_id=e AND id=consumo;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);IF (r->>'material_centavos')::bigint IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Custo estornado mantido';END IF;
 PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev,gen_random_uuid(),u);
 IF (SELECT sum(quantidade) FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND tipo='EMPRESA') IS DISTINCT FROM 10 OR (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND tipo='EMPRESA') IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Conservação após reversão';END IF;
 -- A devolução física de transferência deve espelhar os eventos revertidos.
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,gen_random_uuid(),'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',-4,'ESTORNO',tr2),(e,gen_random_uuid(),'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',4,'ESTORNO',tr);
 UPDATE ew_compras_interna.custo_movimentos_reconhecidos SET estornado=true WHERE empresa_id=e AND id IN (tr,tr2);
 IF (SELECT sum(quantidade_delta) FROM ew_compras_interna.custo_movimentos_fisicos WHERE empresa_id=e AND tipo='EMPRESA' AND local_id=local) IS DISTINCT FROM 10 OR (SELECT sum(quantidade_delta) FROM ew_compras_interna.custo_movimentos_fisicos WHERE empresa_id=e AND tipo='OBRA' AND local_id=o) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Conservação física da devolução';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos WHERE empresa_id=e AND evento_id=ev AND estornado_em IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos WHERE empresa_id=e AND evento_id=ev2 AND estornado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico dos eventos de custo perdido';END IF;
 negado:=false;BEGIN PERFORM public.ew_resultados_gerenciais(b,hoje,hoje);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;IF NOT negado THEN RAISE EXCEPTION 'Acesso cruzado';END IF;
 PERFORM set_config('test.perm','no',true);negado:=false;BEGIN PERFORM public.ew_estoque_valorizado_resumo(e);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;IF NOT negado THEN RAISE EXCEPTION 'Acesso sem flag';END IF;
END $$;
SELECT 'OK: fluxo integrado em fixture, recebimentos simulados, fracionamento real, faturamento real, custo, relatórios e estornos' AS resultado;
