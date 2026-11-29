-- Somente preflight no projeto restaurado, sempre dentro de BEGIN/ROLLBACK.
-- Nunca executar automaticamente, nem aplicar em produção.
DO $preflight$
BEGIN
 IF to_regnamespace('ew_financeiro_interna') IS NOT NULL THEN RAISE EXCEPTION 'Base financeira já existe; interromper para revisão';END IF;
 IF EXISTS(SELECT 1 FROM public.ew_obra_faturamentos) OR EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens) THEN RAISE EXCEPTION 'Histórico de faturamento exige reconciliação manual';END IF;
END $preflight$;
CREATE TEMP TABLE ew_piloto_funcoes_antes ON COMMIT DROP AS SELECT p.oid FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna');
-- FONTE 08eaf7e9da13fbcc8284b3c38822d66064dc3a59 database/test_support/20261128_proposta_homologacao_faturamento_fracionado.sql
-- PROPOSTA de homologação, tarefa #189. Não é migração automática.
-- Executar somente após autorização, backup e validação em ambiente isolado.
-- O chamador controla a transação. Sem preenchimento fictício de metadados.
LOCK TABLE public.ew_obra_faturamentos,public.ew_obra_faturamentos_itens IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF EXISTS (SELECT 1 FROM public.ew_obra_faturamentos) OR EXISTS (SELECT 1 FROM public.ew_obra_faturamentos_itens) THEN
  RAISE EXCEPTION 'Há faturamentos existentes; reconciliar histórico antes da migração.';
 END IF;
 IF (SELECT format_type(a.atttypid,a.atttypmod) FROM pg_attribute a WHERE a.attrelid='public.ew_obra_faturamentos_itens'::regclass AND a.attname='quantidade' AND NOT a.attisdropped) IS DISTINCT FROM 'integer' THEN
  RAISE EXCEPTION 'Esquema de origem diferente do inventariado.';
 END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.ew_obra_faturamentos'::regclass)
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.ew_obra_faturamentos_itens'::regclass) THEN
  RAISE EXCEPTION 'RLS obrigatório antes da migração.';
 END IF;
END;$guard$;
ALTER TABLE public.ew_obra_faturamentos
 ADD COLUMN data_faturamento date NOT NULL,
 ADD COLUMN numero_documento text NOT NULL DEFAULT '',
 ADD COLUMN observacoes text NOT NULL DEFAULT '',
 ADD COLUMN criado_por uuid NOT NULL,
 ADD COLUMN cancelado_por uuid,
 ADD COLUMN cancelado_em timestamptz,
 ADD COLUMN operacao_id uuid,
 ADD CONSTRAINT ew_fatura_empresa_id_unique UNIQUE(id,empresa_id),
 ADD CONSTRAINT ew_obra_faturamentos_categoria_check CHECK(categoria IN ('fabricacao','instalacao')),
 ADD CONSTRAINT ew_obra_faturamentos_status_check CHECK(status IN ('emitido','cancelado'));
ALTER TABLE public.ew_obra_faturamentos_itens ALTER COLUMN quantidade TYPE numeric(14,6) USING quantidade::numeric(14,6);
CREATE UNIQUE INDEX ew_audit_esquadrias_empresa_id_uq ON public.esquadrias(empresa_id,id);
ALTER TABLE public.ew_obra_faturamentos_itens
 ADD CONSTRAINT ew_fatura_itens_empresa_fk FOREIGN KEY(faturamento_id,empresa_id) REFERENCES public.ew_obra_faturamentos(id,empresa_id),
 ADD CONSTRAINT ew_fk_fatura_esq_empresa FOREIGN KEY(empresa_id,esquadria_id) REFERENCES public.esquadrias(empresa_id,id);
CREATE UNIQUE INDEX ew_fatura_documento_categoria_unico ON public.ew_obra_faturamentos(empresa_id,obra_id,categoria,upper(btrim(numero_documento))) WHERE status='emitido';
CREATE UNIQUE INDEX ew_fatura_operacao_unica ON public.ew_obra_faturamentos(empresa_id,operacao_id) WHERE operacao_id IS NOT NULL;
CREATE INDEX ew_faturas_por_obra_idx ON public.ew_obra_faturamentos(empresa_id,obra_id,categoria,status);
CREATE INDEX ew_audit_fatura_esq_empresa_idx ON public.ew_obra_faturamentos_itens(empresa_id,esquadria_id);
-- Nenhuma mudança de grants ou políticas neste bloco; a camada de autorização
-- e as RPCs reais são gates independentes antes de liberar o módulo.

-- FONTE ee2ec35973be320b5ea687ca452f47902c446c26 database/test_support/20261128_proposta_homologacao_base_financeira.sql
-- PROPOSTA: somente homologação após revisão, backup e testes. Sem RPC pública.
-- Executar em transação controlada pelo responsável; não cria dados históricos.
CREATE SCHEMA ew_financeiro_interna;
REVOKE ALL ON SCHEMA ew_financeiro_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ew_financeiro_interna.titulos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 operacao_id uuid NOT NULL, dados_operacao jsonb NOT NULL,
 tipo text NOT NULL CHECK(tipo IN ('PAGAR','RECEBER')),
 origem_tipo text NOT NULL CHECK(origem_tipo IN ('MANUAL','FATURAMENTO_OBRA','DESPESA_OBRA','NOTA_ESTOQUE')),
 origem_id uuid,
 descricao text NOT NULL CHECK(length(btrim(descricao)) BETWEEN 3 AND 200),
 contraparte text NOT NULL CHECK(length(btrim(contraparte)) BETWEEN 1 AND 200),
 numero_documento text NOT NULL CHECK(length(numero_documento)<=120),
 categoria text NOT NULL CHECK(length(btrim(categoria)) BETWEEN 1 AND 80),
 centro_custo text NOT NULL CHECK(length(btrim(centro_custo)) BETWEEN 1 AND 180),
 galpao_id uuid,
 competencia date NOT NULL, vencimento date NOT NULL,
 valor_centavos bigint NOT NULL CHECK(valor_centavos BETWEEN 1 AND 100000000000000),
 criado_por uuid NOT NULL, criado_em timestamptz NOT NULL DEFAULT now(),
 cancelado_em timestamptz, cancelado_por uuid, cancelamento_motivo text, cancelamento_operacao_id uuid,
 UNIQUE(empresa_id,id), UNIQUE(empresa_id,operacao_id), UNIQUE(empresa_id,cancelamento_operacao_id),
 CHECK((origem_tipo='MANUAL')=(origem_id IS NULL)),
 CHECK((cancelado_em IS NULL AND cancelado_por IS NULL AND cancelamento_motivo IS NULL AND cancelamento_operacao_id IS NULL) OR
 (cancelado_em IS NOT NULL AND cancelado_por IS NOT NULL AND cancelamento_motivo IS NOT NULL AND length(btrim(cancelamento_motivo)) BETWEEN 5 AND 400 AND cancelamento_operacao_id IS NOT NULL))
);
CREATE UNIQUE INDEX ew_fin_titulo_origem_ativa ON ew_financeiro_interna.titulos(empresa_id,origem_tipo,origem_id) WHERE origem_id IS NOT NULL AND cancelado_em IS NULL;
CREATE INDEX ew_fin_titulos_vencimento ON ew_financeiro_interna.titulos(empresa_id,vencimento,id);
CREATE TABLE ew_financeiro_interna.baixas(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), empresa_id uuid NOT NULL, titulo_id uuid NOT NULL,
 operacao_id uuid NOT NULL, valor_centavos bigint NOT NULL CHECK(valor_centavos BETWEEN 1 AND 100000000000000),
 data_baixa date NOT NULL, meio text NOT NULL CHECK(length(meio)<=80), observacoes text NOT NULL CHECK(length(observacoes)<=400),
 criado_por uuid NOT NULL, criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz, estornado_por uuid, estorno_motivo text, estorno_operacao_id uuid,
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),
 UNIQUE(empresa_id,operacao_id), UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_motivo IS NULL AND estorno_operacao_id IS NULL) OR
 (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_motivo IS NOT NULL AND length(btrim(estorno_motivo)) BETWEEN 5 AND 400 AND estorno_operacao_id IS NOT NULL))
);
CREATE INDEX ew_fin_baixas_titulo ON ew_financeiro_interna.baixas(empresa_id,titulo_id,estornado_em);
CREATE INDEX ew_fin_baixas_data ON ew_financeiro_interna.baixas(empresa_id,data_baixa);
ALTER TABLE ew_financeiro_interna.titulos ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.baixas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ew_financeiro_interna FROM PUBLIC,anon,authenticated,service_role;

-- FONTE ee2ec35973be320b5ea687ca452f47902c446c26 database/test_support/20261128_proposta_homologacao_origens_baixas.sql
-- PROPOSTA independente do PR #186. Depende da base privada e das colunas de faturamento do PR #190.
-- Não aplicar antes de revisão, backup, autorização e validação no ambiente de homologação.
CREATE VIEW ew_financeiro_interna.documentos_origem AS
 SELECT f.empresa_id,'FATURAMENTO_OBRA'::text origem_tipo,f.id origem_id,'RECEBER'::text tipo,
  ('Faturamento '||f.categoria||' · '||coalesce(o.nome,'Obra'))::text descricao,coalesce(nullif(o.cliente,''),o.nome,'Cliente') contraparte,
  coalesce(f.numero_documento,'') numero_documento,f.categoria categoria,f.data_faturamento competencia,
  round(f.valor_total*100)::bigint valor_centavos,(f.status='emitido' AND f.cancelado_em IS NULL) valido
 FROM public.ew_obra_faturamentos f JOIN public.obras o ON o.empresa_id=f.empresa_id AND o.id=f.obra_id
 UNION ALL
 SELECT d.empresa_id,'DESPESA_OBRA',d.id,'PAGAR','Despesa '||d.categoria||' · '||coalesce(o.nome,'Obra'),
  coalesce(nullif(d.fornecedor,''),'Fornecedor'),coalesce(d.numero_documento,''),d.categoria,d.data_documento,
  round(d.valor*100)::bigint,(d.status='aprovada' AND d.cancelado_em IS NULL)
 FROM public.ew_obra_despesas d JOIN public.obras o ON o.empresa_id=d.empresa_id AND o.id=d.obra_id
 UNION ALL
 SELECT n.empresa_id,'NOTA_ESTOQUE',n.id,'PAGAR','Compra de estoque próprio',coalesce(f.nome,'Fornecedor'),
  coalesce(n.numero_documento,''),'estoque próprio',n.data_documento,n.valor_centavos,
  (n.status='ATIVA' AND n.cancelado_em IS NULL)
 FROM public.ew_compras_notas_empresa n LEFT JOIN public.ew_fornecedores f ON f.empresa_id=n.empresa_id AND f.id=n.fornecedor_id;

CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir(p_empresa uuid, p_tipo text DEFAULT NULL::text, p_cancelar boolean DEFAULT false, p_origem text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'financeiro.consultar') OR NOT public.ew_pode(p_empresa,'relatorios.financeiros') THEN RAISE EXCEPTION 'Sem acesso ao financeiro empresarial.';END IF;
 IF p_origem='NOTA_ESTOQUE' AND NOT public.ew_pode(p_empresa,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso aos valores de compras.';END IF;
 IF p_tipo IS NOT NULL AND (p_tipo NOT IN ('PAGAR','RECEBER') OR NOT public.ew_pode(p_empresa,
  CASE WHEN p_tipo='PAGAR' AND p_cancelar THEN 'financeiro.cancelar_despesas'
   WHEN p_tipo='RECEBER' AND p_cancelar THEN 'financeiro.cancelar_faturamento'
   WHEN p_tipo='PAGAR' THEN 'financeiro.despesas' ELSE 'financeiro.faturar' END)) THEN RAISE EXCEPTION 'Sem permissão para esta operação financeira.';END IF;
END $function$;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.origem_conferir(p_empresa uuid, p_tipo text, p_id uuid)
 RETURNS ew_financeiro_interna.documentos_origem
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_doc ew_financeiro_interna.documentos_origem%ROWTYPE;
BEGIN
 IF p_tipo='FATURAMENTO_OBRA' THEN PERFORM 1 FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa AND id=p_id FOR SHARE;
 ELSIF p_tipo='DESPESA_OBRA' THEN PERFORM 1 FROM public.ew_obra_despesas WHERE empresa_id=p_empresa AND id=p_id FOR SHARE;
 ELSIF p_tipo='NOTA_ESTOQUE' THEN PERFORM 1 FROM public.ew_compras_notas_empresa WHERE empresa_id=p_empresa AND id=p_id FOR SHARE;
 ELSE RAISE EXCEPTION 'Tipo de documento inválido.';END IF;
 SELECT * INTO v_doc FROM ew_financeiro_interna.documentos_origem WHERE empresa_id=p_empresa AND origem_tipo=p_tipo AND origem_id=p_id AND valido;
 IF NOT FOUND OR v_doc.valor_centavos IS NULL OR v_doc.valor_centavos<=0 THEN RAISE EXCEPTION 'Documento de origem indisponível ou cancelado.';END IF;
 RETURN v_doc;
END $function$;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_criar_titulo(p_empresa_id uuid, p_operacao_id uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_tipo text:=p_dados->>'tipo';v_origem text:=coalesce(p_dados->>'origem_tipo','MANUAL');v_origem_id uuid;
 v_doc ew_financeiro_interna.documentos_origem%ROWTYPE;v_old ew_financeiro_interna.titulos%ROWTYPE;
 v_id uuid;v_valor bigint;v_desc text;v_contra text;v_num text;v_cat text;v_centro text;v_galpao uuid;v_comp date;v_venc date;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id,v_tipo,false,v_origem);
 IF p_operacao_id IS NULL OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' OR v_tipo IS NULL OR v_origem NOT IN ('MANUAL','FATURAMENTO_OBRA','DESPESA_OBRA','NOTA_ESTOQUE') THEN RAISE EXCEPTION 'Dados do título inválidos.';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||'|fin-titulo|'||p_operacao_id::text,0));
 SELECT * INTO v_old FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF v_old.dados_operacao<>p_dados OR v_old.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada ou cancelada.';END IF;
  RETURN jsonb_build_object('id',v_old.id,'valor_centavos',v_old.valor_centavos,'repetido',true);
 END IF;
 IF jsonb_typeof(p_dados->'valor_centavos') IS DISTINCT FROM 'number' OR (p_dados->>'valor_centavos')::numeric<>round((p_dados->>'valor_centavos')::numeric) THEN RAISE EXCEPTION 'Informe valor em centavos inteiros.';END IF;
 v_valor:=(p_dados->>'valor_centavos')::bigint;v_venc:=(p_dados->>'vencimento')::date;
 IF v_valor NOT BETWEEN 1 AND 100000000000000 OR v_venc IS NULL OR v_venc<'1900-01-01'::date OR v_venc>'2200-01-01'::date THEN RAISE EXCEPTION 'Valor ou vencimento inválido.';END IF;
 IF v_origem='MANUAL' THEN
  IF nullif(p_dados->>'origem_id','') IS NOT NULL THEN RAISE EXCEPTION 'Título manual não pode vincular documento.';END IF;
  v_desc:=btrim(coalesce(p_dados->>'descricao',''));v_contra:=btrim(coalesce(p_dados->>'contraparte',''));
  v_num:=btrim(coalesce(p_dados->>'numero_documento',''));v_cat:=btrim(coalesce(p_dados->>'categoria',''));
  v_comp:=(p_dados->>'competencia')::date;
  v_centro:=coalesce(nullif(p_dados->>'centro',''),'GERAL');
  IF v_centro NOT IN ('GERAL','ADMINISTRATIVO') THEN
   v_galpao:=v_centro::uuid;
   SELECT nome INTO v_centro FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=v_galpao AND ativo;
   IF NOT FOUND THEN RAISE EXCEPTION 'Centro de custo não pertence à empresa.';END IF;
  END IF;
 ELSE
  v_origem_id:=(p_dados->>'origem_id')::uuid;
  v_doc:=ew_financeiro_interna.origem_conferir(p_empresa_id,v_origem,v_origem_id);
  IF v_doc.tipo<>v_tipo OR v_doc.valor_centavos<>v_valor THEN RAISE EXCEPTION 'Documento ou valor mudou. Atualize a consulta.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND origem_tipo=v_origem AND origem_id=v_origem_id AND cancelado_em IS NULL) THEN RAISE EXCEPTION 'Documento já programado no financeiro.';END IF;
  v_desc:=left(v_doc.descricao,200);v_contra:=left(v_doc.contraparte,200);v_num:=left(v_doc.numero_documento,120);v_cat:=left(v_doc.categoria,80);v_comp:=v_doc.competencia;v_centro:='GERAL';
 END IF;
 IF v_comp IS NULL OR v_comp<'1900-01-01'::date OR v_comp>'2200-01-01'::date OR length(v_desc) NOT BETWEEN 3 AND 200 OR length(v_contra) NOT BETWEEN 1 AND 200 OR length(v_num)>120 OR length(v_cat) NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'Informe descrição, contraparte, categoria e competência válidas.';END IF;
 INSERT INTO ew_financeiro_interna.titulos(empresa_id,operacao_id,dados_operacao,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,galpao_id,competencia,vencimento,valor_centavos,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_dados,v_tipo,v_origem,v_origem_id,v_desc,v_contra,v_num,v_cat,v_centro,v_galpao,v_comp,v_venc,v_valor,auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'valor_centavos',v_valor,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_baixar(p_empresa_id uuid, p_titulo_id uuid, p_operacao_id uuid, p_valor_centavos bigint, p_data date, p_meio text, p_observacoes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;b ew_financeiro_interna.baixas%ROWTYPE;d ew_financeiro_interna.documentos_origem%ROWTYPE;v_pago bigint;v_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível.';END IF;
 PERFORM ew_financeiro_interna.exigir(p_empresa_id,t.tipo,false,t.origem_tipo);
 IF p_operacao_id IS NULL OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR p_data IS NULL OR p_data<'1900-01-01'::date OR p_data>current_date OR length(coalesce(p_meio,''))>80 OR length(coalesce(p_observacoes,''))>400 THEN RAISE EXCEPTION 'Valor, data ou informações da baixa inválidos.';END IF;
 SELECT * INTO b FROM ew_financeiro_interna.baixas WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF b.titulo_id<>p_titulo_id OR b.valor_centavos<>p_valor_centavos OR b.data_baixa<>p_data OR b.meio<>coalesce(p_meio,'') OR b.observacoes<>coalesce(p_observacoes,'') OR b.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação de baixa já utilizada ou estornada.';END IF;
  RETURN jsonb_build_object('id',b.id,'repetido',true);
 END IF;
 IF t.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Título cancelado.';END IF;
 IF t.origem_tipo<>'MANUAL' THEN
  d:=ew_financeiro_interna.origem_conferir(p_empresa_id,t.origem_tipo,t.origem_id);
  IF d.valor_centavos<>t.valor_centavos THEN RAISE EXCEPTION 'Valor do documento de origem mudou. Concilie antes de baixar.';END IF;
 END IF;
 SELECT coalesce(sum(valor_centavos),0)::bigint INTO v_pago FROM ew_financeiro_interna.baixas WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id AND estornado_em IS NULL;
 IF p_valor_centavos>t.valor_centavos-v_pago THEN RAISE EXCEPTION 'Baixa supera o saldo do título.';END IF;
 INSERT INTO ew_financeiro_interna.baixas(empresa_id,titulo_id,operacao_id,valor_centavos,data_baixa,meio,observacoes,criado_por)
 VALUES(p_empresa_id,p_titulo_id,p_operacao_id,p_valor_centavos,p_data,coalesce(p_meio,''),coalesce(p_observacoes,''),auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'saldo_centavos',t.valor_centavos-v_pago-p_valor_centavos,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_estornar_baixa(p_empresa_id uuid, p_baixa_id uuid, p_operacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;b ew_financeiro_interna.baixas%ROWTYPE;v_titulo uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 SELECT titulo_id INTO v_titulo FROM ew_financeiro_interna.baixas WHERE empresa_id=p_empresa_id AND id=p_baixa_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Baixa indisponível.';END IF;
 SELECT * INTO STRICT t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=v_titulo FOR UPDATE;
 PERFORM ew_financeiro_interna.exigir(p_empresa_id,t.tipo,true,t.origem_tipo);
 SELECT * INTO STRICT b FROM ew_financeiro_interna.baixas WHERE empresa_id=p_empresa_id AND id=p_baixa_id FOR UPDATE;
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Informe motivo do estorno.';END IF;
 IF b.estornado_em IS NOT NULL THEN
  IF b.estorno_operacao_id=p_operacao_id AND b.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('id',b.id,'repetido',true);END IF;
  RAISE EXCEPTION 'Baixa já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.baixas SET estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo),estorno_operacao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=p_baixa_id;
 RETURN jsonb_build_object('id',b.id,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_cancelar_titulo(p_empresa_id uuid, p_titulo_id uuid, p_operacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível.';END IF;
 PERFORM ew_financeiro_interna.exigir(p_empresa_id,t.tipo,true,t.origem_tipo);
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Informe motivo do cancelamento.';END IF;
 IF t.cancelado_em IS NOT NULL THEN
  IF t.cancelamento_operacao_id=p_operacao_id AND t.cancelamento_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('id',t.id,'repetido',true);END IF;
  RAISE EXCEPTION 'Título já cancelado.';
 END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.baixas WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne as baixas incorretas antes de cancelar o título. Movimentos reais não devem ser apagados.';END IF;
 UPDATE ew_financeiro_interna.titulos SET cancelado_em=now(),cancelado_por=auth.uid(),cancelamento_motivo=btrim(p_motivo),cancelamento_operacao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=p_titulo_id;
 RETURN jsonb_build_object('id',t.id,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_ver_estoque boolean;v_result jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_ver_estoque:=public.ew_pode(p_empresa_id,'compras.consultar_valores');
 WITH tit AS MATERIALIZED (
  SELECT t.*,t.origem_tipo='MANUAL' OR coalesce(d.valido AND d.valor_centavos=t.valor_centavos,false) origem_valida,
   coalesce(b.pago,0)::bigint baixado_centavos,
   t.valor_centavos-coalesce(b.pago,0)::bigint saldo_centavos
  FROM ew_financeiro_interna.titulos t LEFT JOIN ew_financeiro_interna.documentos_origem d ON d.empresa_id=t.empresa_id AND d.origem_tipo=t.origem_tipo AND d.origem_id=t.origem_id
  LEFT JOIN LATERAL (SELECT sum(valor_centavos) pago FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL) b ON true
  WHERE t.empresa_id=p_empresa_id AND (v_ver_estoque OR t.origem_tipo<>'NOTA_ESTOQUE')
 ), docs AS MATERIALIZED (
  SELECT d.* FROM ew_financeiro_interna.documentos_origem d WHERE d.empresa_id=p_empresa_id AND d.valido AND d.valor_centavos>0 AND (v_ver_estoque OR d.origem_tipo<>'NOTA_ESTOQUE')
   AND NOT EXISTS(SELECT 1 FROM tit t WHERE t.origem_tipo=d.origem_tipo AND t.origem_id=d.origem_id AND t.cancelado_em IS NULL)
 ), caixa AS MATERIALIZED (
  SELECT t.tipo,t.centro_custo,b.valor_centavos,b.data_baixa
  FROM tit t JOIN ew_financeiro_interna.baixas b ON b.empresa_id=t.empresa_id AND b.titulo_id=t.id
  WHERE b.estornado_em IS NULL AND b.data_baixa BETWEEN p_inicio AND p_fim
 ), centros AS (
  SELECT centro_custo,coalesce(sum(valor_centavos) FILTER(WHERE tipo='PAGAR'),0) saidas_centavos,coalesce(sum(valor_centavos) FILTER(WHERE tipo='RECEBER'),0) entradas_centavos FROM caixa GROUP BY centro_custo
 ), listados AS (
  SELECT id,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,competencia,vencimento,valor_centavos,baixado_centavos,saldo_centavos,origem_valida,cancelado_em,cancelamento_motivo,
   CASE WHEN cancelado_em IS NOT NULL THEN 'CANCELADO' WHEN NOT origem_valida THEN 'ORIGEM PENDENTE' WHEN saldo_centavos=0 THEN 'LIQUIDADO' WHEN baixado_centavos>0 THEN 'PARCIAL' ELSE 'ABERTO' END situacao,
   (SELECT coalesce(jsonb_agg(jsonb_build_object('id',b.id,'valor_centavos',b.valor_centavos,'data_baixa',b.data_baixa,'meio',b.meio,'observacoes',b.observacoes,'estornado_em',b.estornado_em,'estorno_motivo',b.estorno_motivo) ORDER BY b.data_baixa DESC,b.id),'[]'::jsonb)
    FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id) baixas
  FROM tit t
  ORDER BY (cancelado_em IS NOT NULL), (saldo_centavos=0),vencimento,id LIMIT 500
 )
 SELECT jsonb_build_object(
  'escopo_completo',v_ver_estoque,
  'a_pagar_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='PAGAR'),0),
  'a_receber_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='RECEBER'),0),
  'vencido_pagar_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='PAGAR' AND vencimento<current_date),0),
  'vencido_receber_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='RECEBER' AND vencimento<current_date),0),
  'entradas_centavos',coalesce((SELECT sum(valor_centavos) FROM caixa WHERE tipo='RECEBER'),0),
  'saidas_centavos',coalesce((SELECT sum(valor_centavos) FROM caixa WHERE tipo='PAGAR'),0),
  'origens_pendentes',(SELECT count(*) FROM tit WHERE cancelado_em IS NULL AND NOT origem_valida),
  'documentos_sem_programacao',(SELECT count(*) FROM docs),
  'titulos_total',(SELECT count(*) FROM tit),
  'titulos',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY (l.cancelado_em IS NOT NULL),(l.saldo_centavos=0),l.vencimento,l.id) FROM listados l),'[]'::jsonb),
  'documentos',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.competencia DESC,d.origem_id) FROM (SELECT origem_tipo,origem_id,tipo,descricao,contraparte,numero_documento,categoria,competencia,valor_centavos FROM docs ORDER BY competencia DESC,origem_id LIMIT 500)d),'[]'::jsonb),
  'centros',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome,id) FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),'[]'::jsonb),
  'caixa_centros',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY centro_custo) FROM centros c),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
REVOKE ALL ON ew_financeiro_interna.documentos_origem FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir(uuid,text,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.origem_conferir(uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ew_fin_empresa_criar_titulo(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_fin_empresa_baixar(uuid,uuid,uuid,bigint,date,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_fin_empresa_estornar_baixa(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_fin_empresa_cancelar_titulo(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_fin_empresa_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
-- FONTE ee2ec35973be320b5ea687ca452f47902c446c26 database/test_support/20261128_proposta_homologacao_dre_custos.sql
-- PROPOSTA: dependente da base financeira e fontes reais de custo, somente após revisão e homologação.
CREATE TABLE ew_financeiro_interna.classificacoes_resultado (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,titulo_id uuid NOT NULL,operacao_id uuid NOT NULL,
 versao integer NOT NULL CHECK(versao>0),classe text NOT NULL CHECK(classe IN ('RECEITA_OPERACIONAL','OUTRAS_RECEITAS','DEDUCOES','CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO','FORA_RESULTADO')),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),UNIQUE(empresa_id,operacao_id),UNIQUE(empresa_id,titulo_id,versao)
);
ALTER TABLE ew_financeiro_interna.classificacoes_resultado ENABLE ROW LEVEL SECURITY;
CREATE VIEW ew_financeiro_interna.classificacao_atual AS SELECT DISTINCT ON (empresa_id,titulo_id) * FROM ew_financeiro_interna.classificacoes_resultado ORDER BY empresa_id,titulo_id,versao DESC;
CREATE VIEW ew_financeiro_interna.consumo_comprovado AS
 SELECT m.empresa_id,m.id movimento_id,m.obra_id,
 CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND l.cancelado_em IS NULL THEN e.id END esquadria_id,
 CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL THEN nullif(btrim(l.fabrica),'')
 WHEN m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL THEN nullif(btrim(b.fabrica),'') END fabrica,
 m.criado_em,(m.criado_em AT TIME ZONE 'America/Recife')::date data_consumo, c.quantidade,a.cents custo_centavos
 FROM public.ew_estoque_obras_movimentos m
 JOIN ew_compras_interna.custo_consumos_integrados c ON c.empresa_id=m.empresa_id AND c.movimento_id=m.id AND c.estornado_em IS NULL AND c.quantidade=-m.quantidade_delta
 LEFT JOIN public.liberacoes_corte l ON l.id=m.liberacao_id
 LEFT JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=m.empresa_id AND e.obra_id=m.obra_id
 LEFT JOIN public.ew_liberacoes_lotes b ON b.id=m.lote_id AND b.empresa_id=m.empresa_id AND b.obra_id=m.obra_id
 JOIN LATERAL (
 SELECT sum(ev.quantidade) qtd,sum(ev.custo_centavos)::bigint cents,
 bool_and(ev.destino_tipo='PRODUCAO' AND ev.destino_id=m.obra_id AND ev.destino_galpao=m.local_estoque AND EXISTS(
 SELECT 1 FROM ew_compras_interna.custo_lotes lo JOIN ew_compras_interna.lotes_aquisicao_evidencias v
 ON v.empresa_id=lo.empresa_id AND v.fonte=lo.fonte AND v.item_fiscal_id=lo.item_fiscal_id AND v.movimento_id=lo.movimento_id AND v.quantidade=lo.quantidade AND v.custo_centavos=lo.custo_centavos AND v.categoria=lo.categoria
 WHERE lo.empresa_id=ev.empresa_id AND lo.lote_id=ev.lote_id AND lo.cancelado_em IS NULL)) valido
 FROM ew_compras_interna.custo_eventos ev WHERE ev.empresa_id=m.empresa_id AND ev.operacao_id=c.operacao_custo AND ev.estornado_em IS NULL
 ) a ON a.qtd=c.quantidade AND a.valido AND a.cents>=0
 WHERE m.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND m.quantidade_delta<0
 AND ((m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL) OR (m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos x WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0
 AND (x.estorno_de_id=m.id OR EXISTS(SELECT 1 FROM public.ew_estornos_parcelas ep WHERE ep.empresa_id=m.empresa_id AND ep.movimento_original_id=m.id AND ep.movimento_estorno_id=x.id AND ep.quantidade=abs(x.quantidade_delta))));
CREATE TABLE ew_financeiro_interna.reconhecimento_material(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,movimento_id uuid NOT NULL,faturamento_id uuid NOT NULL,operacao_id uuid NOT NULL,
 obra_id uuid NOT NULL,esquadria_id uuid,fabrica text,competencia date NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_motivo text,estorno_operacao_id uuid,
 UNIQUE(empresa_id,operacao_id),UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_motivo IS NULL AND estorno_operacao_id IS NULL) OR (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_motivo IS NOT NULL AND length(btrim(estorno_motivo)) BETWEEN 5 AND 400 AND estorno_operacao_id IS NOT NULL))
);
CREATE INDEX ew_fin_reconhecimento_mov ON ew_financeiro_interna.reconhecimento_material(empresa_id,movimento_id) WHERE estornado_em IS NULL;
CREATE INDEX ew_fin_reconhecimento_data ON ew_financeiro_interna.reconhecimento_material(empresa_id,competencia);
ALTER TABLE ew_financeiro_interna.reconhecimento_material ENABLE ROW LEVEL SECURITY;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_resultado(p_empresa uuid, p_gravar boolean DEFAULT false, p_estornar boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa);
 IF NOT public.ew_pode(p_empresa,'estoque.consultar') OR NOT public.ew_pode(p_empresa,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso aos custos de resultado.';END IF;
 IF p_gravar AND NOT (public.ew_pode(p_empresa,'financeiro.despesas') AND public.ew_pode(p_empresa,'financeiro.faturar')) THEN RAISE EXCEPTION 'Sem permissão para classificar resultado.';END IF;
 IF p_estornar AND NOT public.ew_pode(p_empresa,'financeiro.cancelar_despesas') THEN RAISE EXCEPTION 'Sem permissão para estornar reconhecimento.';END IF;
END $function$;
CREATE OR REPLACE FUNCTION public.ew_dre_classificar_titulo(p_empresa_id uuid, p_titulo_id uuid, p_operacao_id uuid, p_versao integer, p_classe text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;v_old ew_financeiro_interna.classificacoes_resultado%ROWTYPE;v_versao int;v_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.origem_tipo<>'MANUAL' THEN RAISE EXCEPTION 'Somente títulos manuais ativos podem ser classificados.';END IF;
 IF p_operacao_id IS NULL OR p_versao IS NULL OR p_classe IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Classificação ou justificativa inválida.';END IF;
 IF (t.tipo='RECEBER' AND p_classe NOT IN ('RECEITA_OPERACIONAL','OUTRAS_RECEITAS','FORA_RESULTADO')) OR
 (t.tipo='PAGAR' AND p_classe NOT IN ('DEDUCOES','CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO','FORA_RESULTADO')) THEN RAISE EXCEPTION 'Classe incompatível com o tipo do título.';END IF;
 SELECT * INTO v_old FROM ew_financeiro_interna.classificacoes_resultado WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
 IF v_old.titulo_id<>p_titulo_id OR v_old.versao<>p_versao+1 OR v_old.classe<>p_classe OR v_old.motivo<>btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
 RETURN jsonb_build_object('id',v_old.id,'repetido',true);END IF;
 SELECT coalesce(max(versao),0) INTO v_versao FROM ew_financeiro_interna.classificacoes_resultado WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id;
 IF v_versao<>p_versao THEN RAISE EXCEPTION 'Classificação foi alterada. Atualize a consulta.';END IF;
 IF v_versao>0 AND NOT public.ew_pode(p_empresa_id,CASE WHEN t.tipo='PAGAR' THEN 'financeiro.cancelar_despesas' ELSE 'financeiro.cancelar_faturamento' END) THEN RAISE EXCEPTION 'Sem permissão para revisar classificação.';END IF;
 INSERT INTO ew_financeiro_interna.classificacoes_resultado(empresa_id,titulo_id,operacao_id,versao,classe,motivo,criado_por)
 VALUES(p_empresa_id,p_titulo_id,p_operacao_id,v_versao+1,p_classe,btrim(p_motivo),auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'versao',v_versao+1,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_dre_reconhecer_material(p_empresa_id uuid, p_movimento_id uuid, p_faturamento_id uuid, p_operacao_id uuid, p_valor_centavos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c ew_financeiro_interna.consumo_comprovado%ROWTYPE;f public.ew_obra_faturamentos%ROWTYPE;v_old ew_financeiro_interna.reconhecimento_material%ROWTYPE;v_usado bigint;v_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF p_operacao_id IS NULL OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Valor ou justificativa inválidos.';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||'|dre-consumo|'||p_movimento_id::text,0));
 SELECT * INTO v_old FROM ew_financeiro_interna.reconhecimento_material WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN IF v_old.movimento_id<>p_movimento_id OR v_old.faturamento_id<>p_faturamento_id OR v_old.valor_centavos<>p_valor_centavos OR v_old.motivo<>btrim(p_motivo) OR v_old.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada ou estornada.';END IF;
 RETURN jsonb_build_object('id',v_old.id,'repetido',true);END IF;
 PERFORM 1 FROM ew_compras_interna.custo_consumos_integrados WHERE empresa_id=p_empresa_id AND movimento_id=p_movimento_id FOR SHARE;
 SELECT * INTO c FROM ew_financeiro_interna.consumo_comprovado WHERE empresa_id=p_empresa_id AND movimento_id=p_movimento_id;
 IF NOT FOUND OR c.custo_centavos<=0 THEN RAISE EXCEPTION 'Consumo sem custo fiscal comprovado.';END IF;
 SELECT * INTO f FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND id=p_faturamento_id FOR SHARE;
 IF NOT FOUND OR f.obra_id<>c.obra_id OR f.categoria<>'fabricacao' OR f.status<>'emitido' OR f.cancelado_em IS NOT NULL OR f.data_faturamento<c.data_consumo OR f.criado_em<c.criado_em THEN RAISE EXCEPTION 'Faturamento incompatível com o consumo.';END IF;
 IF c.esquadria_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens i WHERE i.empresa_id=p_empresa_id AND i.faturamento_id=f.id AND i.esquadria_id=c.esquadria_id) THEN RAISE EXCEPTION 'Faturamento não contém a esquadria do consumo.';END IF;
 SELECT coalesce(sum(valor_centavos),0)::bigint INTO v_usado FROM ew_financeiro_interna.reconhecimento_material WHERE empresa_id=p_empresa_id AND movimento_id=p_movimento_id AND estornado_em IS NULL;
 IF v_usado+p_valor_centavos>c.custo_centavos THEN RAISE EXCEPTION 'Reconhecimento supera custo comprovado disponível.';END IF;
 INSERT INTO ew_financeiro_interna.reconhecimento_material(empresa_id,movimento_id,faturamento_id,operacao_id,obra_id,esquadria_id,fabrica,competencia,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,p_movimento_id,p_faturamento_id,p_operacao_id,c.obra_id,c.esquadria_id,c.fabrica,f.data_faturamento,p_valor_centavos,btrim(p_motivo),auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_dre_estornar_material(p_empresa_id uuid, p_id uuid, p_operacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r ew_financeiro_interna.reconhecimento_material%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,true);
 SELECT * INTO r FROM ew_financeiro_interna.reconhecimento_material WHERE empresa_id=p_empresa_id AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Reconhecimento indisponível.';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||'|dre-consumo|'||r.movimento_id::text,0));
 SELECT * INTO STRICT r FROM ew_financeiro_interna.reconhecimento_material WHERE empresa_id=p_empresa_id AND id=p_id FOR UPDATE;
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Informe motivo válido.';END IF;
 IF r.estornado_em IS NOT NULL THEN IF r.estorno_operacao_id=p_operacao_id AND r.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('id',r.id,'repetido',true);END IF;RAISE EXCEPTION 'Reconhecimento já estornado.';END IF;
 UPDATE ew_financeiro_interna.reconhecimento_material SET estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo),estorno_operacao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=p_id;
 RETURN jsonb_build_object('id',r.id,'repetido',false);
END $function$;
CREATE OR REPLACE FUNCTION public.ew_dre_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 WITH manuais AS MATERIALIZED (
 SELECT t.id,t.tipo,t.descricao,t.categoria,t.centro_custo,t.competencia,t.valor_centavos,coalesce(c.versao,0) versao,c.classe,c.motivo
 FROM ew_financeiro_interna.titulos t LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim
 ), faturas AS MATERIALIZED (
 SELECT f.id,f.obra_id,f.categoria,f.data_faturamento,f.numero_documento,f.criado_em,round(f.valor_total*100)::bigint valor_centavos,o.nome obra
 FROM public.ew_obra_faturamentos f JOIN public.obras o ON o.empresa_id=f.empresa_id AND o.id=f.obra_id
 WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), reconhecidos AS MATERIALIZED (
 SELECT r.*,c.custo_centavos,
  (f.id IS NOT NULL AND f.categoria='fabricacao' AND f.obra_id=r.obra_id AND f.data_faturamento=r.competencia AND c.movimento_id IS NOT NULL AND c.obra_id=r.obra_id
   AND c.esquadria_id IS NOT DISTINCT FROM r.esquadria_id AND c.fabrica IS NOT DISTINCT FROM r.fabrica AND c.criado_em<=f.criado_em AND c.data_consumo<=f.data_faturamento
   AND (c.esquadria_id IS NULL OR EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens i WHERE i.empresa_id=p_empresa_id AND i.faturamento_id=f.id AND i.esquadria_id=c.esquadria_id))
   AND c.custo_centavos>=(SELECT coalesce(sum(z.valor_centavos),0) FROM ew_financeiro_interna.reconhecimento_material z WHERE z.empresa_id=r.empresa_id AND z.movimento_id=r.movimento_id AND z.estornado_em IS NULL)) valido
 FROM ew_financeiro_interna.reconhecimento_material r LEFT JOIN faturas f ON f.id=r.faturamento_id
 LEFT JOIN ew_financeiro_interna.consumo_comprovado c ON c.empresa_id=r.empresa_id AND c.movimento_id=r.movimento_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), classes AS (
 SELECT classe,sum(valor_centavos)::bigint valor_centavos FROM manuais WHERE classe IS NOT NULL GROUP BY classe
 ), disponiveis AS (
 SELECT c.movimento_id,c.obra_id,c.esquadria_id,c.fabrica,c.data_consumo,c.custo_centavos,c.custo_centavos-coalesce(x.usado,0)::bigint saldo_centavos,o.nome obra,e.codigo,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'numero',f.numero_documento,'data',f.data_faturamento) ORDER BY f.data_faturamento,f.id),'[]'::jsonb) FROM faturas f
 WHERE f.categoria='fabricacao' AND f.obra_id=c.obra_id AND f.data_faturamento>=c.data_consumo AND f.criado_em>=c.criado_em AND (c.esquadria_id IS NULL OR EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens i WHERE i.empresa_id=p_empresa_id AND i.faturamento_id=f.id AND i.esquadria_id=c.esquadria_id))) faturas
 FROM ew_financeiro_interna.consumo_comprovado c JOIN public.obras o ON o.empresa_id=c.empresa_id AND o.id=c.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=c.empresa_id AND e.id=c.esquadria_id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.reconhecimento_material r WHERE r.empresa_id=c.empresa_id AND r.movimento_id=c.movimento_id AND r.estornado_em IS NULL)x ON true
 WHERE c.empresa_id=p_empresa_id AND c.custo_centavos>coalesce(x.usado,0) AND c.data_consumo<=p_fim
 ), material_disponivel AS (SELECT * FROM disponiveis WHERE jsonb_array_length(faturas)>0)
 SELECT jsonb_build_object(
 'fabricacao_centavos',coalesce((SELECT sum(valor_centavos) FROM faturas WHERE categoria='fabricacao'),0),
 'instalacao_centavos',coalesce((SELECT sum(valor_centavos) FROM faturas WHERE categoria='instalacao'),0),
 'material_reconhecido_centavos',coalesce((SELECT sum(valor_centavos) FROM reconhecidos WHERE valido),0),
 'reconhecimentos_pendentes',(SELECT count(*) FROM reconhecidos WHERE NOT coalesce(valido,false)),
 'manuais_pendentes',(SELECT count(*) FROM manuais WHERE classe IS NULL),
 'manuais_total',(SELECT count(*) FROM manuais),
 'materiais_disponiveis_total',(SELECT count(*) FROM material_disponivel),
 'classes',coalesce((SELECT jsonb_object_agg(classe,valor_centavos) FROM classes),'{}'::jsonb),
 'manuais',coalesce((SELECT jsonb_agg(to_jsonb(m) ORDER BY competencia,id) FROM (SELECT * FROM manuais ORDER BY competencia,id LIMIT 500)m),'[]'::jsonb),
 'materiais',coalesce((SELECT jsonb_agg(to_jsonb(m) ORDER BY data_consumo,movimento_id) FROM (SELECT * FROM material_disponivel ORDER BY data_consumo,movimento_id LIMIT 500)m),'[]'::jsonb),
 'reconhecimentos',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'obra_id',r.obra_id,'fabrica',r.fabrica,'competencia',r.competencia,'valor_centavos',r.valor_centavos,'motivo',r.motivo,'valido',coalesce(r.valido,false),'faturamento_id',r.faturamento_id,'movimento_id',r.movimento_id) ORDER BY r.competencia,r.id) FROM reconhecidos r),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END $function$;
REVOKE ALL ON ew_financeiro_interna.classificacoes_resultado,ew_financeiro_interna.classificacao_atual,ew_financeiro_interna.consumo_comprovado,ew_financeiro_interna.reconhecimento_material FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_resultado(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ew_dre_classificar_titulo(uuid,uuid,uuid,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_dre_reconhecer_material(uuid,uuid,uuid,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_dre_estornar_material(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
REVOKE ALL ON FUNCTION public.ew_dre_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
-- FONTE ee2ec35973be320b5ea687ca452f47902c446c26 database/test_support/20261128_proposta_homologacao_rateio_rentabilidade_fechamento.sql
-- PROPOSTA: dependências privadas e funções vigentes, não aplicar automaticamente.
-- Requer base, origens, DRE, faturamento/expedição compatíveis e revisão dos triggers de estoque.
CREATE TABLE ew_compras_interna.pesos_consumo(
 movimento_id uuid PRIMARY KEY,empresa_id uuid NOT NULL,variacao_id uuid,
 tipo text NOT NULL CHECK(tipo IN ('PERFIL','ACESSORIO','INDEFINIDO')),
 unidade text,comprimento_mm integer,quantidade_original numeric NOT NULL CHECK(quantidade_original>0),
 peso_kg_m numeric,peso_unitario_kg numeric CHECK(peso_unitario_kg>0),
 base text NOT NULL CHECK(base IN ('KG_REGISTRADO','CADASTRO_CONGELADO','SEM_BASE','NAO_APLICAVEL')),
 registrado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE ew_compras_interna.pesos_consumo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_compras_interna.pesos_consumo FROM PUBLIC,anon,authenticated;

CREATE TABLE ew_financeiro_interna.rateios_industriais(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,titulo_id uuid NOT NULL,classe_versao int NOT NULL CHECK(classe_versao>0),
 classe text NOT NULL CHECK(classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')),
 liberacao_id uuid NOT NULL,obra_id uuid NOT NULL,esquadria_id uuid NOT NULL,fabrica text NOT NULL,competencia date NOT NULL,
 operacao_id uuid NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_motivo text,estorno_operacao_id uuid,
 FOREIGN KEY(empresa_id,titulo_id,classe_versao) REFERENCES ew_financeiro_interna.classificacoes_resultado(empresa_id,titulo_id,versao),
 UNIQUE(empresa_id,operacao_id),UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_motivo IS NULL AND estorno_operacao_id IS NULL) OR (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_motivo IS NOT NULL AND length(btrim(estorno_motivo)) BETWEEN 5 AND 400 AND estorno_operacao_id IS NOT NULL))
);
ALTER TABLE ew_financeiro_interna.rateios_industriais ENABLE ROW LEVEL SECURITY;
CREATE INDEX ew_rateio_titulo ON ew_financeiro_interna.rateios_industriais(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX ew_rateio_data ON ew_financeiro_interna.rateios_industriais(empresa_id,competencia);

CREATE TABLE ew_financeiro_interna.rateios_lotes(
 empresa_id uuid NOT NULL,operacao_id uuid NOT NULL,titulo_id uuid NOT NULL,
 entrada jsonb NOT NULL,resultado jsonb NOT NULL,criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,operacao_id)
);
ALTER TABLE ew_financeiro_interna.rateios_lotes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.rateios_lotes FROM PUBLIC,anon,authenticated;

CREATE TABLE ew_financeiro_interna.apropriacoes_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,titulo_id uuid NOT NULL,obra_id uuid NOT NULL,classe_versao integer NOT NULL,classe text NOT NULL,
 destino text NOT NULL CHECK(destino IN ('INSTALACAO','DESPESA_OBRA')),competencia date NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_id uuid,estorno_motivo text,
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,estorno_id)
);
CREATE INDEX apropriacoes_obra_titulo ON ew_financeiro_interna.apropriacoes_obra(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX apropriacoes_obra_comp ON ew_financeiro_interna.apropriacoes_obra(empresa_id,competencia,obra_id) WHERE estornado_em IS NULL;
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.apropriacoes_obra FROM PUBLIC,anon,authenticated;
-- Exclusividade por título entre fabricação e outros destinos. O mesmo bloqueio de linha
-- protege rateios individuais, em lote e apropriações, inclusive simultâneos.

CREATE TABLE ew_financeiro_interna.fechamentos_dre(
 empresa_id uuid NOT NULL,id uuid NOT NULL,mes date NOT NULL CHECK(extract(day from mes)=1),versao integer NOT NULL CHECK(versao>0),
 dados jsonb NOT NULL,motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,mes,versao));
ALTER TABLE ew_financeiro_interna.fechamentos_dre ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.fechamentos_dre FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION ew_compras_interna.capturar_peso_consumo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_tipo text;v_linear numeric;v_peso numeric;v_base text:='SEM_BASE';
BEGIN
 SELECT v.tipo,p.peso_kg_m INTO v_tipo,v_linear FROM public.ew_materiais_variacoes v
 LEFT JOIN public.ew_perfis p ON p.empresa_id=v.empresa_id AND p.id=v.perfil_id
 WHERE v.empresa_id=NEW.empresa_id AND v.id=NEW.variacao_id;
 IF v_tipo='perfil' THEN
  IF NEW.unidade='KG' THEN v_peso:=1;v_base:='KG_REGISTRADO';
  ELSIF v_linear>0 AND v_linear<='1000000' AND NEW.unidade='BARRA' AND NEW.comprimento_mm>0 THEN v_peso:=v_linear*NEW.comprimento_mm/1000;v_base:='CADASTRO_CONGELADO';
  ELSIF v_linear>0 AND v_linear<='1000000' AND NEW.unidade IN ('M','MT') THEN v_peso:=v_linear;v_base:='CADASTRO_CONGELADO';END IF;
 ELSIF v_tipo='acessorio' THEN v_base:='NAO_APLICAVEL';END IF;
 INSERT INTO ew_compras_interna.pesos_consumo(movimento_id,empresa_id,variacao_id,tipo,unidade,comprimento_mm,quantidade_original,peso_kg_m,peso_unitario_kg,base)
 VALUES(NEW.id,NEW.empresa_id,NEW.variacao_id,CASE v_tipo WHEN 'perfil' THEN 'PERFIL' WHEN 'acessorio' THEN 'ACESSORIO' ELSE 'INDEFINIDO' END,NEW.unidade,NEW.comprimento_mm,-NEW.quantidade_delta,v_linear,v_peso,v_base);
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_compras_interna.capturar_peso_consumo() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_compras_interna.peso_liberacao(p_empresa uuid, p_liberacao uuid, p_ate date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH movimentos AS (
 SELECT m.id,m.quantidade_delta,s.peso_unitario_kg,s.tipo,s.base,
 (s.movimento_id IS NOT NULL AND s.variacao_id IS NOT DISTINCT FROM m.variacao_id AND s.unidade IS NOT DISTINCT FROM m.unidade AND s.comprimento_mm IS NOT DISTINCT FROM m.comprimento_mm AND s.quantidade_original=-m.quantidade_delta) consistente,
 -m.quantidade_delta-coalesce(z.qtd,0) liquido
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN ew_compras_interna.pesos_consumo s ON s.empresa_id=m.empresa_id AND s.movimento_id=m.id
 LEFT JOIN LATERAL(
 SELECT sum(coalesce(ep.qtd,x.quantidade_delta)) qtd FROM public.ew_estoque_obras_movimentos x
 LEFT JOIN LATERAL(SELECT sum(p.quantidade) qtd FROM public.ew_estornos_parcelas p WHERE p.empresa_id=m.empresa_id AND p.movimento_original_id=m.id AND p.movimento_estorno_id=x.id) ep ON true
 WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0 AND (x.estorno_de_id=m.id OR ep.qtd IS NOT NULL)
 ) z ON true
 WHERE m.empresa_id=p_empresa AND m.liberacao_id=p_liberacao AND m.lote_id IS NULL AND m.origem='PLANO_CORTE' AND m.quantidade_delta<0 AND (m.criado_em AT TIME ZONE 'America/Recife')::date<=p_ate
 )
 SELECT CASE WHEN count(*) FILTER(WHERE liquido<>0 AND (NOT consistente OR liquido<0 OR tipo='INDEFINIDO' OR (tipo='PERFIL' AND (peso_unitario_kg IS NULL OR base NOT IN ('KG_REGISTRADO','CADASTRO_CONGELADO')))))=0
 THEN nullif(round(sum(liquido*peso_unitario_kg) FILTER(WHERE tipo='PERFIL' AND liquido>0),6),0) ELSE NULL END
 FROM movimentos
$function$;
REVOKE ALL ON FUNCTION ew_compras_interna.peso_liberacao(uuid,uuid,date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_resultados_gerenciais(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.consultar') OR NOT public.ew_pode(p_empresa_id,'relatorios.financeiros') OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') OR NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'Sem permissão para resultados gerenciais.';END IF;
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 WITH docs AS MATERIALIZED (
 SELECT f.* ,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
), linhas AS MATERIALIZED (
 SELECT d.id doc_id,d.obra_id,d.categoria,d.data_faturamento,d.criado_em,i.esquadria_id,round(i.valor_total*100)::bigint cents,
  e.id item_ok,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM docs d JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=d.empresa_id AND i.faturamento_id=d.id
 LEFT JOIN public.esquadrias e ON e.empresa_id=d.empresa_id AND e.obra_id=d.obra_id AND e.id=i.esquadria_id
), docs_ok AS (
 SELECT d.id FROM docs d JOIN linhas l ON l.doc_id=d.id GROUP BY d.id,d.cents
 HAVING sum(l.cents)=d.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
), atrib AS (
 SELECT l.obra_id,l.esquadria_id,l.cents,l.area,
  CASE WHEN a.n>0 AND a.n=a.n_nome AND a.n=a.n_area AND a.n_fabricas=1 AND a.area>=h.area AND h.area>0 THEN a.fabrica ELSE NULL END fabrica
 FROM linhas l JOIN docs_ok k ON k.id=l.doc_id
 LEFT JOIN LATERAL (
  SELECT count(*) n,count(nullif(btrim(ri.fabrica),'')) n_nome,count(DISTINCT nullif(btrim(ri.fabrica),'')) n_fabricas,count(*) FILTER(WHERE ri.area_m2>0) n_area,
   min(nullif(btrim(ri.fabrica),'')) fabrica,coalesce(sum(ri.area_m2),0) area
  FROM public.romaneios r JOIN public.romaneios_itens ri ON ri.romaneio_id=r.id AND ri.natureza='esquadria'
  WHERE r.empresa_id=p_empresa_id AND r.obra_id=l.obra_id AND r.status='emitido' AND r.cancelado_em IS NULL
   AND r.data_saida<=l.data_faturamento AND r.criado_em<=l.criado_em AND ri.esquadria_id=l.esquadria_id
 ) a ON true
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000)),0) area
  FROM public.ew_obra_faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=f.empresa_id AND i.faturamento_id=f.id
  JOIN public.esquadrias e ON e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
  WHERE f.empresa_id=p_empresa_id AND f.obra_id=l.obra_id AND f.categoria=l.categoria AND f.status='emitido' AND f.cancelado_em IS NULL
   AND (f.criado_em,f.id)<=(l.criado_em,l.doc_id) AND i.esquadria_id=l.esquadria_id
 ) h ON true
 WHERE l.categoria='fabricacao'
), receita AS (
 SELECT obra_id,fabrica,sum(cents)::bigint valor_centavos,count(*) linhas FROM atrib GROUP BY obra_id,fabrica
 UNION ALL SELECT d.obra_id,NULL,sum(d.cents)::bigint,count(*) FROM docs d WHERE d.categoria='fabricacao' AND NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=d.id) GROUP BY d.obra_id
), exped AS (
 SELECT r.obra_id,nullif(btrim(i.fabrica),'') fabrica,sum(i.area_m2) FILTER(WHERE i.area_m2>0) area_m2,count(*) FILTER(WHERE i.area_m2 IS NULL OR i.area_m2<=0) pendencias
 FROM public.romaneios r JOIN public.romaneios_itens i ON i.romaneio_id=r.id AND i.natureza='esquadria'
 WHERE r.empresa_id=p_empresa_id AND r.status='emitido' AND r.cancelado_em IS NULL AND r.data_saida BETWEEN p_inicio AND p_fim
 GROUP BY r.obra_id,nullif(btrim(i.fabrica),'')
), movimentos AS MATERIALIZED (
 SELECT m.*, -m.quantidade_delta-coalesce(z.qtd,0) qtd_liquida,
  CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL THEN e.id ELSE NULL END esquadria_id,
  CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL THEN nullif(btrim(l.fabrica),'')
       WHEN m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL THEN nullif(btrim(b.fabrica),'') ELSE NULL END fabrica
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN public.liberacoes_corte l ON l.id=m.liberacao_id
 LEFT JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=m.empresa_id AND e.obra_id=m.obra_id
 LEFT JOIN public.ew_liberacoes_lotes b ON b.id=m.lote_id AND b.empresa_id=m.empresa_id AND b.obra_id=m.obra_id
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(x.quantidade_delta),0) qtd FROM public.ew_estoque_obras_movimentos x
  WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0
   AND (x.estorno_de_id=m.id OR EXISTS(SELECT 1 FROM public.ew_estornos_parcelas ep WHERE ep.empresa_id=m.empresa_id AND ep.movimento_original_id=m.id AND ep.movimento_estorno_id=x.id AND ep.quantidade=abs(x.quantidade_delta)))
 ) z ON true
 WHERE m.empresa_id=p_empresa_id AND m.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND m.quantidade_delta<0
 AND (m.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN p_inicio AND p_fim
), consumos AS MATERIALIZED (
 SELECT m.obra_id,m.esquadria_id,m.fabrica,m.id,
  CASE WHEN m.qtd_liquida>0 AND m.qtd_liquida=-m.quantidade_delta AND c.quantidade=m.qtd_liquida AND c.estornado_em IS NULL AND a.qtd=c.quantidade AND a.valido THEN a.cents ELSE NULL END valor_centavos
 FROM movimentos m LEFT JOIN ew_compras_interna.custo_consumos_integrados c ON c.empresa_id=m.empresa_id AND c.movimento_id=m.id
 LEFT JOIN LATERAL (
  SELECT sum(ev.quantidade) qtd,sum(ev.custo_centavos)::bigint cents,
   bool_and(ev.destino_tipo='PRODUCAO' AND ev.destino_id=m.obra_id AND ev.destino_galpao=m.local_estoque AND EXISTS(
    SELECT 1 FROM ew_compras_interna.custo_lotes lo JOIN ew_compras_interna.lotes_aquisicao_evidencias v ON v.empresa_id=lo.empresa_id AND v.fonte=lo.fonte AND v.item_fiscal_id=lo.item_fiscal_id AND v.movimento_id=lo.movimento_id AND v.quantidade=lo.quantidade AND v.custo_centavos=lo.custo_centavos AND v.categoria=lo.categoria
    WHERE lo.empresa_id=ev.empresa_id AND lo.lote_id=ev.lote_id AND lo.cancelado_em IS NULL)) valido
  FROM ew_compras_interna.custo_eventos ev WHERE ev.empresa_id=m.empresa_id AND ev.operacao_id=c.operacao_custo AND ev.estornado_em IS NULL
 ) a ON true
 WHERE m.qtd_liquida<>0
), custos AS (
 SELECT obra_id,fabrica,coalesce(sum(valor_centavos),0)::bigint custo_centavos,count(*) FILTER(WHERE valor_centavos IS NULL) pendencias,count(*) n
 FROM consumos GROUP BY obra_id,fabrica
), por_fabrica AS (
 SELECT fabrica, sum(receita)::bigint faturamento_centavos,sum(area) area_expedida_m2,sum(custo)::bigint material_centavos,sum(pend)::bigint consumos_pendentes,sum(n)::bigint consumos,sum(area_pend)::bigint areas_pendentes
 FROM (SELECT fabrica,valor_centavos receita,0::numeric area,0::bigint custo,0::bigint pend,0::bigint n,0::bigint area_pend FROM receita
 UNION ALL SELECT fabrica,0,coalesce(area_m2,0),0,0,0,pendencias FROM exped
 UNION ALL SELECT fabrica,0,0,custo_centavos,pendencias,n,0 FROM custos) x GROUP BY fabrica
), por_obra AS (
 SELECT x.obra_id,o.nome,o.codigo,sum(receita)::bigint faturamento_centavos,sum(custo)::bigint material_centavos,sum(pend)::bigint consumos_pendentes,sum(n)::bigint consumos
 FROM (SELECT obra_id,cents receita,0::bigint custo,0::bigint pend,0::bigint n FROM docs
 UNION ALL SELECT obra_id,0,custo_centavos,pendencias,n FROM custos) x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
), por_item AS (
 SELECT c.obra_id,c.esquadria_id,o.nome obra,e.codigo,coalesce(sum(c.valor_centavos),0)::bigint material_centavos,count(*) FILTER(WHERE c.valor_centavos IS NULL) pendencias,count(*) n
 FROM consumos c JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=c.obra_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=c.obra_id AND e.id=c.esquadria_id
 GROUP BY c.obra_id,c.esquadria_id,o.nome,e.codigo
), manuais AS (
 SELECT tipo,categoria,centro_custo,sum(valor_centavos)::bigint valor_centavos FROM ew_financeiro_interna.titulos
 WHERE empresa_id=p_empresa_id AND origem_tipo='MANUAL' AND cancelado_em IS NULL AND competencia BETWEEN p_inicio AND p_fim
 GROUP BY tipo,categoria,centro_custo
)
SELECT jsonb_build_object(
 'fabricacao_centavos',coalesce((SELECT sum(cents) FROM docs WHERE categoria='fabricacao'),0),
 'instalacao_centavos',coalesce((SELECT sum(cents) FROM docs WHERE categoria='instalacao'),0),
 'material_centavos',coalesce((SELECT sum(valor_centavos) FROM consumos),0),
 'consumos_pendentes',(SELECT count(*) FROM consumos WHERE valor_centavos IS NULL),
 'consumos',(SELECT count(*) FROM consumos),
 'material_sem_item_centavos',coalesce((SELECT sum(valor_centavos) FROM consumos WHERE esquadria_id IS NULL),0),
 'manuais_pagar_centavos',coalesce((SELECT sum(valor_centavos) FROM manuais WHERE tipo='PAGAR'),0),
 'manuais_receber_centavos',coalesce((SELECT sum(valor_centavos) FROM manuais WHERE tipo='RECEBER'),0),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY f.fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.nome,o.obra_id) FROM por_obra o),'[]'::jsonb),
 'itens_total',(SELECT count(*) FROM por_item),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.obra,i.codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb),
 'manuais',coalesce((SELECT jsonb_agg(to_jsonb(m) ORDER BY m.tipo,m.categoria,m.centro_custo) FROM manuais m),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END;$function$;
REVOKE ALL ON FUNCTION public.ew_resultados_gerenciais(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_criar(p_empresa_id uuid, p_titulo_id uuid, p_liberacao_id uuid, p_versao integer, p_operacao_id uuid, p_valor_centavos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;r ew_financeiro_interna.rateios_industriais%ROWTYPE;l public.liberacoes_corte%ROWTYPE;e public.esquadrias%ROWTYPE;v_usado bigint;v_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF p_operacao_id IS NULL OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR p_versao IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Valor ou justificativa inválidos.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.origem_tipo<>'MANUAL' OR t.tipo<>'PAGAR' THEN RAISE EXCEPTION 'Título industrial ativo indisponível.';END IF;
 SELECT * INTO r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
 IF r.titulo_id<>p_titulo_id OR r.liberacao_id<>p_liberacao_id OR r.classe_versao<>p_versao OR r.valor_centavos<>p_valor_centavos OR r.motivo<>btrim(p_motivo) OR r.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada ou estornada.';END IF;
 RETURN jsonb_build_object('id',r.id,'repetido',true);END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id;
 IF NOT FOUND OR c.versao<>p_versao OR c.classe NOT IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS') THEN RAISE EXCEPTION 'Classificação industrial alterada ou indisponível.';END IF;
 SELECT lc.* INTO l FROM public.liberacoes_corte lc JOIN public.esquadrias es ON es.id=lc.esquadria_id AND es.empresa_id=p_empresa_id
 WHERE lc.id=p_liberacao_id FOR SHARE OF lc;
 IF NOT FOUND OR l.cancelado_em IS NOT NULL OR l.tipo_componente<>'completo' OR l.quantidade<=0 OR nullif(btrim(l.fabrica),'') IS NULL OR l.data_liberacao> (date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date THEN RAISE EXCEPTION 'Liberação completa, ativa e compatível com a competência é obrigatória.';END IF;
 SELECT * INTO e FROM public.esquadrias WHERE empresa_id=p_empresa_id AND id=l.esquadria_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Esquadria indisponível.';END IF;
 IF t.galpao_id IS NOT NULL AND btrim(t.centro_custo)<>btrim(l.fabrica) THEN RAISE EXCEPTION 'A fábrica não corresponde ao centro de custo do título.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais a WHERE a.empresa_id=p_empresa_id AND a.titulo_id=t.id AND a.estornado_em IS NULL AND a.classe_versao<>c.versao) THEN RAISE EXCEPTION 'Revise e estorne rateios da classificação anterior.';END IF;
 SELECT coalesce(sum(valor_centavos),0)::bigint INTO v_usado FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF v_usado+p_valor_centavos>t.valor_centavos THEN RAISE EXCEPTION 'Rateio supera o saldo do custo industrial.';END IF;
 INSERT INTO ew_financeiro_interna.rateios_industriais(empresa_id,titulo_id,classe_versao,classe,liberacao_id,obra_id,esquadria_id,fabrica,competencia,operacao_id,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,t.id,c.versao,c.classe,l.id,e.obra_id,e.id,btrim(l.fabrica),t.competencia,p_operacao_id,p_valor_centavos,btrim(p_motivo),auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'saldo_centavos',t.valor_centavos-v_usado-p_valor_centavos,'repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_criar(uuid,uuid,uuid,integer,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_estornar(p_empresa_id uuid, p_id uuid, p_operacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r ew_financeiro_interna.rateios_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,true);
 SELECT * INTO r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Rateio indisponível.';END IF;
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=r.titulo_id FOR UPDATE;
 SELECT * INTO STRICT r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND id=p_id FOR UPDATE;
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Informe motivo válido.';END IF;
 IF r.estornado_em IS NOT NULL THEN
 IF r.estorno_operacao_id=p_operacao_id AND r.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('id',r.id,'repetido',true);END IF;RAISE EXCEPTION 'Rateio já estornado.';END IF;
 UPDATE ew_financeiro_interna.rateios_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo),estorno_operacao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=p_id;
 RETURN jsonb_build_object('id',r.id,'repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_estornar(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_gerencial jsonb;v_dre jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_gerencial:=public.ew_resultados_gerenciais(p_empresa_id,p_inicio,p_fim);
 v_dre:=public.ew_dre_consultar(p_empresa_id,p_inicio,p_fim);
 WITH titulos AS MATERIALIZED (
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,t.centro_custo,t.galpao_id,c.classe,c.versao,
 coalesce(a.usado,0)::bigint usado_centavos
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.tipo='PAGAR' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')
 ), rateios AS MATERIALIZED (
 SELECT r.id,r.titulo_id,r.obra_id,r.esquadria_id,r.liberacao_id,r.fabrica,r.competencia,r.valor_centavos,r.classe,r.motivo,o.nome obra,e.codigo,
 coalesce(t.id IS NOT NULL AND t.versao=r.classe_versao AND t.classe=r.classe AND t.competencia=r.competencia AND t.usado_centavos<=t.valor_centavos
 AND l.id IS NOT NULL AND l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND e.id IS NOT NULL AND l.esquadria_id=e.id AND btrim(l.fabrica)=r.fabrica
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=r.fabrica),false) valido
 FROM ew_financeiro_interna.rateios_industriais r LEFT JOIN titulos t ON t.id=r.titulo_id
 LEFT JOIN public.liberacoes_corte l ON l.id=r.liberacao_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id AND e.id=r.esquadria_id
 LEFT JOIN public.obras o ON o.empresa_id=r.empresa_id AND o.id=r.obra_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), materiais AS MATERIALIZED (
 SELECT r.obra_id,r.esquadria_id,r.fabrica,r.valor_centavos
 FROM jsonb_to_recordset(v_dre->'reconhecimentos') x(id uuid,valido boolean)
 JOIN ew_financeiro_interna.reconhecimento_material r ON r.empresa_id=p_empresa_id AND r.id=x.id WHERE x.valido
 ), faturamentos AS MATERIALIZED (
 SELECT f.id,f.obra_id,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.categoria='fabricacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), linhas AS (
 SELECT f.id doc_id,f.obra_id,i.esquadria_id,e.id item_ok,round(i.valor_total*100)::bigint cents,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=f.id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
 ), docs_ok AS (
 SELECT f.id FROM faturamentos f JOIN linhas l ON l.doc_id=f.id GROUP BY f.id,f.cents HAVING sum(l.cents)=f.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
 ), receita_item AS (
 SELECT l.obra_id,l.esquadria_id,sum(l.cents)::bigint receita,sum(l.area) area FROM linhas l JOIN docs_ok k ON k.id=l.doc_id GROUP BY l.obra_id,l.esquadria_id
 UNION ALL SELECT f.obra_id,NULL,sum(f.cents)::bigint,0::numeric FROM faturamentos f WHERE NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=f.id) GROUP BY f.obra_id
 ), por_fabrica AS (
 SELECT fabrica,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (
 SELECT fabrica,faturamento_centavos receita,0::bigint material,0::bigint rateio FROM jsonb_to_recordset(v_gerencial->'fabrica') x(fabrica text,faturamento_centavos bigint)
 UNION ALL SELECT fabrica,0,valor_centavos,0 FROM materiais UNION ALL SELECT fabrica,0,0,valor_centavos FROM rateios WHERE valido
 ) x GROUP BY fabrica
 ), por_obra AS (
 SELECT x.obra_id,o.nome obra,o.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (SELECT obra_id,cents receita,0::bigint material,0::bigint rateio FROM faturamentos UNION ALL SELECT obra_id,0,valor_centavos,0 FROM materiais UNION ALL SELECT obra_id,0,0,valor_centavos FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
 ), por_item AS (
 SELECT x.obra_id,x.esquadria_id,o.nome obra,e.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos,sum(area) area_faturada
 FROM (SELECT obra_id,esquadria_id,receita,0::bigint material,0::bigint rateio,area FROM receita_item UNION ALL SELECT obra_id,esquadria_id,0,valor_centavos,0,0 FROM materiais UNION ALL SELECT obra_id,esquadria_id,0,0,valor_centavos,0 FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id GROUP BY x.obra_id,x.esquadria_id,o.nome,e.codigo
 ), liberacoes AS (
 SELECT l.id,e.obra_id,e.id esquadria_id,o.nome obra,e.codigo,btrim(l.fabrica) fabrica,l.quantidade,l.data_liberacao
 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id JOIN public.obras o ON o.empresa_id=e.empresa_id AND o.id=e.obra_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL AND l.data_liberacao<=(date_trunc('month',p_fim::timestamp)+interval '1 month - 1 day')::date
 ORDER BY l.data_liberacao DESC,l.id LIMIT 500
 )
 SELECT jsonb_build_object('receita_centavos',coalesce((SELECT sum(cents) FROM faturamentos),0),'material_centavos',coalesce((SELECT sum(valor_centavos) FROM materiais),0),
 'industrial_classificado_centavos',coalesce((SELECT sum(valor_centavos) FROM titulos),0),'rateado_centavos',coalesce((SELECT sum(valor_centavos) FROM rateios WHERE valido),0),
 'rateios_pendentes',(SELECT count(*) FROM rateios WHERE NOT valido),'titulos_total',(SELECT count(*) FROM titulos),'itens_total',(SELECT count(*) FROM por_item),
 'titulos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY competencia,id) FROM (SELECT * FROM titulos ORDER BY competencia,id LIMIT 500)t),'[]'::jsonb),
 'liberacoes',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY data_liberacao DESC,id) FROM liberacoes l),'[]'::jsonb),
 'rateios',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY competencia,id) FROM rateios r),'[]'::jsonb),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY receita_centavos DESC,fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY obra,obra_id) FROM por_obra o),'[]'::jsonb),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY obra,codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_lote(p_empresa_id uuid, p_titulo_id uuid, p_versao integer, p_operacao_id uuid, p_criterio text, p_selecao jsonb, p_motivo text, p_confirmar boolean, p_previa jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE; c ew_financeiro_interna.classificacao_atual%ROWTYPE;
 lote ew_financeiro_interna.rateios_lotes%ROWTYPE; x record; v_plano jsonb; v_entrada jsonb; v_resultado jsonb;
 v_saldo bigint; v_ids uuid[]; v_count int; v_rows int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_versao IS NULL OR p_confirmar IS NULL OR p_criterio IS NULL OR p_criterio NOT IN ('QUANTIDADE','AREA','PESO_INFORMADO','PESO_CONSUMO') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 OR jsonb_typeof(p_selecao) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Parâmetros de rateio inválidos.'; END IF;
 v_count:=jsonb_array_length(p_selecao);
 IF v_count NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Selecione de 1 a 100 liberações.';END IF;
 SELECT array_agg(id ORDER BY id) INTO v_ids FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric);
 IF cardinality(v_ids)<>v_count OR array_position(v_ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT id) FROM unnest(v_ids) AS u(id))<>v_count THEN RAISE EXCEPTION 'Liberações repetidas ou inválidas.';END IF;
 IF p_criterio='PESO_INFORMADO' AND EXISTS(SELECT 1 FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric) WHERE peso_kg IS NULL OR peso_kg<=0 OR peso_kg>1000000 OR peso_kg<>round(peso_kg,3)) THEN RAISE EXCEPTION 'Informe o peso total de cada liberação em kg, até três decimais.';END IF;
 v_entrada:=jsonb_build_object('titulo',p_titulo_id,'versao',p_versao,'criterio',p_criterio,'selecao',(SELECT jsonb_agg(to_jsonb(z) ORDER BY id) FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric)),'motivo',btrim(p_motivo),'previa',p_previa);
 IF p_confirmar THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RATEIO_LOTE|'||p_operacao_id::text,0));
  SELECT * INTO lote FROM ew_financeiro_interna.rateios_lotes WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
  IF FOUND THEN
   IF lote.entrada IS DISTINCT FROM v_entrada THEN RAISE EXCEPTION 'Identificador do lote já utilizado com outros dados.';END IF;
   RETURN lote.resultado||jsonb_build_object('repetido',true);
  END IF;
 END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.origem_tipo<>'MANUAL' OR t.tipo<>'PAGAR' THEN RAISE EXCEPTION 'Título industrial indisponível.';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_versao OR c.classe NOT IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS') THEN RAISE EXCEPTION 'Classificação alterada.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=p_empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL AND r.classe_versao<>c.versao) THEN RAISE EXCEPTION 'Revise e estorne rateios da classificação anterior.';END IF;
 SELECT t.valor_centavos-coalesce(sum(valor_centavos),0)::bigint INTO v_saldo FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF v_saldo<=0 THEN RAISE EXCEPTION 'Sem saldo para ratear.';END IF;
 IF p_criterio='PESO_CONSUMO' AND p_confirmar THEN
  -- Não espera a produção: se houver escrita concorrente, exige nova tentativa.
  LOCK TABLE public.ew_estoque_obras_movimentos,public.ew_estornos_parcelas IN SHARE MODE NOWAIT;
 END IF;
 -- Trava as fontes para impedir mudanças de liberação/dimensões durante o cálculo.
 PERFORM l.id FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id WHERE l.id=ANY(v_ids) ORDER BY l.id FOR SHARE OF l,e;
 WITH fontes AS (
 SELECT l.id, CASE p_criterio WHEN 'QUANTIDADE' THEN l.quantidade::numeric WHEN 'AREA' THEN round(e.largura_mm::numeric*e.altura_mm::numeric*l.quantidade/1000000,6) WHEN 'PESO_CONSUMO' THEN ew_compras_interna.peso_liberacao(p_empresa_id,l.id,(date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date) ELSE z.peso_kg END peso
 FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric)
 JOIN public.liberacoes_corte l ON l.id=z.id JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL
 AND l.data_liberacao<=(date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=btrim(l.fabrica))
 AND (p_criterio<>'AREA' OR (e.largura_mm>0 AND e.altura_mm>0))
 ), validas AS (SELECT * FROM fontes WHERE peso>0 AND peso<='1000000000000'::numeric),
 partes AS (SELECT id,peso,div(v_saldo*peso,sum(peso) OVER()) base,mod(v_saldo*peso,sum(peso) OVER()) resto FROM validas),
 ordenadas AS (SELECT *,row_number() OVER(ORDER BY resto DESC,id) pos,sum(base) OVER() soma FROM partes)
 SELECT count(*)::int,jsonb_agg(jsonb_build_object('id',id,'peso',peso,'centavos',(base+CASE WHEN pos<=v_saldo-soma THEN 1 ELSE 0 END)::bigint) ORDER BY id) INTO v_rows,v_plano FROM ordenadas;
 IF v_rows<>v_count THEN RAISE EXCEPTION 'Liberação, fábrica ou medida incompatível com o título; peso de consumo exige histórico individual completo.';END IF;
 v_resultado:=jsonb_build_object('criterio',p_criterio,'saldo_centavos',v_saldo,'linhas',v_plano,'repetido',false);
 IF NOT p_confirmar THEN RETURN v_resultado;END IF;
 IF p_previa IS DISTINCT FROM v_plano THEN RAISE EXCEPTION 'Saldo ou critérios alterados. Recalcule a prévia.';END IF;
 FOR x IN SELECT * FROM jsonb_to_recordset(v_plano) AS z(id uuid,peso numeric,centavos bigint) ORDER BY id LOOP
  IF x.centavos>0 THEN
   PERFORM public.ew_rateio_industrial_criar(p_empresa_id,t.id,x.id,c.versao,gen_random_uuid(),x.centavos,'Lote '||p_operacao_id::text||' / '||p_criterio||' / '||btrim(p_motivo));
  END IF;
 END LOOP;
 INSERT INTO ew_financeiro_interna.rateios_lotes(empresa_id,operacao_id,titulo_id,entrada,resultado,criado_por) VALUES(p_empresa_id,p_operacao_id,t.id,v_entrada,v_resultado,auth.uid());
 RETURN v_resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_lote(uuid,uuid,integer,uuid,text,jsonb,text,boolean,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título reservado para instalação ou despesas de obra; estorne as apropriações antes de ratear na fabricação.';END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_apropriacao_obra_criar(p_empresa_id uuid, p_operacao_id uuid, p_titulo_id uuid, p_obra_id uuid, p_versao integer, p_destino text, p_valor_centavos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;usado bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_titulo_id IS NULL OR p_obra_id IS NULL OR p_versao IS NULL OR p_destino IS NULL OR p_destino NOT IN ('INSTALACAO','DESPESA_OBRA') OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Apropriação inválida.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.titulo_id,a.obra_id,a.classe_versao,a.destino,a.valor_centavos,a.motivo) IS DISTINCT FROM (p_titulo_id,p_obra_id,p_versao,p_destino,p_valor_centavos,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'estornado',a.estornado_em IS NOT NULL);
 END IF;
 IF t.cancelado_em IS NOT NULL OR t.tipo<>'PAGAR' OR t.origem_tipo<>'MANUAL' THEN RAISE EXCEPTION 'Título manual ativo a pagar obrigatório.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_versao OR NOT ((p_destino='INSTALACAO' AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')) OR (p_destino='DESPESA_OBRA' AND c.classe IN ('DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO'))) THEN RAISE EXCEPTION 'Classificação incompatível ou alterada.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já reservado ao rateio de fabricação.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL AND classe_versao<>c.versao) THEN RAISE EXCEPTION 'Estorne apropriações da classificação anterior.';END IF;
 SELECT coalesce(sum(valor_centavos),0) INTO usado FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF p_valor_centavos>t.valor_centavos-usado THEN RAISE EXCEPTION 'Apropriação supera o saldo do título.';END IF;
 INSERT INTO ew_financeiro_interna.apropriacoes_obra(empresa_id,id,titulo_id,obra_id,classe_versao,classe,destino,competencia,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,p_operacao_id,t.id,p_obra_id,c.versao,c.classe,p_destino,t.competencia,p_valor_centavos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_apropriacao_obra_criar(uuid,uuid,uuid,uuid,integer,text,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_apropriacao_obra_estornar(p_empresa_id uuid, p_operacao_id uuid, p_apropriacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,true);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_apropriacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Apropriação inexistente.';END IF;
 IF a.estornado_em IS NOT NULL THEN
 IF a.estorno_id=p_operacao_id AND a.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('repetido',true);END IF;
 RAISE EXCEPTION 'Apropriação já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.apropriacoes_obra SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_apropriacao_obra_estornar(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_rentabilidade_obra_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE base jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 base:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH a AS MATERIALIZED(
 SELECT a.*,t.descricao,coalesce(t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.competencia=a.competencia AND c.versao=a.classe_versao AND c.classe=a.classe AND t.id IS NOT NULL,false) valido
 FROM ew_financeiro_interna.apropriacoes_obra a LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=a.empresa_id AND t.id=a.titulo_id LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=a.empresa_id AND c.titulo_id=a.titulo_id
 WHERE a.empresa_id=p_empresa_id AND a.competencia BETWEEN p_inicio AND p_fim
 ), ap AS(
 SELECT obra_id,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='INSTALACAO'),0) instalacao,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='DESPESA_OBRA'),0) despesas,count(*) FILTER(WHERE NOT valido AND estornado_em IS NULL) pendencias FROM a GROUP BY obra_id
 ), fab AS(SELECT * FROM jsonb_to_recordset(base->'obras') x(obra_id uuid,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)),
 docs AS(SELECT obra_id,coalesce(sum(round(valor_total*100)::bigint) FILTER(WHERE categoria='instalacao'),0) instalacao FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND status='emitido' AND cancelado_em IS NULL AND data_faturamento BETWEEN p_inicio AND p_fim GROUP BY obra_id),
 t AS(
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,c.versao,c.classe,coalesce((SELECT sum(x.valor_centavos) FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=t.empresa_id AND x.titulo_id=t.id AND x.estornado_em IS NULL),0) usado
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO')
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)
 )
 SELECT jsonb_build_object(
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'receita_fabricacao',coalesce(f.receita_centavos,0),'receita_instalacao',coalesce(d.instalacao,0),'material',coalesce(f.material_centavos,0),'industrial',coalesce(f.rateio_centavos,0),'custo_instalacao',coalesce(ap.instalacao,0),'despesas',coalesce(ap.despesas,0),'pendencias',coalesce(ap.pendencias,0)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN fab f ON f.obra_id=o.id LEFT JOIN docs d ON d.obra_id=o.id LEFT JOIN ap ON ap.obra_id=o.id WHERE o.empresa_id=p_empresa_id),
 'titulos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY competencia,descricao,id),'[]') FROM t WHERE usado<valor_centavos),
 'historico',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY criado_em DESC),'[]') FROM a),
 'rateios_pendentes',base->'rateios_pendentes',
 'industrial_sem_rateio_bruto',greatest((base->>'industrial_classificado_centavos')::bigint-(base->>'rateado_centavos')::bigint,0),
 'instalacao_apropriada',(SELECT coalesce(sum(instalacao),0) FROM ap)) INTO resultado;
 RETURN resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rentabilidade_obra_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_dre_fechamento_salvar(p_empresa_id uuid, p_operacao_id uuid, p_mes date, p_versao integer, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.fechamentos_dre%ROWTYPE;v int;d jsonb;r jsonb;rent jsonb;fim date;snapshot jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.cancelar_despesas') THEN RAISE EXCEPTION 'Sem permissão para fechamento.';END IF;
 IF p_operacao_id IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 OR p_mes>=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date OR p_versao IS NULL OR p_versao<0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Selecione competência encerrada e justificativa.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FECHAMENTO_DRE',0));
 SELECT * INTO a FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.mes,a.versao,a.motivo) IS DISTINCT FROM (p_mes,p_versao+1,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND mes=p_mes;
 IF v<>p_versao THEN RAISE EXCEPTION 'Fechamento alterado; consulte novamente.';END IF;
 fim:=(p_mes+interval '1 month - 1 day')::date;
 d:=public.ew_dre_consultar(p_empresa_id,p_mes,fim);r:=public.ew_rateio_industrial_consultar(p_empresa_id,p_mes,fim);rent:=public.ew_rentabilidade_obra_consultar(p_empresa_id,p_mes,fim);
 -- Fotografia gerencial, inclusive quando há pendências: não bloqueia lançamentos futuros.
 snapshot:=jsonb_build_object('dre',d,'rateio',r,'rentabilidade',rent,'inicio',p_mes,'fim',fim);
 INSERT INTO ew_financeiro_interna.fechamentos_dre(empresa_id,id,mes,versao,dados,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_mes,v+1,snapshot,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $function$;
REVOKE ALL ON FUNCTION public.ew_dre_fechamento_salvar(uuid,uuid,date,integer,text) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE OR REPLACE FUNCTION public.ew_dre_fechamento_consultar(p_empresa_id uuid, p_mes date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'versao',versao,'motivo',motivo,'criado_em',criado_em,'dados',dados) ORDER BY versao DESC),'[]') INTO r FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND mes=p_mes;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_dre_fechamento_consultar(uuid,date) FROM PUBLIC,anon,authenticated,service_role;
-- GRANT adiado: ativação somente após validação de permissões
CREATE TRIGGER apropriacao_bloqueia_rateio BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio();
CREATE TRIGGER ew_peso_consumo_historico AFTER INSERT ON public.ew_estoque_obras_movimentos FOR EACH ROW WHEN (NEW.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND NEW.quantidade_delta<0) EXECUTE FUNCTION ew_compras_interna.capturar_peso_consumo();
REVOKE ALL ON ew_financeiro_interna.rateios_industriais,ew_financeiro_interna.rateios_lotes,ew_financeiro_interna.apropriacoes_obra,ew_financeiro_interna.fechamentos_dre,ew_compras_interna.pesos_consumo FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 3332c32d0a1fd5b28655cbfde2e7109f58fea3db database/test_support/20261128_proposta_homologacao_rh_ferramentas_base.sql
-- PROPOSTA DE HOMOLOGAÇÃO. Estruturas do catálogo real, sem dados.
-- Depende do esquema privado do PR #192; executar somente em fixture descartável.
-- Não aplicar em Supabase. Trigger e RPCs serão compatibilizados separadamente.
CREATE TABLE ew_financeiro_interna.ferramentas (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 codigo text NOT NULL,
 nome text NOT NULL,
 tipo text NOT NULL,
 local_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.ferramentas_custodia (
 empresa_id uuid NOT NULL,
 entrega_id uuid NOT NULL,
 item_id uuid NOT NULL,
 devolucao_id uuid,
 cancelada boolean NOT NULL DEFAULT false
);
CREATE TABLE ew_financeiro_interna.ferramentas_devolucoes (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 entrega_id uuid NOT NULL,
 numero bigint NOT NULL,
 itens jsonb NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estorno_id uuid
);
CREATE TABLE ew_financeiro_interna.ferramentas_entregas (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 numero bigint NOT NULL,
 funcionario_id uuid NOT NULL,
 funcionario_nome text NOT NULL,
 matricula text NOT NULL,
 itens jsonb NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estorno_id uuid
);
CREATE TABLE ew_financeiro_interna.ferramentas_estornos (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 tipo text NOT NULL,
 romaneio_id uuid NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.ferramentas_ocorrencias (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 item_id uuid NOT NULL,
 sequencia bigint NOT NULL,
 estado text NOT NULL,
 motivo text NOT NULL,
 custo_centavos bigint NOT NULL,
 entrega_id uuid,
 local_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 devolucao_id uuid
);
CREATE TABLE ew_financeiro_interna.folhas_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 galpao_id uuid NOT NULL,
 competencia date NOT NULL,
 salarios bigint NOT NULL,
 encargos bigint NOT NULL,
 beneficios bigint NOT NULL,
 referencia text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_id uuid,
 estorno_motivo text
);
CREATE TABLE ew_financeiro_interna.funcionarios_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 matricula text NOT NULL,
 nome text NOT NULL,
 funcao text NOT NULL,
 galpao_id uuid NOT NULL,
 admissao date NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.horas_industriais (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 galpao_id uuid NOT NULL,
 data_trabalho date NOT NULL,
 minutos bigint NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_operacao_id uuid,
 estorno_motivo text
);
CREATE TABLE ew_financeiro_interna.maleta_itens (
 empresa_id uuid NOT NULL,
 maleta_id uuid NOT NULL,
 item_id uuid NOT NULL
);
CREATE TABLE ew_financeiro_interna.movimentacoes_industriais (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 tipo text NOT NULL,
 entidade_id uuid NOT NULL,
 evento text NOT NULL,
 data_evento date NOT NULL,
 origem_id uuid NOT NULL,
 destino_id uuid,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_empresa_id_codigo_key UNIQUE (empresa_id, codigo);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_tipo_check CHECK ((tipo = ANY (ARRAY['MAQUINA'::text, 'FERRAMENTA'::text, 'BATERIA'::text, 'CARREGADOR'::text, 'MALETA'::text, 'ACESSORIO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_pkey PRIMARY KEY (empresa_id, entrega_id, item_id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_numero_key UNIQUE (empresa_id, numero);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_empresa_id_numero_key UNIQUE (empresa_id, numero);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_empresa_id_tipo_romaneio_id_key UNIQUE (empresa_id, tipo, romaneio_id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 300)));
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_tipo_check CHECK ((tipo = ANY (ARRAY['ENTREGA'::text, 'DEVOLUCAO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_custo_centavos_check CHECK (((custo_centavos >= 0) AND (custo_centavos <= '100000000000'::bigint)));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_estado_check CHECK ((estado = ANY (ARRAY['DISPONIVEL'::text, 'AVARIA'::text, 'MANUTENCAO_PREVENTIVA'::text, 'MANUTENCAO_CORRETIVA'::text, 'EXTRAVIO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 300)));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_beneficios_check CHECK ((beneficios >= 0));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_competencia_check CHECK ((EXTRACT(day FROM competencia) = (1)::numeric));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_encargos_check CHECK ((encargos >= 0));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_salarios_check CHECK ((salarios >= 0));
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD CONSTRAINT funcionarios_industriais_empresa_id_matricula_key UNIQUE (empresa_id, matricula);
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD CONSTRAINT funcionarios_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_minutos_check CHECK (((minutos >= 0) AND (minutos <= 10000000)));
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_pkey PRIMARY KEY (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_check CHECK ((maleta_id <> item_id));
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_item_id_key UNIQUE (empresa_id, item_id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_pkey PRIMARY KEY (empresa_id, maleta_id, item_id);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_check CHECK ((((evento = 'TRANSFERENCIA'::text) AND (destino_id IS NOT NULL) AND (destino_id <> origem_id)) OR ((evento = 'DESLIGAMENTO'::text) AND (tipo = 'FUNCIONARIO'::text) AND (destino_id IS NULL))));
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_empresa_id_tipo_entidade_id_data__key UNIQUE (empresa_id, tipo, entidade_id, data_evento);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_evento_check CHECK ((evento = ANY (ARRAY['TRANSFERENCIA'::text, 'DESLIGAMENTO'::text])));
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_pkey PRIMARY KEY (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_tipo_check CHECK ((tipo = ANY (ARRAY['FUNCIONARIO'::text, 'ATIVO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_devolucao_id_fkey FOREIGN KEY (empresa_id, devolucao_id) REFERENCES ew_financeiro_interna.ferramentas_devolucoes(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_estorno_id_fkey FOREIGN KEY (empresa_id, estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_empresa_id_estorno_id_fkey FOREIGN KEY (empresa_id, estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_devolucao_id_fkey FOREIGN KEY (empresa_id, devolucao_id) REFERENCES ew_financeiro_interna.ferramentas_devolucoes(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_maleta_id_fkey FOREIGN KEY (empresa_id, maleta_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
CREATE INDEX ew_audit_custodia_devolucao_idx ON ew_financeiro_interna.ferramentas_custodia USING btree (empresa_id, devolucao_id);
CREATE UNIQUE INDEX ferramenta_custodia_ativa ON ew_financeiro_interna.ferramentas_custodia USING btree (empresa_id, item_id) WHERE ((devolucao_id IS NULL) AND (NOT cancelada));
CREATE INDEX ew_audit_devolucao_entrega_idx ON ew_financeiro_interna.ferramentas_devolucoes USING btree (empresa_id, entrega_id);
CREATE INDEX ew_audit_ocorrencia_devolucao_idx ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, devolucao_id);
CREATE INDEX ew_audit_ocorrencia_entrega_idx ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, entrega_id);
CREATE INDEX ferramentas_ocorrencias_item ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, item_id, sequencia DESC);
CREATE UNIQUE INDEX ew_folha_ativa ON ew_financeiro_interna.folhas_industriais USING btree (empresa_id, galpao_id, competencia) WHERE (estornado_em IS NULL);
CREATE UNIQUE INDEX ew_folha_estorno ON ew_financeiro_interna.folhas_industriais USING btree (empresa_id, estorno_id) WHERE (estorno_id IS NOT NULL);
CREATE UNIQUE INDEX ew_horas_dia_ativo ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, galpao_id, data_trabalho) WHERE (estornado_em IS NULL);
CREATE UNIQUE INDEX ew_horas_estorno_op ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, estorno_operacao_id) WHERE (estorno_operacao_id IS NOT NULL);
ALTER TABLE ew_financeiro_interna.ferramentas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_custodia FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_devolucoes FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_entregas FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_estornos FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_ocorrencias FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.folhas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.folhas_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.funcionarios_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.horas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.horas_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.maleta_itens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.maleta_itens FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.movimentacoes_industriais FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 3332c32d0a1fd5b28655cbfde2e7109f58fea3db database/test_support/20261128_proposta_homologacao_rh_ferramentas_consultas.sql
-- PROPOSTA de ensaio privado, não expor RPCs nem aplicar ao Supabase.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_ferramentas(p_empresa uuid, p_flag text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'ferramentas.consultar') OR NOT public.ew_pode(p_empresa,p_flag) THEN RAISE EXCEPTION 'Sem acesso às ferramentas.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_ferramentas(p_empresa uuid, p_flag text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'rh.consultar') OR NOT public.ew_pode(p_empresa,p_flag) THEN RAISE EXCEPTION 'Sem acesso ao RH.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid, p_item uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT coalesce((SELECT estado FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE empresa_id=p_empresa AND item_id=p_item AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) ORDER BY sequencia DESC LIMIT 1),'DISPONIVEL')
$function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid, p_item uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||'|FERRAMENTAS',0));
 IF NEW.devolucao_id IS NULL AND ew_financeiro_interna.ferramenta_estado(NEW.empresa_id,NEW.item_id)<>'DISPONIVEL' THEN
  RAISE EXCEPTION 'Ferramenta bloqueada por ocorrência operacional.';
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_consultar(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'nome',f.nome,'matricula',f.matricula) ORDER BY f.nome),'[]') FROM ew_financeiro_interna.funcionarios_industriais f WHERE f.empresa_id=p_empresa_id AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id AND m.evento='DESLIGAMENTO')),
 'itens',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'codigo',f.codigo,'nome',f.nome,'tipo',f.tipo,'local',g.nome,'entrega_id',c.entrega_id,'responsavel',e.funcionario_nome) ORDER BY f.codigo),'[]') FROM ew_financeiro_interna.ferramentas f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.local_id LEFT JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=f.empresa_id AND c.item_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada LEFT JOIN ew_financeiro_interna.ferramentas_entregas e ON e.empresa_id=c.empresa_id AND e.id=c.entrega_id WHERE f.empresa_id=p_empresa_id),
 'maletas',(SELECT coalesce(jsonb_agg(jsonb_build_object('maleta_id',maleta_id,'item_id',item_id)),'[]') FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id),
 'entregas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'numero',e.numero,'funcionario_nome',e.funcionario_nome,'matricula',e.matricula,'itens',e.itens,'motivo',e.motivo,'criado_em',e.criado_em,'estorno_id',e.estorno_id,'pendentes',(SELECT coalesce(jsonb_agg(c.item_id),'[]') FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=e.empresa_id AND c.entrega_id=e.id AND c.devolucao_id IS NULL AND NOT c.cancelada)) ORDER BY e.numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_entregas e WHERE e.empresa_id=p_empresa_id),
 'estornos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'tipo',tipo,'romaneio_id',romaneio_id,'motivo',motivo,'criado_em',criado_em) ORDER BY criado_em DESC),'[]') FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id),
 'devolucoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,'entrega_id',entrega_id,'itens',itens,'criado_em',criado_em,'estorno_id',estorno_id) ORDER BY numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramentas_consultar(p_empresa_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 RETURN jsonb_build_object(
 'estados',(SELECT coalesce(jsonb_object_agg(f.id,ew_financeiro_interna.ferramenta_estado(f.empresa_id,f.id)),'{}') FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'item_id',o.item_id,'codigo',f.codigo,'nome',f.nome,'local',g.nome,'estado',o.estado,'estornado',NOT (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL)),'motivo',o.motivo,'criado_em',o.criado_em,'entrega_id',o.entrega_id,'custo_centavos',CASE WHEN public.ew_pode(p_empresa_id,'ferramentas.ocorrencias') THEN o.custo_centavos ELSE NULL END) ORDER BY o.sequencia DESC),'[]') FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id WHERE o.empresa_id=p_empresa_id));
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_rh_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.consultar');
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'matricula',f.matricula,'nome',f.nome,'funcao',f.funcao,'admissao',f.admissao,'local',g.nome,'desligado_em',CASE WHEN m.evento='DESLIGAMENTO' THEN m.data_evento END,'ferramentas_pendentes',(SELECT count(*) FROM ew_financeiro_interna.ferramentas_entregas en JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=en.empresa_id AND c.entrega_id=en.id WHERE en.empresa_id=f.empresa_id AND en.funcionario_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada AND en.estorno_id IS NULL)) ORDER BY f.nome,f.id),'[]') FROM ew_financeiro_interna.funcionarios_industriais f LEFT JOIN LATERAL(SELECT evento,data_evento,origem_id,destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id ORDER BY data_evento DESC LIMIT 1)m ON true LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=coalesce(m.destino_id,m.origem_id,f.galpao_id) WHERE f.empresa_id=p_empresa_id),
 'horas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',h.operacao_id,'local',g.nome,'data',h.data_trabalho,'minutos',h.minutos,'motivo',h.motivo,'estornado_em',h.estornado_em) ORDER BY h.data_trabalho DESC,h.operacao_id),'[]') FROM ew_financeiro_interna.horas_industriais h LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=h.empresa_id AND g.id=h.galpao_id WHERE h.empresa_id=p_empresa_id AND h.data_trabalho BETWEEN p_inicio AND p_fim),
 'folhas',CASE WHEN public.ew_pode(p_empresa_id,'rh.folha') THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'local',g.nome,'competencia',f.competencia,'salarios',f.salarios,'encargos',f.encargos,'beneficios',f.beneficios,'referencia',f.referencia,'estornado_em',f.estornado_em) ORDER BY f.competencia DESC,f.id),'[]') FROM ew_financeiro_interna.folhas_industriais f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.galpao_id WHERE f.empresa_id=p_empresa_id AND f.competencia BETWEEN date_trunc('month',p_inicio::timestamp)::date AND p_fim) ELSE '[]'::jsonb END) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rh_consultar(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER ferramentas_custodia_bloqueio BEFORE INSERT ON ew_financeiro_interna.ferramentas_custodia FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia();

-- FONTE 7871bd9c5fa5a3af559b6f52763ec66a15289a33 database/test_support/20261128_proposta_homologacao_rh_ferramentas_operacoes.sql
-- PROPOSTA exclusiva de fixture, após base vazia #200. Não aplicar ao Supabase.
-- Correção da identidade omitida no primeiro inventário de colunas.
DO $guard$ BEGIN IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias) THEN RAISE EXCEPTION 'Exige base vazia';END IF;END;$guard$;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ALTER COLUMN sequencia ADD GENERATED ALWAYS AS IDENTITY;
REVOKE ALL ON SEQUENCE ew_financeiro_interna.ferramentas_ocorrencias_sequencia_seq FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_codigo text, p_nome text, p_tipo text, p_local_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_codigo,''))) NOT BETWEEN 1 AND 50 OR length(btrim(coalesce(p_nome,''))) NOT BETWEEN 2 AND 150 OR p_tipo IS NULL OR p_tipo NOT IN ('MAQUINA','FERRAMENTA','BATERIA','CARREGADOR','MALETA','ACESSORIO') THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.codigo,a.nome,a.tipo,a.local_id) IS DISTINCT FROM (upper(btrim(p_codigo)),btrim(p_nome),p_tipo,p_local_id) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_local_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local indisponível.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas(empresa_id,id,codigo,nome,tipo,local_id,criado_por) VALUES(p_empresa_id,p_operacao_id,upper(btrim(p_codigo)),btrim(p_nome),p_tipo,p_local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_codigo text, p_nome text, p_tipo text, p_local_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_compor_maleta(p_empresa_id uuid, p_maleta_id uuid, p_itens uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 IF p_itens IS NULL OR cardinality(p_itens)>100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) THEN RAISE EXCEPTION 'Composição inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_maleta_id AND tipo='MALETA') OR EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id AND f.id=i AND f.tipo<>'MALETA')) THEN RAISE EXCEPTION 'Maleta ou item inválido.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=p_empresa_id AND c.devolucao_id IS NULL AND NOT c.cancelada AND (c.item_id=p_maleta_id OR c.item_id=ANY(p_itens) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.maleta_itens m WHERE m.empresa_id=c.empresa_id AND m.maleta_id=p_maleta_id AND m.item_id=c.item_id))) THEN RAISE EXCEPTION 'Devolva os componentes antes de alterar a composição.';END IF;
 DELETE FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id AND maleta_id=p_maleta_id;
 INSERT INTO ew_financeiro_interna.maleta_itens SELECT p_empresa_id,p_maleta_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('ok',true);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_compor_maleta(p_empresa_id uuid, p_maleta_id uuid, p_itens uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid, p_operacao_id uuid, p_entrega_id uuid, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;v jsonb;ids uuid[];n bigint;q int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.devolver');
 IF p_operacao_id IS NULL OR jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Devolução inválida.';END IF;
 SELECT array_agg(id ORDER BY id),jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',id,'condicao',btrim(condicao),'estado_retorno',estado_retorno)) ORDER BY id) INTO ids,v FROM jsonb_to_recordset(p_itens)x(id uuid,condicao text,estado_retorno text);
 IF array_position(ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(ids)i)<>cardinality(ids) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(id uuid,condicao text) WHERE length(coalesce(condicao,'')) NOT BETWEEN 2 AND 300) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(estado_retorno text) WHERE estado_retorno NOT IN ('BOM','AVARIA')) THEN RAISE EXCEPTION 'Informe condição de cada item.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.entrega_id IS DISTINCT FROM p_entrega_id OR a.itens IS DISTINCT FROM v THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT count(*) INTO q FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 IF q<>cardinality(ids) THEN RAISE EXCEPTION 'Item não pertence à entrega ou já devolvido.';END IF;
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_devolucoes(empresa_id,id,entrega_id,numero,itens,criado_por) VALUES(p_empresa_id,p_operacao_id,p_entrega_id,n,v,auth.uid());
 UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 -- Avaria confirmada na recepção bloqueia imediatamente nova entrega.
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por,devolucao_id)
 SELECT p_empresa_id,gen_random_uuid(),x.id,'AVARIA',left('Devolução: '||x.condicao,300),0,p_entrega_id,f.local_id,auth.uid(),p_operacao_id
 FROM jsonb_to_recordset(v)x(id uuid,condicao text,estado_retorno text) JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=p_empresa_id AND f.id=x.id
 WHERE x.estado_retorno='AVARIA';
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid, p_operacao_id uuid, p_entrega_id uuid, p_itens jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_entregar(p_empresa_id uuid, p_operacao_id uuid, p_funcionario_id uuid, p_itens uuid[], p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE f ew_financeiro_interna.funcionarios_industriais%ROWTYPE; a ew_financeiro_interna.ferramentas_entregas%ROWTYPE;v jsonb;n bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.entregar');
 IF p_operacao_id IS NULL OR p_itens IS NULL OR cardinality(p_itens) NOT BETWEEN 1 AND 100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Entrega inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.funcionario_id IS DISTINCT FROM p_funcionario_id OR a.motivo IS DISTINCT FROM btrim(p_motivo) OR (SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'id')::uuid) FROM jsonb_array_elements(a.itens)x) IS DISTINCT FROM (SELECT array_agg(i ORDER BY i) FROM unnest(p_itens)i) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_funcionario_id FOR UPDATE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND tipo='FUNCIONARIO' AND entidade_id=p_funcionario_id AND evento='DESLIGAMENTO') THEN RAISE EXCEPTION 'Funcionário indisponível.';END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=i)) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=ANY(p_itens) AND devolucao_id IS NULL AND NOT cancelada) THEN RAISE EXCEPTION 'Item indisponível ou já entregue.';END IF;
 SELECT jsonb_agg(jsonb_build_object('id',id,'codigo',codigo,'nome',nome,'tipo',tipo) ORDER BY id) INTO v FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=ANY(p_itens);
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_entregas(empresa_id,id,numero,funcionario_id,funcionario_nome,matricula,itens,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,n,f.id,f.nome,f.matricula,v,btrim(p_motivo),auth.uid());
 INSERT INTO ew_financeiro_interna.ferramentas_custodia(empresa_id,entrega_id,item_id) SELECT p_empresa_id,p_operacao_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_entregar(p_empresa_id uuid, p_operacao_id uuid, p_funcionario_id uuid, p_itens uuid[], p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_romaneio_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_estornos%ROWTYPE;e ew_financeiro_interna.ferramentas_entregas%ROWTYPE;d ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;ids uuid[];
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.estornar');
 IF p_operacao_id IS NULL OR p_romaneio_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('ENTREGA','DEVOLUCAO') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.tipo,a.romaneio_id,a.motivo) IS DISTINCT FROM (p_tipo,p_romaneio_id,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 IF p_tipo='ENTREGA' THEN
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR e.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Entrega inexistente ou estornada.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND estorno_id IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro as devoluções ativas.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id IS NULL AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(e.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND (o.entrega_id=e.id OR o.criado_em>=e.criado_em)) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 ELSE
  SELECT * INTO d FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR d.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Devolução inexistente ou estornada.';END IF;
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=d.entrega_id AND estorno_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Entrega original indisponível.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(d.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c JOIN ew_financeiro_interna.ferramentas_entregas t ON t.empresa_id=c.empresa_id AND t.id=c.entrega_id WHERE c.empresa_id=p_empresa_id AND c.item_id=ANY(ids) AND t.numero>e.numero AND NOT c.cancelada) THEN RAISE EXCEPTION 'Item já movimentado em entrega posterior.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND o.devolucao_id IS DISTINCT FROM d.id AND o.criado_em>=d.criado_em) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_estornos(empresa_id,id,tipo,romaneio_id,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_romaneio_id,btrim(p_motivo),auth.uid());
 IF p_tipo='ENTREGA' THEN
  UPDATE ew_financeiro_interna.ferramentas_entregas SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=e.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET cancelada=true WHERE empresa_id=p_empresa_id AND entrega_id=e.id;
 ELSE
  UPDATE ew_financeiro_interna.ferramentas_devolucoes SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=d.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=NULL WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id;
 END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_romaneio_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid, p_operacao_id uuid, p_item_id uuid, p_estado text, p_motivo text, p_custo_centavos bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_ocorrencias%ROWTYPE; f ew_financeiro_interna.ferramentas%ROWTYPE; anterior text; entrega uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.ocorrencias');
 IF p_operacao_id IS NULL OR p_item_id IS NULL OR p_estado IS NULL OR p_estado NOT IN ('DISPONIVEL','AVARIA','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA','EXTRAVIO')
 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 OR p_custo_centavos IS NULL OR p_custo_centavos NOT BETWEEN 0 AND 100000000000
 OR (p_custo_centavos>0 AND p_estado<>'DISPONIVEL') THEN RAISE EXCEPTION 'Ocorrência inválida; custo efetivo somente no encerramento.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.item_id,a.estado,a.motivo,a.custo_centavos) IS DISTINCT FROM (p_item_id,p_estado,btrim(p_motivo),p_custo_centavos) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_item_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ferramenta inexistente.';END IF;
 SELECT entrega_id INTO entrega FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=p_item_id AND devolucao_id IS NULL AND NOT cancelada;
 anterior:=ew_financeiro_interna.ferramenta_estado(p_empresa_id,p_item_id);
 IF anterior=p_estado THEN RAISE EXCEPTION 'Estado já registrado.';END IF;
 IF entrega IS NOT NULL AND p_estado IN ('DISPONIVEL','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Registre a devolução física antes de liberar ou enviar para manutenção.';END IF;
 IF anterior='EXTRAVIO' AND p_estado NOT IN ('DISPONIVEL','AVARIA') THEN RAISE EXCEPTION 'Registre a recuperação antes da manutenção.';END IF;
 IF p_custo_centavos>0 AND anterior NOT IN ('MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Custo permitido somente no encerramento da manutenção.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_item_id,p_estado,btrim(p_motivo),p_custo_centavos,entrega,f.local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid, p_operacao_id uuid, p_item_id uuid, p_estado text, p_motivo text, p_custo_centavos bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE g uuid;d date;cod text;nom text;fun text;a bigint;b bigint;c bigint;vida int;
BEGIN
 IF p_tipo='FUNCIONARIO' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 ELSIF p_tipo='FOLHA' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.folha');
 ELSE PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);END IF;
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('FUNCIONARIO','FOLHA','ATIVO') OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 g:=(p_dados->>'galpao_id')::uuid;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=g AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local ativo indisponível.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|CAD_INDUSTRIAL|'||p_operacao_id::text,0));
 d:=(p_dados->>'data')::date;
 IF d IS NULL OR d>(now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Data inválida.';END IF;
 IF p_tipo='FUNCIONARIO' THEN
  cod:=upper(btrim(coalesce(p_dados->>'codigo','')));nom:=btrim(coalesce(p_dados->>'nome',''));fun:=btrim(coalesce(p_dados->>'funcao',''));
  IF length(cod) NOT BETWEEN 1 AND 50 OR length(nom) NOT BETWEEN 2 AND 150 OR length(fun) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Dados de funcionário inválidos.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND matricula=cod AND nome=nom AND funcao=fun AND galpao_id=g AND admissao=d) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.funcionarios_industriais(empresa_id,id,matricula,nome,funcao,galpao_id,admissao,criado_por) VALUES(p_empresa_id,p_operacao_id,cod,nom,fun,g,d,auth.uid());
 ELSIF p_tipo='FOLHA' THEN
  a:=(p_dados->>'salarios')::bigint;b:=(p_dados->>'encargos')::bigint;c:=(p_dados->>'beneficios')::bigint;nom:=btrim(coalesce(p_dados->>'referencia',''));
  IF a IS NULL OR b IS NULL OR c IS NULL OR least(a,b,c)<0 OR greatest(a,b,c)>100000000000000 OR length(nom) NOT BETWEEN 5 AND 300 OR extract(day from d)<>1 THEN RAISE EXCEPTION 'Folha gerencial inválida.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND galpao_id=g AND competencia=d AND salarios=a AND encargos=b AND beneficios=c AND referencia=nom) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.folhas_industriais(empresa_id,id,galpao_id,competencia,salarios,encargos,beneficios,referencia,criado_por) VALUES(p_empresa_id,p_operacao_id,g,d,a,b,c,nom,auth.uid());
 ELSE
  cod:=upper(btrim(coalesce(p_dados->>'codigo','')));nom:=btrim(coalesce(p_dados->>'nome',''));a:=(p_dados->>'valor')::bigint;b:=(p_dados->>'residual')::bigint;vida:=(p_dados->>'vida')::int;
  IF length(cod) NOT BETWEEN 1 AND 50 OR length(nom) NOT BETWEEN 2 AND 150 OR a IS NULL OR b IS NULL OR vida IS NULL OR a NOT BETWEEN 1 AND 100000000000000 OR b NOT BETWEEN 0 AND a OR vida NOT BETWEEN 1 AND 1200 OR extract(day from d)<>1 THEN RAISE EXCEPTION 'Ativo inválido.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND codigo=cod AND descricao=nom AND galpao_id=g AND inicio=d AND valor_centavos=a AND residual_centavos=b AND vida_meses=vida) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.ativos_industriais(empresa_id,id,codigo,descricao,galpao_id,inicio,valor_centavos,residual_centavos,vida_meses,criado_por) VALUES(p_empresa_id,p_operacao_id,cod,nom,g,d,a,b,vida,auth.uid());
 END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_dados jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_estornar_folha(p_empresa_id uuid, p_operacao_id uuid, p_folha_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE f ew_financeiro_interna.folhas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.folha');
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.estornar_folha');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Justificativa inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FOLHA_ESTORNO|'||p_operacao_id::text,0));
 SELECT * INTO f FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND estorno_id=p_operacao_id;
 IF FOUND THEN
  IF f.id IS DISTINCT FROM p_folha_id OR f.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 UPDATE ew_financeiro_interna.folhas_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_folha_id AND estornado_em IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Folha ativa indisponível.';END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_estornar_folha(p_empresa_id uuid, p_operacao_id uuid, p_folha_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.estornar_horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Informe justificativa válida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS_ESTORNO|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND estorno_operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.operacao_id IS DISTINCT FROM p_registro_id OR h.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 UPDATE ew_financeiro_interna.horas_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_operacao_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND operacao_id=p_registro_id AND estornado_em IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registro ativo indisponível.';END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_data IS NULL OR p_data>(now() AT TIME ZONE 'America/Recife')::date OR p_minutos IS NULL OR p_minutos NOT BETWEEN 0 AND 10000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Dados de horas inválidos.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.galpao_id IS DISTINCT FROM p_galpao_id OR h.data_trabalho IS DISTINCT FROM p_data OR h.minutos IS DISTINCT FROM p_minutos OR h.motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_galpao_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local ativo indisponível.';END IF;
 INSERT INTO ew_financeiro_interna.horas_industriais(empresa_id,operacao_id,galpao_id,data_trabalho,minutos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_galpao_id,p_data,p_minutos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 2a2f8651cd52ed3cf4d508b222218a7f1c1fbdb2 database/test_support/20261128_proposta_homologacao_ativos_movimentos.sql
-- Proposta para fixture descartável, após base #200 e operações #201. Não aplicar ao Supabase.
CREATE TABLE ew_financeiro_interna.ativos_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 codigo text NOT NULL,
 descricao text NOT NULL,
 galpao_id uuid NOT NULL,
 inicio date NOT NULL,
 valor_centavos bigint NOT NULL,
 residual_centavos bigint NOT NULL,
 vida_meses integer NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.depreciacoes_industriais (
 empresa_id uuid NOT NULL,
 ativo_id uuid NOT NULL,
 competencia date NOT NULL,
 valor_centavos bigint NOT NULL,
 operacao_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_check CHECK (((residual_centavos >= 0) AND (residual_centavos <= valor_centavos)));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_empresa_id_codigo_key UNIQUE (empresa_id, codigo);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_inicio_check CHECK ((EXTRACT(day FROM inicio) = (1)::numeric));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_valor_centavos_check CHECK ((valor_centavos > 0));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_vida_meses_check CHECK (((vida_meses >= 1) AND (vida_meses <= 1200)));
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_empresa_id_operacao_id_key UNIQUE (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_pkey PRIMARY KEY (empresa_id, ativo_id, competencia);
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_valor_centavos_check CHECK ((valor_centavos >= 0));
ALTER TABLE ew_financeiro_interna.ativos_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ativos_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.depreciacoes_industriais FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_depreciar(p_empresa_id uuid, p_operacao_id uuid, p_ativo_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ativos_industriais%ROWTYPE;v ew_financeiro_interna.depreciacoes_industriais%ROWTYPE;n int;val bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|DEPRECIACAO|'||p_operacao_id::text,0));
 SELECT * INTO v FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF v.ativo_id IS DISTINCT FROM p_ativo_id OR v.competencia IS DISTINCT FROM p_competencia THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'valor_centavos',v.valor_centavos);
 END IF;
 SELECT * INTO a FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_ativo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ativo indisponível.';END IF;
 n:=(extract(year from p_competencia)::int-extract(year from a.inicio)::int)*12+extract(month from p_competencia)::int-extract(month from a.inicio)::int+1;
 IF n NOT BETWEEN 1 AND a.vida_meses THEN RAISE EXCEPTION 'Competência fora da vida útil.';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND ativo_id=a.id AND competencia<p_competencia)<>n-1 THEN RAISE EXCEPTION 'Registre as competências anteriores primeiro.';END IF;
 val:=round((a.valor_centavos-a.residual_centavos)::numeric*n/a.vida_meses)-round((a.valor_centavos-a.residual_centavos)::numeric*(n-1)/a.vida_meses);
 INSERT INTO ew_financeiro_interna.depreciacoes_industriais(empresa_id,ativo_id,competencia,valor_centavos,operacao_id,criado_por) VALUES(p_empresa_id,a.id,p_competencia,val,p_operacao_id,auth.uid());
 RETURN jsonb_build_object('repetido',false,'valor_centavos',val);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_depreciar(p_empresa_id uuid, p_operacao_id uuid, p_ativo_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_movimentar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_entidade_id uuid, p_evento text, p_data date, p_destino_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE m ew_financeiro_interna.movimentacoes_industriais%ROWTYPE;g uuid;inicio date;
BEGIN
 IF p_tipo='FUNCIONARIO' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 ELSE PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);END IF;
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('FUNCIONARIO','ATIVO') OR p_evento IS NULL OR p_evento NOT IN ('TRANSFERENCIA','DESLIGAMENTO') OR p_data IS NULL OR p_data>(now() AT TIME ZONE 'America/Recife')::date OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Movimentação inválida.';END IF;
 IF p_tipo='ATIVO' AND (p_evento<>'TRANSFERENCIA' OR extract(day from p_data)<>1) THEN RAISE EXCEPTION 'Transferência patrimonial somente no primeiro dia da competência.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MOV_INDUSTRIAL|'||p_operacao_id::text,0));
 SELECT * INTO m FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF m.tipo IS DISTINCT FROM p_tipo OR m.entidade_id IS DISTINCT FROM p_entidade_id OR m.evento IS DISTINCT FROM p_evento OR m.data_evento IS DISTINCT FROM p_data OR m.destino_id IS DISTINCT FROM p_destino_id OR m.motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 IF p_tipo='FUNCIONARIO' THEN
  SELECT galpao_id,admissao INTO g,inicio FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_entidade_id FOR UPDATE;
 ELSE
  SELECT a.galpao_id,a.inicio INTO g,inicio FROM ew_financeiro_interna.ativos_industriais a WHERE a.empresa_id=p_empresa_id AND a.id=p_entidade_id FOR UPDATE;
 END IF;
 IF NOT FOUND OR p_data<inicio THEN RAISE EXCEPTION 'Cadastro ou data indisponível.';END IF;
 SELECT * INTO m FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND tipo=p_tipo AND entidade_id=p_entidade_id ORDER BY data_evento DESC LIMIT 1;
 IF FOUND THEN
  IF m.evento='DESLIGAMENTO' OR p_data<=m.data_evento THEN RAISE EXCEPTION 'Histórico encerrado ou data fora de sequência.';END IF;
  g:=m.destino_id;
 END IF;
 IF p_tipo='ATIVO' AND EXISTS(SELECT 1 FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND ativo_id=p_entidade_id AND competencia>=p_data) THEN RAISE EXCEPTION 'Competência já depreciada; não é permitido alterar seu local histórico.';END IF;
 IF p_evento='TRANSFERENCIA' THEN
  IF p_destino_id IS NULL OR p_destino_id=g THEN RAISE EXCEPTION 'Escolha outro local.';END IF;
  PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_destino_id AND ativo FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Destino indisponível.';END IF;
 ELSIF p_destino_id IS NOT NULL THEN RAISE EXCEPTION 'Desligamento não possui destino.';END IF;
 INSERT INTO ew_financeiro_interna.movimentacoes_industriais(empresa_id,operacao_id,tipo,entidade_id,evento,data_evento,origem_id,destino_id,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_entidade_id,p_evento,p_data,g,p_destino_id,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_movimentar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_entidade_id uuid, p_evento text, p_data date, p_destino_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE de00edda5ffc1259df2617f56e2c66d96ae17e8c database/test_support/20261128_proposta_homologacao_conferencia_industrial.sql
-- Proposta de ensaio de integração, sem aplicação ao Supabase. Funções vigentes do catálogo.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_pessoal(p_empresa uuid, p_gravar boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,p_gravar,false);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') THEN RAISE EXCEPTION 'Sem acesso à gestão de pessoal.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_pessoal(p_empresa uuid, p_gravar boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_indicadores_industriais(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE resultado jsonb; financeiro jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.consultar') OR NOT public.ew_pode(p_empresa_id,'relatorios.financeiros') OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') OR NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'Sem permissão para indicadores industriais.';END IF;
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 financeiro:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH docs AS MATERIALIZED (
 SELECT f.* ,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
), linhas AS MATERIALIZED (
 SELECT d.id doc_id,d.obra_id,d.categoria,d.data_faturamento,d.criado_em,i.esquadria_id,round(i.valor_total*100)::bigint cents,
  e.id item_ok,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM docs d JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=d.empresa_id AND i.faturamento_id=d.id
 LEFT JOIN public.esquadrias e ON e.empresa_id=d.empresa_id AND e.obra_id=d.obra_id AND e.id=i.esquadria_id
), docs_ok AS (
 SELECT d.id FROM docs d JOIN linhas l ON l.doc_id=d.id GROUP BY d.id,d.cents
 HAVING sum(l.cents)=d.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
), atrib AS (
 SELECT l.obra_id,l.esquadria_id,l.cents,l.area,
  CASE WHEN a.n>0 AND a.n=a.n_nome AND a.n=a.n_area AND a.n_fabricas=1 AND a.area>=h.area AND h.area>0 THEN a.fabrica ELSE NULL END fabrica
 FROM linhas l JOIN docs_ok k ON k.id=l.doc_id
 LEFT JOIN LATERAL (
  SELECT count(*) n,count(nullif(btrim(ri.fabrica),'')) n_nome,count(DISTINCT nullif(btrim(ri.fabrica),'')) n_fabricas,count(*) FILTER(WHERE ri.area_m2>0) n_area,
   min(nullif(btrim(ri.fabrica),'')) fabrica,coalesce(sum(ri.area_m2),0) area
  FROM public.romaneios r JOIN public.romaneios_itens ri ON ri.romaneio_id=r.id AND ri.natureza='esquadria'
  WHERE r.empresa_id=p_empresa_id AND r.obra_id=l.obra_id AND r.status='emitido' AND r.cancelado_em IS NULL
   AND r.data_saida<=l.data_faturamento AND r.criado_em<=l.criado_em AND ri.esquadria_id=l.esquadria_id
 ) a ON true
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000)),0) area
  FROM public.ew_obra_faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=f.empresa_id AND i.faturamento_id=f.id
  JOIN public.esquadrias e ON e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
  WHERE f.empresa_id=p_empresa_id AND f.obra_id=l.obra_id AND f.categoria=l.categoria AND f.status='emitido' AND f.cancelado_em IS NULL
   AND (f.criado_em,f.id)<=(l.criado_em,l.doc_id) AND i.esquadria_id=l.esquadria_id
 ) h ON true
 WHERE l.categoria='fabricacao'

 ), areas AS (
 SELECT fabrica,sum(area) area_m2,sum(cents)::bigint receita FROM atrib GROUP BY fabrica
 ), movimentos AS MATERIALIZED (
 SELECT m.id,m.liberacao_id,m.lote_id,m.unidade,m.comprimento_mm,p.peso_kg_m,s.peso_unitario_kg,s.base,s.movimento_id IS NOT NULL historico,(s.variacao_id IS NOT DISTINCT FROM m.variacao_id AND s.unidade IS NOT DISTINCT FROM m.unidade AND s.comprimento_mm IS NOT DISTINCT FROM m.comprimento_mm AND s.quantidade_original=-m.quantidade_delta) consistente,
 CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL THEN nullif(btrim(l.fabrica),'')
 WHEN m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL THEN nullif(btrim(b.fabrica),'') ELSE NULL END fabrica,
 -m.quantidade_delta-coalesce(z.qtd,0) qtd
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN ew_compras_interna.pesos_consumo s ON s.empresa_id=m.empresa_id AND s.movimento_id=m.id
 LEFT JOIN public.ew_materiais_variacoes v ON v.empresa_id=m.empresa_id AND v.id=m.variacao_id
 LEFT JOIN public.ew_perfis p ON p.empresa_id=v.empresa_id AND p.id=v.perfil_id
 LEFT JOIN public.liberacoes_corte l ON l.id=m.liberacao_id
 LEFT JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=m.empresa_id AND e.obra_id=m.obra_id
 LEFT JOIN public.ew_liberacoes_lotes b ON b.id=m.lote_id AND b.empresa_id=m.empresa_id AND b.obra_id=m.obra_id
 LEFT JOIN LATERAL (
 SELECT sum(CASE WHEN ep.qtd IS NOT NULL THEN ep.qtd ELSE x.quantidade_delta END) qtd
 FROM public.ew_estoque_obras_movimentos x
 LEFT JOIN LATERAL(SELECT sum(p.quantidade) qtd FROM public.ew_estornos_parcelas p WHERE p.empresa_id=m.empresa_id AND p.movimento_original_id=m.id AND p.movimento_estorno_id=x.id) ep ON true
 WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0 AND (x.estorno_de_id=m.id OR ep.qtd IS NOT NULL)
 ) z ON true
 WHERE m.empresa_id=p_empresa_id AND (s.tipo='PERFIL' OR (s.movimento_id IS NULL AND v.tipo='perfil')) AND m.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND m.quantidade_delta<0 AND (m.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN p_inicio AND p_fim
 ), pesos AS (
 SELECT *, CASE WHEN historico THEN CASE WHEN consistente AND qtd>0 THEN qtd*peso_unitario_kg ELSE NULL END WHEN qtd>0 AND unidade='KG' THEN qtd WHEN qtd>0 AND unidade='BARRA' AND comprimento_mm>0 AND peso_kg_m>0 THEN qtd*comprimento_mm*peso_kg_m/1000 WHEN qtd>0 AND unidade IN ('M','MT') AND peso_kg_m>0 THEN qtd*peso_kg_m ELSE NULL END kg
 FROM movimentos WHERE qtd<>0
 ), por_fabrica AS (
 SELECT fabrica,coalesce(sum(kg) FILTER(WHERE unidade='KG'),0) kg_registrado,
 coalesce(sum(kg) FILTER(WHERE unidade<>'KG' AND NOT historico),0) kg_estimado,
 coalesce(sum(kg) FILTER(WHERE unidade<>'KG' AND historico),0) kg_historico,
 count(*) FILTER(WHERE kg IS NULL) peso_pendente,count(*) FILTER(WHERE kg IS NOT NULL) peso_com_base
 FROM pesos GROUP BY fabrica
 ), fin AS (
 SELECT * FROM jsonb_to_recordset(financeiro->'fabrica') x(fabrica text,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)
 ), chaves AS (SELECT fabrica FROM areas UNION SELECT fabrica FROM por_fabrica UNION SELECT fabrica FROM fin)
 SELECT jsonb_build_object('fabrica',coalesce(jsonb_agg(jsonb_build_object('fabrica',k.fabrica,'receita_centavos',coalesce(f.receita_centavos,0),'material_centavos',coalesce(f.material_centavos,0),'rateio_centavos',coalesce(f.rateio_centavos,0),'area_m2',CASE WHEN k.fabrica IS NOT NULL AND a.receita=f.receita_centavos AND a.area_m2>0 THEN a.area_m2 ELSE NULL END,'kg_registrado',coalesce(p.kg_registrado,0),'kg_estimado',coalesce(p.kg_estimado,0),'kg_historico',coalesce(p.kg_historico,0),'peso_pendente',coalesce(p.peso_pendente,0),'peso_com_base',coalesce(p.peso_com_base,0)) ORDER BY k.fabrica NULLS LAST),'[]'::jsonb),
 'peso_pendente',coalesce(sum(p.peso_pendente),0)) INTO resultado
 FROM chaves k LEFT JOIN fin f ON f.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN areas a ON a.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN por_fabrica p ON p.fabrica IS NOT DISTINCT FROM k.fabrica;
 RETURN resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_indicadores_industriais(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_conferencia_mes(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE fim date;r jsonb;ind jsonb;rateio jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(p_empresa_id,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 fim:=(p_competencia+interval '1 month - 1 day')::date;
 ind:=public.ew_indicadores_industriais(p_empresa_id,p_competencia,fim);
 rateio:=public.ew_rateio_industrial_consultar(p_empresa_id,p_competencia,fim);
 WITH custos AS(
 SELECT fabrica,receita_centavos,material_centavos,rateio_centavos,area_m2
 FROM jsonb_to_recordset(ind->'fabrica') z(fabrica text,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint,area_m2 numeric)
 ), folha AS(
 SELECT g.nome fabrica,sum(f.salarios+f.encargos+f.beneficios) total,count(*) n
 FROM ew_financeiro_interna.folhas_industriais f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.galpao_id WHERE f.empresa_id=p_empresa_id AND f.competencia=p_competencia AND f.estornado_em IS NULL GROUP BY g.nome
 ), ativos AS(
 SELECT g.nome fabrica,a.id,d.valor_centavos,d.ativo_id IS NULL pendente
 FROM ew_financeiro_interna.ativos_industriais a
 LEFT JOIN LATERAL(SELECT destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=a.empresa_id AND m.tipo='ATIVO' AND m.entidade_id=a.id AND m.data_evento<=p_competencia ORDER BY data_evento DESC LIMIT 1)m ON true
 LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=a.empresa_id AND g.id=coalesce(m.destino_id,a.galpao_id)
 LEFT JOIN ew_financeiro_interna.depreciacoes_industriais d ON d.empresa_id=a.empresa_id AND d.ativo_id=a.id AND d.competencia=p_competencia
 WHERE a.empresa_id=p_empresa_id AND p_competencia>=a.inicio AND p_competencia<a.inicio+make_interval(months=>a.vida_meses)
 ), dep AS(
 SELECT fabrica,coalesce(sum(valor_centavos),0) total,count(*) FILTER(WHERE pendente) pendencias,count(*) ativos FROM ativos GROUP BY fabrica
 ), mao AS(
 SELECT fabrica,sum(valor_centavos) total FROM jsonb_to_recordset(rateio->'rateios') z(fabrica text,valor_centavos bigint,classe text,valido boolean) WHERE classe='CUSTO_MAO_OBRA' AND valido GROUP BY fabrica
 ), manut AS(
 SELECT g.nome fabrica,sum(o.custo_centavos) total,count(*) n
 FROM ew_financeiro_interna.ferramentas_ocorrencias o LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((fim+1)::timestamp AT TIME ZONE 'America/Recife')
 GROUP BY g.nome
 ), chaves AS(SELECT fabrica FROM custos UNION SELECT fabrica FROM folha UNION SELECT fabrica FROM dep UNION SELECT fabrica FROM mao UNION SELECT fabrica FROM manut)
 SELECT jsonb_build_object('competencia',p_competencia,'mes_encerrado',fim<(now() AT TIME ZONE 'America/Recife')::date,
 'rateio_pendente_centavos',(rateio->>'industrial_classificado_centavos')::numeric-(rateio->>'rateado_centavos')::numeric,
 'rateios_pendentes',rateio->'rateios_pendentes',
 'fabrica',coalesce(jsonb_agg(jsonb_build_object('fabrica',k.fabrica,'receita_centavos',coalesce(c.receita_centavos,0),'material_centavos',coalesce(c.material_centavos,0),'rateio_centavos',coalesce(c.rateio_centavos,0),'area_m2',c.area_m2,'folha_centavos',f.total,'folhas',coalesce(f.n,0),'mao_obra_rateada_centavos',coalesce(m.total,0),'diferenca_folha_centavos',CASE WHEN f.n=1 THEN f.total-coalesce(m.total,0) END,'depreciacao_centavos',coalesce(d.total,0),'ativos',coalesce(d.ativos,0),'depreciacoes_pendentes',coalesce(d.pendencias,0),'manutencao_informada_centavos',coalesce(mt.total,0),'manutencoes_com_custo',coalesce(mt.n,0)) ORDER BY k.fabrica NULLS LAST),'[]'::jsonb)) INTO r
 FROM chaves k LEFT JOIN custos c ON c.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN folha f ON f.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN dep d ON d.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN mao m ON m.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN manut mt ON mt.fabrica IS NOT DISTINCT FROM k.fabrica;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_conferencia_mes(p_empresa_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_horas_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 WITH h AS MATERIALIZED(SELECT h.*,g.nome FROM ew_financeiro_interna.horas_industriais h LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=h.empresa_id AND g.id=h.galpao_id WHERE h.empresa_id=p_empresa_id AND h.data_trabalho BETWEEN p_inicio AND p_fim),
 totais AS(SELECT galpao_id,nome,sum(minutos) minutos,count(*) dias_informados FROM h WHERE estornado_em IS NULL GROUP BY galpao_id,nome)
 SELECT jsonb_build_object('total',(SELECT count(*) FROM h),'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.data_trabalho DESC,x.operacao_id) FROM (SELECT operacao_id,galpao_id,nome,data_trabalho,minutos,motivo,estornado_em,estorno_motivo FROM h ORDER BY (estornado_em IS NOT NULL),data_trabalho DESC,operacao_id LIMIT 500)x),'[]'::jsonb),
 'totais',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY nome,galpao_id) FROM totais t),'[]'::jsonb)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_horas_consultar(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;

-- Negar execução de toda função nova por padrão, inclusive grants implícitos do Supabase.
DO $acl$
DECLARE f record;
BEGIN
 FOR f IN SELECT p.oid::regprocedure AS assinatura FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna','ew_financeiro_interna') AND NOT EXISTS(SELECT 1 FROM pg_temp.ew_piloto_funcoes_antes a WHERE a.oid=p.oid)
 LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',f.assinatura);END LOOP;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ew_financeiro_interna' AND c.relkind='r' AND NOT c.relrowsecurity) THEN RAISE EXCEPTION 'Tabela privada sem RLS';END IF;
END $acl$;
