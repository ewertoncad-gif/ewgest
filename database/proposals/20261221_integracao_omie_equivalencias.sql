-- EWGEST — Integração OMIE via planilhas oficiais (proposta versionada; NÃO aplicada em produção).
-- Cria flags de permissão (níveis 01–08), tabelas isoladas de parâmetros/equivalências/auditoria
-- por empresa/obra/fornecedor e RPCs SECURITY DEFINER com isolamento estrito por empresa.
-- Não altera nenhuma tabela operacional existente do EWGEST.

BEGIN;

-- 1. Catálogo de permissões (AGENTS.md §6.1)
INSERT INTO public.ew_permissoes_catalogo(chave, grupo, descricao, ordem) VALUES
 ('omie.consultar',  'Integrações', 'Consultar diagnóstico, equivalências e prévia de planilhas OMIE por obra', 10),
 ('omie.configurar', 'Integrações', 'Configurar parâmetros fiscais, dados de cliente/fornecedor e equivalências OMIE', 20),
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

-- 2. Parâmetros padrão OMIE por empresa
CREATE TABLE IF NOT EXISTS public.ew_omie_config_empresa (
 empresa_id uuid PRIMARY KEY REFERENCES public.empresas(id) ON DELETE CASCADE,
 conta_corrente_padrao text NOT NULL DEFAULT '',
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
 unidade_padrao text NOT NULL DEFAULT 'UN',
 parcelas_padrao smallint NOT NULL DEFAULT 1 CHECK (parcelas_padrao BETWEEN 1 AND 60),
 prazo_vencimento_dias smallint NOT NULL DEFAULT 30 CHECK (prazo_vencimento_dias BETWEEN 0 AND 365),
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now()
);

-- 3. Dados fiscais e cadastrais complementares do cliente da obra para o OMIE
CREATE TABLE IF NOT EXISTS public.ew_omie_obras_dados (
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
 cliente_cnpj_cpf text NOT NULL DEFAULT '',
 cliente_razao_social text NOT NULL DEFAULT '',
 cliente_nome_fantasia text NOT NULL DEFAULT '',
 cliente_ie text NOT NULL DEFAULT '',
 cliente_email text NOT NULL DEFAULT '',
 cliente_telefone text NOT NULL DEFAULT '',
 cliente_cep text NOT NULL DEFAULT '',
 cliente_endereco text NOT NULL DEFAULT '',
 cliente_numero text NOT NULL DEFAULT '',
 cliente_bairro text NOT NULL DEFAULT '',
 cliente_cidade text NOT NULL DEFAULT '',
 cliente_uf text NOT NULL DEFAULT '',
 omie_projeto_nome text NOT NULL DEFAULT '',
 omie_departamento text NOT NULL DEFAULT '',
 omie_categoria_venda text NOT NULL DEFAULT '',
 omie_conta_corrente text NOT NULL DEFAULT '',
 omie_vendedor text NOT NULL DEFAULT '',
 omie_parcelas smallint CHECK (omie_parcelas IS NULL OR omie_parcelas BETWEEN 1 AND 60),
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (empresa_id, obra_id)
);

-- 4. Dados fiscais complementares de fornecedores para o OMIE
CREATE TABLE IF NOT EXISTS public.ew_omie_fornecedores_dados (
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 fornecedor_id uuid NOT NULL REFERENCES public.ew_fornecedores(id) ON DELETE CASCADE,
 cnpj_cpf text NOT NULL DEFAULT '',
 razao_social text NOT NULL DEFAULT '',
 nome_fantasia text NOT NULL DEFAULT '',
 ie text NOT NULL DEFAULT '',
 email text NOT NULL DEFAULT '',
 telefone text NOT NULL DEFAULT '',
 cep text NOT NULL DEFAULT '',
 endereco text NOT NULL DEFAULT '',
 cidade text NOT NULL DEFAULT '',
 uf text NOT NULL DEFAULT '',
 omie_categoria_padrao text NOT NULL DEFAULT '',
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (empresa_id, fornecedor_id)
);

-- 5. Tabela genérica de equivalências EWGEST ↔ OMIE por empresa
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

-- 6. Trilha imutável de auditoria das exportações OMIE (prevenção de reimportação duplicada)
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
  'produtos'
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

-- 7. RLS (isolamento estrito por empresa; escrita exclusivamente via RPCs SECURITY DEFINER)
ALTER TABLE public.ew_omie_config_empresa ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_obras_dados ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_fornecedores_dados ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_equivalencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_exportacoes_log ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
 public.ew_omie_config_empresa,
 public.ew_omie_obras_dados,
 public.ew_omie_fornecedores_dados,
 public.ew_omie_equivalencias,
 public.ew_omie_exportacoes_log
FROM PUBLIC, anon, authenticated;

-- 8. RPC de consulta consolidada por empresa e obra
CREATE OR REPLACE FUNCTION public.ew_omie_consultar(
 p_empresa_id uuid,
 p_obra_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
 v_cfg jsonb;
 v_obra jsonb;
 v_forn jsonb;
 v_eq jsonb;
 v_logs jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id, 'omie.consultar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.consultar' USING ERRCODE = '42501';
 END IF;

 IF p_obra_id IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM public.obras o WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id
 ) THEN
  RAISE EXCEPTION 'Obra não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 SELECT to_jsonb(c) INTO v_cfg
 FROM public.ew_omie_config_empresa c
 WHERE c.empresa_id = p_empresa_id;

 IF p_obra_id IS NOT NULL THEN
  SELECT to_jsonb(od) INTO v_obra
  FROM public.ew_omie_obras_dados od
  WHERE od.empresa_id = p_empresa_id AND od.obra_id = p_obra_id;

  SELECT coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.exportado_em DESC), '[]'::jsonb) INTO v_logs
  FROM (
   SELECT id, operacao_id, obra_id, tipo_planilha, modo_geracao, arquivo_nome,
          linhas_geradas, valor_total_centavos, hash_lote, resumo, exportado_por, exportado_em
   FROM public.ew_omie_exportacoes_log
   WHERE empresa_id = p_empresa_id AND obra_id = p_obra_id
   ORDER BY exportado_em DESC
   LIMIT 30
  ) l;
 ELSE
  v_obra := NULL;
  v_logs := '[]'::jsonb;
 END IF;

 SELECT coalesce(jsonb_agg(to_jsonb(fd)), '[]'::jsonb) INTO v_forn
 FROM public.ew_omie_fornecedores_dados fd
 WHERE fd.empresa_id = p_empresa_id;

 SELECT coalesce(jsonb_agg(to_jsonb(eq) ORDER BY eq.tipo, eq.chave_ewgest), '[]'::jsonb) INTO v_eq
 FROM public.ew_omie_equivalencias eq
 WHERE eq.empresa_id = p_empresa_id;

 RETURN jsonb_build_object(
  'config_empresa', coalesce(v_cfg, '{}'::jsonb),
  'obra_dados', coalesce(v_obra, '{}'::jsonb),
  'fornecedores_dados', v_forn,
  'equivalencias', v_eq,
  'exportacoes', v_logs
 );
END;
$fn$;

-- 9. RPC para salvar parâmetros padrão da empresa
CREATE OR REPLACE FUNCTION public.ew_omie_salvar_config_empresa(
 p_empresa_id uuid,
 p_dados jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
 v_parcelas smallint;
 v_prazo smallint;
 v_row public.ew_omie_config_empresa%ROWTYPE;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id, 'omie.configurar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.configurar' USING ERRCODE = '42501';
 END IF;
 IF jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN
  RAISE EXCEPTION 'Parâmetros inválidos.';
 END IF;

 v_parcelas := greatest(1, least(60, coalesce(NULLIF(btrim(p_dados->>'parcelas_padrao'), '')::smallint, 1)));
 v_prazo := greatest(0, least(365, coalesce(NULLIF(btrim(p_dados->>'prazo_vencimento_dias'), '')::smallint, 30)));

 INSERT INTO public.ew_omie_config_empresa(
  empresa_id, conta_corrente_padrao, local_estoque_padrao,
  categoria_venda_padrao, categoria_remessa_padrao, categoria_servico_padrao,
  categoria_compra_padrao, categoria_despesa_padrao,
  codigo_produto_fabricacao, codigo_produto_instalacao,
  ncm_esquadria_padrao, origem_mercadoria_padrao,
  cfop_venda_interna, cfop_venda_interestadual, cfop_remessa,
  unidade_padrao, parcelas_padrao, prazo_vencimento_dias,
  atualizado_por, atualizado_em
 ) VALUES (
  p_empresa_id,
  left(btrim(coalesce(p_dados->>'conta_corrente_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'local_estoque_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'categoria_venda_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'categoria_remessa_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'categoria_servico_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'categoria_compra_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'categoria_despesa_padrao', '')), 120),
  left(btrim(coalesce(p_dados->>'codigo_produto_fabricacao', '')), 60),
  left(btrim(coalesce(p_dados->>'codigo_produto_instalacao', '')), 60),
  left(btrim(coalesce(p_dados->>'ncm_esquadria_padrao', '76101000')), 12),
  left(btrim(coalesce(p_dados->>'origem_mercadoria_padrao', '0 - Nacional')), 60),
  left(btrim(coalesce(p_dados->>'cfop_venda_interna', '')), 10),
  left(btrim(coalesce(p_dados->>'cfop_venda_interestadual', '')), 10),
  left(btrim(coalesce(p_dados->>'cfop_remessa', '')), 10),
  left(btrim(coalesce(NULLIF(p_dados->>'unidade_padrao', ''), 'UN')), 12),
  v_parcelas,
  v_prazo,
  auth.uid(),
  now()
 )
 ON CONFLICT (empresa_id) DO UPDATE SET
  conta_corrente_padrao = EXCLUDED.conta_corrente_padrao,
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
  unidade_padrao = EXCLUDED.unidade_padrao,
  parcelas_padrao = EXCLUDED.parcelas_padrao,
  prazo_vencimento_dias = EXCLUDED.prazo_vencimento_dias,
  atualizado_por = auth.uid(),
  atualizado_em = now()
 RETURNING * INTO v_row;

 RETURN to_jsonb(v_row);
END;
$fn$;

-- 10. RPC para salvar dados fiscais da obra, fornecedores e equivalências em bloco atômico
CREATE OR REPLACE FUNCTION public.ew_omie_salvar_mapeamento_obra(
 p_empresa_id uuid,
 p_obra_id uuid,
 p_obra_dados jsonb DEFAULT '{}'::jsonb,
 p_fornecedores jsonb DEFAULT '[]'::jsonb,
 p_equivalencias jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
 v_item jsonb;
 v_fid uuid;
 v_parc smallint;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id, 'omie.configurar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.configurar' USING ERRCODE = '42501';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.obras o WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id) THEN
  RAISE EXCEPTION 'Obra não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 IF jsonb_typeof(p_obra_dados) = 'object' THEN
  v_parc := NULLIF(btrim(coalesce(p_obra_dados->>'omie_parcelas', '')), '')::smallint;
  IF v_parc IS NOT NULL THEN
   v_parc := greatest(1, least(60, v_parc));
  END IF;

  INSERT INTO public.ew_omie_obras_dados(
   empresa_id, obra_id, cliente_cnpj_cpf, cliente_razao_social, cliente_nome_fantasia,
   cliente_ie, cliente_email, cliente_telefone, cliente_cep, cliente_endereco,
   cliente_numero, cliente_bairro, cliente_cidade, cliente_uf,
   omie_projeto_nome, omie_departamento, omie_categoria_venda, omie_conta_corrente,
   omie_vendedor, omie_parcelas, atualizado_por, atualizado_em
  ) VALUES (
   p_empresa_id, p_obra_id,
   left(btrim(coalesce(p_obra_dados->>'cliente_cnpj_cpf', '')), 20),
   left(btrim(coalesce(p_obra_dados->>'cliente_razao_social', '')), 120),
   left(btrim(coalesce(p_obra_dados->>'cliente_nome_fantasia', '')), 120),
   left(btrim(coalesce(p_obra_dados->>'cliente_ie', '')), 30),
   left(btrim(coalesce(p_obra_dados->>'cliente_email', '')), 120),
   left(btrim(coalesce(p_obra_dados->>'cliente_telefone', '')), 30),
   left(btrim(coalesce(p_obra_dados->>'cliente_cep', '')), 12),
   left(btrim(coalesce(p_obra_dados->>'cliente_endereco', '')), 140),
   left(btrim(coalesce(p_obra_dados->>'cliente_numero', '')), 20),
   left(btrim(coalesce(p_obra_dados->>'cliente_bairro', '')), 80),
   left(btrim(coalesce(p_obra_dados->>'cliente_cidade', '')), 80),
   upper(left(btrim(coalesce(p_obra_dados->>'cliente_uf', '')), 2)),
   left(btrim(coalesce(p_obra_dados->>'omie_projeto_nome', '')), 80),
   left(btrim(coalesce(p_obra_dados->>'omie_departamento', '')), 80),
   left(btrim(coalesce(p_obra_dados->>'omie_categoria_venda', '')), 120),
   left(btrim(coalesce(p_obra_dados->>'omie_conta_corrente', '')), 120),
   left(btrim(coalesce(p_obra_dados->>'omie_vendedor', '')), 80),
   v_parc,
   auth.uid(),
   now()
  )
  ON CONFLICT (empresa_id, obra_id) DO UPDATE SET
   cliente_cnpj_cpf = EXCLUDED.cliente_cnpj_cpf,
   cliente_razao_social = EXCLUDED.cliente_razao_social,
   cliente_nome_fantasia = EXCLUDED.cliente_nome_fantasia,
   cliente_ie = EXCLUDED.cliente_ie,
   cliente_email = EXCLUDED.cliente_email,
   cliente_telefone = EXCLUDED.cliente_telefone,
   cliente_cep = EXCLUDED.cliente_cep,
   cliente_endereco = EXCLUDED.cliente_endereco,
   cliente_numero = EXCLUDED.cliente_numero,
   cliente_bairro = EXCLUDED.cliente_bairro,
   cliente_cidade = EXCLUDED.cliente_cidade,
   cliente_uf = EXCLUDED.cliente_uf,
   omie_projeto_nome = EXCLUDED.omie_projeto_nome,
   omie_departamento = EXCLUDED.omie_departamento,
   omie_categoria_venda = EXCLUDED.omie_categoria_venda,
   omie_conta_corrente = EXCLUDED.omie_conta_corrente,
   omie_vendedor = EXCLUDED.omie_vendedor,
   omie_parcelas = EXCLUDED.omie_parcelas,
   atualizado_por = auth.uid(),
   atualizado_em = now();
 END IF;

 IF jsonb_typeof(p_fornecedores) = 'array' THEN
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_fornecedores) LOOP
   v_fid := NULLIF(btrim(coalesce(v_item->>'fornecedor_id', '')), '')::uuid;
   IF v_fid IS NULL THEN CONTINUE; END IF;
   IF NOT EXISTS (SELECT 1 FROM public.ew_fornecedores f WHERE f.id = v_fid AND f.empresa_id = p_empresa_id) THEN
    RAISE EXCEPTION 'Fornecedor fora da empresa selecionada.' USING ERRCODE = '42501';
   END IF;
   INSERT INTO public.ew_omie_fornecedores_dados(
    empresa_id, fornecedor_id, cnpj_cpf, razao_social, nome_fantasia, ie,
    email, telefone, cep, endereco, cidade, uf, omie_categoria_padrao,
    atualizado_por, atualizado_em
   ) VALUES (
    p_empresa_id, v_fid,
    left(btrim(coalesce(v_item->>'cnpj_cpf', '')), 20),
    left(btrim(coalesce(v_item->>'razao_social', '')), 120),
    left(btrim(coalesce(v_item->>'nome_fantasia', '')), 120),
    left(btrim(coalesce(v_item->>'ie', '')), 30),
    left(btrim(coalesce(v_item->>'email', '')), 120),
    left(btrim(coalesce(v_item->>'telefone', '')), 30),
    left(btrim(coalesce(v_item->>'cep', '')), 12),
    left(btrim(coalesce(v_item->>'endereco', '')), 140),
    left(btrim(coalesce(v_item->>'cidade', '')), 80),
    upper(left(btrim(coalesce(v_item->>'uf', '')), 2)),
    left(btrim(coalesce(v_item->>'omie_categoria_padrao', '')), 120),
    auth.uid(),
    now()
   )
   ON CONFLICT (empresa_id, fornecedor_id) DO UPDATE SET
    cnpj_cpf = EXCLUDED.cnpj_cpf,
    razao_social = EXCLUDED.razao_social,
    nome_fantasia = EXCLUDED.nome_fantasia,
    ie = EXCLUDED.ie,
    email = EXCLUDED.email,
    telefone = EXCLUDED.telefone,
    cep = EXCLUDED.cep,
    endereco = EXCLUDED.endereco,
    cidade = EXCLUDED.cidade,
    uf = EXCLUDED.uf,
    omie_categoria_padrao = EXCLUDED.omie_categoria_padrao,
    atualizado_por = auth.uid(),
    atualizado_em = now();
  END LOOP;
 END IF;

 IF jsonb_typeof(p_equivalencias) = 'array' THEN
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_equivalencias) LOOP
   IF coalesce(btrim(v_item->>'chave_ewgest'), '') = '' THEN CONTINUE; END IF;
   INSERT INTO public.ew_omie_equivalencias(
    empresa_id, tipo, chave_ewgest, valor_omie, codigo_omie, ncm, unidade_omie, observacao,
    atualizado_por, atualizado_em
   ) VALUES (
    p_empresa_id,
    btrim(coalesce(v_item->>'tipo', '')),
    left(btrim(v_item->>'chave_ewgest'), 160),
    left(btrim(coalesce(v_item->>'valor_omie', '')), 160),
    left(btrim(coalesce(v_item->>'codigo_omie', '')), 80),
    left(btrim(coalesce(v_item->>'ncm', '')), 12),
    left(btrim(coalesce(v_item->>'unidade_omie', '')), 12),
    left(btrim(coalesce(v_item->>'observacao', '')), 240),
    auth.uid(),
    now()
   )
   ON CONFLICT (empresa_id, tipo, chave_ewgest) DO UPDATE SET
    valor_omie = EXCLUDED.valor_omie,
    codigo_omie = EXCLUDED.codigo_omie,
    ncm = EXCLUDED.ncm,
    unidade_omie = EXCLUDED.unidade_omie,
    observacao = EXCLUDED.observacao,
    atualizado_por = auth.uid(),
    atualizado_em = now();
  END LOOP;
 END IF;

 RETURN public.ew_omie_consultar(p_empresa_id, p_obra_id);
END;
$fn$;

-- 11. RPC para registrar log imutável de exportação OMIE (idempotente por operacao_id)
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
AS $fn$
DECLARE
 v_id uuid;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id, 'omie.exportar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.exportar' USING ERRCODE = '42501';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.obras o WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id) THEN
  RAISE EXCEPTION 'Obra não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 INSERT INTO public.ew_omie_exportacoes_log(
  operacao_id, empresa_id, obra_id, tipo_planilha, modo_geracao,
  arquivo_nome, linhas_geradas, valor_total_centavos, hash_lote, resumo, exportado_por
 ) VALUES (
  p_operacao_id, p_empresa_id, p_obra_id, p_tipo_planilha, p_modo_geracao,
  left(btrim(coalesce(p_arquivo_nome, 'omie.xlsx')), 200),
  greatest(0, coalesce(p_linhas_geradas, 0)),
  coalesce(p_valor_total_centavos, 0),
  left(btrim(coalesce(p_hash_lote, '')), 128),
  coalesce(p_resumo, '{}'::jsonb),
  auth.uid()
 )
 ON CONFLICT (empresa_id, operacao_id) DO NOTHING
 RETURNING id INTO v_id;

 IF v_id IS NULL THEN
  SELECT id INTO v_id
  FROM public.ew_omie_exportacoes_log
  WHERE empresa_id = p_empresa_id AND operacao_id = p_operacao_id;
  RETURN jsonb_build_object('id', v_id, 'repetido', true);
 END IF;

 RETURN jsonb_build_object('id', v_id, 'repetido', false);
END;
$fn$;

REVOKE ALL ON FUNCTION public.ew_omie_consultar(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_salvar_config_empresa(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_salvar_mapeamento_obra(uuid, uuid, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ew_omie_registrar_exportacao(uuid, uuid, uuid, text, text, text, integer, bigint, text, jsonb) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.ew_omie_consultar(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_salvar_config_empresa(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_salvar_mapeamento_obra(uuid, uuid, jsonb, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_omie_registrar_exportacao(uuid, uuid, uuid, text, text, text, integer, bigint, text, jsonb) TO authenticated;

COMMIT;
