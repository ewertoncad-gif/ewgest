-- EWGEST — Integração OMIE via planilhas oficiais (proposta versionada; NÃO aplicada em produção).
-- Política de privacidade (revisão PR #238):
--   NENHUM dado sensível (CNPJ/CPF, razão social, endereço, telefone, e-mail ou conta bancária/corrente)
--   é persistido no Supabase. Esses campos são preenchidos manualmente na exportação ou via Planilha
--   Complementar Simplificada (.xlsx) exclusivamente em memória da sessão.
-- Persiste apenas:
--   1. Permissões (omie.consultar, omie.configurar, omie.exportar)
--   2. Parâmetros técnicos não sensíveis da empresa (NCM, CFOP, local de estoque, categorias, códigos fiscais de serviço)
--   3. Equivalências técnicas EWGEST ↔ OMIE
--   4. Trilha imutável de auditoria das exportações (contadores e hash técnico, sem dados pessoais/fiscais)

BEGIN;

-- 1. Catálogo de permissões (AGENTS.md §6.1)
INSERT INTO public.ew_permissoes_catalogo(chave, grupo, descricao, ordem) VALUES
 ('omie.consultar',  'Integrações', 'Consultar diagnóstico, equivalências e prévia de planilhas OMIE por obra', 10),
 ('omie.configurar', 'Integrações', 'Configurar parâmetros técnicos não sensíveis e equivalências OMIE', 20),
 ('omie.exportar',   'Integrações', 'Gerar planilhas oficiais de importação OMIE por obra e registrar log', 30)
ON CONFLICT (chave) DO NOTHING;

-- Provisiona valores iniciais para todas as empresas sem sobrescrever escolhas anteriores.
-- Nível 01 protegido (sempre true); nível 08 desmarcado por padrão; níveis 02 e 05 habilitados conforme perfil.
INSERT INTO public.ew_niveis_permissoes(empresa_id, nivel, chave, permitido)
SELECT n.empresa_id, n.nivel, c.chave,
 (n.nivel = 1)
 OR (n.nivel = 2 AND c.chave IN ('omie.consultar', 'omie.configurar', 'omie.exportar'))
 OR (n.nivel = 5 AND c.chave IN ('omie.consultar', 'omie.exportar'))
FROM public.ew_niveis_acesso n
CROSS JOIN public.ew_permissoes_catalogo c
WHERE c.chave IN ('omie.consultar', 'omie.configurar', 'omie.exportar')
ON CONFLICT (empresa_id, nivel, chave) DO NOTHING;

-- 2. Parâmetros técnicos padrão OMIE por empresa (SEM conta corrente, SEM CNPJ/CPF, SEM dados pessoais)
CREATE TABLE IF NOT EXISTS public.ew_omie_config_empresa (
 empresa_id uuid PRIMARY KEY REFERENCES public.empresas(id) ON DELETE CASCADE,
 local_estoque_padrao text NOT NULL DEFAULT '',
 categoria_venda_padrao text NOT NULL DEFAULT '',
 categoria_remessa_padrao text NOT NULL DEFAULT '',
 categoria_servico_padrao text NOT NULL DEFAULT '',
 categoria_compra_padrao text NOT NULL DEFAULT '',
 categoria_despesa_padrao text NOT NULL DEFAULT '',
 codigo_produto_fabricacao text NOT NULL DEFAULT '',
 codigo_produto_instalacao text NOT NULL DEFAULT '',
 ncm_esquadria_padrao text NOT NULL DEFAULT '76101000',
 origem_mercadoria_padrao text NOT NULL DEFAULT '0 - Nacional',
 cfop_venda_interna text NOT NULL DEFAULT '',
 cfop_venda_interestadual text NOT NULL DEFAULT '',
 cfop_remessa text NOT NULL DEFAULT '',
 tributacao_servico_padrao text NOT NULL DEFAULT 'Exigível',
 codigo_servico_lc116_padrao text NOT NULL DEFAULT '',
 codigo_servico_municipal_padrao text NOT NULL DEFAULT '',
 unidade_padrao text NOT NULL DEFAULT 'UN',
 parcelas_padrao smallint NOT NULL DEFAULT 1 CHECK (parcelas_padrao BETWEEN 1 AND 60),
 prazo_vencimento_dias smallint NOT NULL DEFAULT 30 CHECK (prazo_vencimento_dias BETWEEN 0 AND 365),
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now()
);

-- 3. Tabela genérica de equivalências técnicas EWGEST ↔ OMIE por empresa
CREATE TABLE IF NOT EXISTS public.ew_omie_equivalencias (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 tipo text NOT NULL CHECK (tipo IN (
  'categoria_faturamento',
  'categoria_despesa',
  'empresa_faturamento',
  'local_estoque',
  'tipologia_produto',
  'unidade_medida'
 )),
 chave_ewgest text NOT NULL CHECK (char_length(btrim(chave_ewgest)) BETWEEN 1 AND 160),
 valor_omie text NOT NULL DEFAULT '',
 codigo_omie text NOT NULL DEFAULT '',
 ncm text NOT NULL DEFAULT '',
 unidade_omie text NOT NULL DEFAULT '',
 observacao text NOT NULL DEFAULT '',
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 UNIQUE (empresa_id, tipo, chave_ewgest)
);

-- 4. Trilha imutável de auditoria das exportações OMIE (inclui ordem_servico / Omie_Ordens_Servico_v1_3_2.xlsx)
CREATE TABLE IF NOT EXISTS public.ew_omie_exportacoes_log (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 operacao_id uuid NOT NULL,
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
 tipo_planilha text NOT NULL CHECK (tipo_planilha IN (
  'pedido_venda',
  'remessa_produto',
  'contas_receber',
  'contas_pagar',
  'clientes_fornecedores',
  'produtos',
  'ordem_servico'
 )),
 modo_geracao text NOT NULL CHECK (modo_geracao IN ('modelo_oficial', 'conferencia')),
 arquivo_nome text NOT NULL,
 linhas_geradas integer NOT NULL CHECK (linhas_geradas >= 0),
 valor_total_centavos bigint NOT NULL DEFAULT 0,
 hash_lote text NOT NULL DEFAULT '',
 resumo jsonb NOT NULL DEFAULT '{}'::jsonb,
 exportado_por uuid NOT NULL,
 exportado_em timestamptz NOT NULL DEFAULT now(),
 UNIQUE (empresa_id, operacao_id)
);

CREATE INDEX IF NOT EXISTS idx_ew_omie_exportacoes_obra
 ON public.ew_omie_exportacoes_log(empresa_id, obra_id, exportado_em DESC);

-- 5. RLS (isolamento estrito por empresa; escrita exclusivamente via RPCs SECURITY DEFINER)
ALTER TABLE public.ew_omie_config_empresa ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_equivalencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_exportacoes_log ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON
 public.ew_omie_config_empresa,
 public.ew_omie_equivalencias,
 public.ew_omie_exportacoes_log
FROM PUBLIC, anon, authenticated;

-- 6. RPC de consulta (retorna somente parâmetros técnicos, equivalências e histórico técnico)
CREATE OR REPLACE FUNCTION public.ew_omie_consultar(
 p_empresa_id uuid,
 p_obra_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid := auth.uid();
 v_cfg jsonb;
 v_eq jsonb;
 v_logs jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_empresa_id IS NULL THEN
  RAISE EXCEPTION 'Empresa obrigatória.' USING ERRCODE = '42501';
 END IF;
 IF NOT COALESCE(public.ew_pode(p_empresa_id, 'omie.consultar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.consultar' USING ERRCODE = '42501';
 END IF;

 IF p_obra_id IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM public.obras o
  WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id
 ) THEN
  RAISE EXCEPTION 'Obra não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 SELECT COALESCE(to_jsonb(c), '{}'::jsonb) INTO v_cfg
 FROM public.ew_omie_config_empresa c
 WHERE c.empresa_id = p_empresa_id;

 IF p_obra_id IS NOT NULL THEN
  SELECT COALESCE(jsonb_agg(to_jsonb(l) ORDER BY l.exportado_em DESC), '[]'::jsonb) INTO v_logs
  FROM (
   SELECT id, operacao_id, obra_id, tipo_planilha, modo_geracao, arquivo_nome,
          linhas_geradas, valor_total_centavos, hash_lote, resumo, exportado_por, exportado_em
   FROM public.ew_omie_exportacoes_log
   WHERE empresa_id = p_empresa_id AND obra_id = p_obra_id
   ORDER BY exportado_em DESC
   LIMIT 50
  ) l;
 ELSE
  v_logs := '[]'::jsonb;
 END IF;

 SELECT COALESCE(jsonb_agg(to_jsonb(eq) ORDER BY eq.tipo, eq.chave_ewgest), '[]'::jsonb) INTO v_eq
 FROM public.ew_omie_equivalencias eq
 WHERE eq.empresa_id = p_empresa_id;

 RETURN jsonb_build_object(
  'config_empresa', COALESCE(v_cfg, '{}'::jsonb),
  'equivalencias', COALESCE(v_eq, '[]'::jsonb),
  'exportacoes', COALESCE(v_logs, '[]'::jsonb)
 );
END;
$function$;

-- 7. RPC para salvar parâmetros técnicos padrão OMIE da empresa (sem dados sensíveis)
CREATE OR REPLACE FUNCTION public.ew_omie_salvar_config_empresa(
 p_empresa_id uuid,
 p_config jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid := auth.uid();
 v_parcelas integer;
 v_prazo integer;
 v_row public.ew_omie_config_empresa%ROWTYPE;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_empresa_id IS NULL THEN
  RAISE EXCEPTION 'Empresa obrigatória.' USING ERRCODE = '42501';
 END IF;
 IF NOT COALESCE(public.ew_pode(p_empresa_id, 'omie.configurar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.configurar' USING ERRCODE = '42501';
 END IF;

 v_parcelas := LEAST(GREATEST(COALESCE(NULLIF(btrim(p_config->>'parcelas_padrao'), '')::integer, 1), 1), 60);
 v_prazo := LEAST(GREATEST(COALESCE(NULLIF(btrim(p_config->>'prazo_vencimento_dias'), '')::integer, 30), 0), 365);

 INSERT INTO public.ew_omie_config_empresa(
  empresa_id,
  local_estoque_padrao,
  categoria_venda_padrao,
  categoria_remessa_padrao,
  categoria_servico_padrao,
  categoria_compra_padrao,
  categoria_despesa_padrao,
  codigo_produto_fabricacao,
  codigo_produto_instalacao,
  ncm_esquadria_padrao,
  origem_mercadoria_padrao,
  cfop_venda_interna,
  cfop_venda_interestadual,
  cfop_remessa,
  tributacao_servico_padrao,
  codigo_servico_lc116_padrao,
  codigo_servico_municipal_padrao,
  unidade_padrao,
  parcelas_padrao,
  prazo_vencimento_dias,
  atualizado_por,
  atualizado_em
 ) VALUES (
  p_empresa_id,
  left(btrim(COALESCE(p_config->>'local_estoque_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'categoria_venda_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'categoria_remessa_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'categoria_servico_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'categoria_compra_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'categoria_despesa_padrao', '')), 120),
  left(btrim(COALESCE(p_config->>'codigo_produto_fabricacao', '')), 60),
  left(btrim(COALESCE(p_config->>'codigo_produto_instalacao', '')), 60),
  left(btrim(COALESCE(NULLIF(p_config->>'ncm_esquadria_padrao', ''), '76101000')), 16),
  left(btrim(COALESCE(NULLIF(p_config->>'origem_mercadoria_padrao', ''), '0 - Nacional')), 60),
  left(btrim(COALESCE(p_config->>'cfop_venda_interna', '')), 12),
  left(btrim(COALESCE(p_config->>'cfop_venda_interestadual', '')), 12),
  left(btrim(COALESCE(p_config->>'cfop_remessa', '')), 12),
  left(btrim(COALESCE(NULLIF(p_config->>'tributacao_servico_padrao', ''), 'Exigível')), 80),
  left(btrim(COALESCE(p_config->>'codigo_servico_lc116_padrao', '')), 30),
  left(btrim(COALESCE(p_config->>'codigo_servico_municipal_padrao', '')), 40),
  left(btrim(COALESCE(NULLIF(p_config->>'unidade_padrao', ''), 'UN')), 12),
  v_parcelas::smallint,
  v_prazo::smallint,
  v_uid,
  now()
 )
 ON CONFLICT (empresa_id) DO UPDATE SET
  local_estoque_padrao = EXCLUDED.local_estoque_padrao,
  categoria_venda_padrao = EXCLUDED.categoria_venda_padrao,
  categoria_remessa_padrao = EXCLUDED.categoria_remessa_padrao,
  categoria_servico_padrao = EXCLUDED.categoria_servico_padrao,
  categoria_compra_padrao = EXCLUDED.categoria_compra_padrao,
  categoria_despesa_padrao = EXCLUDED.categoria_despesa_padrao,
  codigo_produto_fabricacao = EXCLUDED.codigo_produto_fabricacao,
  codigo_produto_instalacao = EXCLUDED.codigo_produto_instalacao,
  ncm_esquadria_padrao = EXCLUDED.ncm_esquadria_padrao,
  origem_mercadoria_padrao = EXCLUDED.origem_mercadoria_padrao,
  cfop_venda_interna = EXCLUDED.cfop_venda_interna,
  cfop_venda_interestadual = EXCLUDED.cfop_venda_interestadual,
  cfop_remessa = EXCLUDED.cfop_remessa,
  tributacao_servico_padrao = EXCLUDED.tributacao_servico_padrao,
  codigo_servico_lc116_padrao = EXCLUDED.codigo_servico_lc116_padrao,
  codigo_servico_municipal_padrao = EXCLUDED.codigo_servico_municipal_padrao,
  unidade_padrao = EXCLUDED.unidade_padrao,
  parcelas_padrao = EXCLUDED.parcelas_padrao,
  prazo_vencimento_dias = EXCLUDED.prazo_vencimento_dias,
  atualizado_por = v_uid,
  atualizado_em = now()
 RETURNING * INTO v_row;

 RETURN to_jsonb(v_row);
END;
$function$;

-- 8. RPC para salvar equivalências técnicas EWGEST ↔ OMIE (ignora dados sensíveis)
CREATE OR REPLACE FUNCTION public.ew_omie_salvar_equivalencias(
 p_empresa_id uuid,
 p_equivalencias jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid := auth.uid();
 v_item jsonb;
 v_tipo text;
 v_chave text;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_empresa_id IS NULL THEN
  RAISE EXCEPTION 'Empresa obrigatória.' USING ERRCODE = '42501';
 END IF;
 IF NOT COALESCE(public.ew_pode(p_empresa_id, 'omie.configurar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.configurar' USING ERRCODE = '42501';
 END IF;

 IF p_equivalencias IS NOT NULL AND jsonb_typeof(p_equivalencias) = 'array' THEN
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_equivalencias) LOOP
   v_tipo := btrim(COALESCE(v_item->>'tipo', ''));
   v_chave := left(btrim(COALESCE(v_item->>'chave_ewgest', '')), 160);
   IF v_tipo NOT IN (
    'categoria_faturamento', 'categoria_despesa', 'empresa_faturamento',
    'local_estoque', 'tipologia_produto', 'unidade_medida'
   ) OR v_chave = '' THEN
    CONTINUE;
   END IF;

   INSERT INTO public.ew_omie_equivalencias(
    empresa_id, tipo, chave_ewgest, valor_omie, codigo_omie, ncm, unidade_omie, observacao,
    atualizado_por, atualizado_em
   ) VALUES (
    p_empresa_id,
    v_tipo,
    v_chave,
    left(btrim(COALESCE(v_item->>'valor_omie', '')), 160),
    left(btrim(COALESCE(v_item->>'codigo_omie', '')), 80),
    left(btrim(COALESCE(v_item->>'ncm', '')), 16),
    left(btrim(COALESCE(v_item->>'unidade_omie', '')), 16),
    left(btrim(COALESCE(v_item->>'observacao', '')), 240),
    v_uid,
    now()
   )
   ON CONFLICT (empresa_id, tipo, chave_ewgest) DO UPDATE SET
    valor_omie = EXCLUDED.valor_omie,
    codigo_omie = EXCLUDED.codigo_omie,
    ncm = EXCLUDED.ncm,
    unidade_omie = EXCLUDED.unidade_omie,
    observacao = EXCLUDED.observacao,
    atualizado_por = v_uid,
    atualizado_em = now();
  END LOOP;
 END IF;

 RETURN public.ew_omie_consultar(p_empresa_id, NULL);
END;
$function$;

-- 9. RPC idempotente para registrar auditoria técnica de exportação OMIE
CREATE OR REPLACE FUNCTION public.ew_omie_registrar_exportacao(
 p_empresa_id uuid,
 p_obra_id uuid,
 p_operacao_id uuid,
 p_tipo_planilha text,
 p_modo_geracao text,
 p_arquivo_nome text,
 p_linhas_geradas integer,
 p_valor_total_centavos bigint DEFAULT 0,
 p_hash_lote text DEFAULT '',
 p_resumo jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid := auth.uid();
 v_row public.ew_omie_exportacoes_log%ROWTYPE;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_empresa_id IS NULL OR p_obra_id IS NULL OR p_operacao_id IS NULL THEN
  RAISE EXCEPTION 'Empresa, obra e operacao_id são obrigatórios.' USING ERRCODE = '22023';
 END IF;
 IF NOT COALESCE(public.ew_pode(p_empresa_id, 'omie.exportar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.exportar' USING ERRCODE = '42501';
 END IF;
 IF NOT EXISTS (
  SELECT 1 FROM public.obras o
  WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id AND o.arquivada_em IS NULL
 ) THEN
  RAISE EXCEPTION 'Obra ativa não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 INSERT INTO public.ew_omie_exportacoes_log(
  operacao_id, empresa_id, obra_id, tipo_planilha, modo_geracao,
  arquivo_nome, linhas_geradas, valor_total_centavos, hash_lote, resumo,
  exportado_por, exportado_em
 ) VALUES (
  p_operacao_id,
  p_empresa_id,
  p_obra_id,
  p_tipo_planilha,
  p_modo_geracao,
  left(btrim(COALESCE(p_arquivo_nome, 'exportacao_omie.xlsx')), 200),
  GREATEST(COALESCE(p_linhas_geradas, 0), 0),
  COALESCE(p_valor_total_centavos, 0),
  left(btrim(COALESCE(p_hash_lote, '')), 128),
  jsonb_build_object(
   'linhas', GREATEST(COALESCE(p_linhas_geradas, 0), 0),
   'modo', p_modo_geracao
  ),
  v_uid,
  now()
 )
 ON CONFLICT (empresa_id, operacao_id) DO NOTHING
 RETURNING * INTO v_row;

 IF v_row.id IS NULL THEN
  SELECT * INTO v_row
  FROM public.ew_omie_exportacoes_log
  WHERE empresa_id = p_empresa_id AND operacao_id = p_operacao_id;
 END IF;

 RETURN to_jsonb(v_row);
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_omie_consultar(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_salvar_config_empresa(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_salvar_equivalencias(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_registrar_exportacao(uuid, uuid, uuid, text, text, text, integer, bigint, text, jsonb) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.ew_omie_consultar(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_salvar_config_empresa(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_salvar_equivalencias(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_registrar_exportacao(uuid, uuid, uuid, text, text, text, integer, bigint, text, jsonb) TO authenticated;

COMMIT;
