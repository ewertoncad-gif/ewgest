-- ============================================================================
-- EWGEST v46.30.17 — Issue #280
-- Composição individual das esquadrias via CEM, identidade interna de variantes,
-- recuperação segura de obras legadas e consulta de estoque físico na liberação.
--
-- IMPORTANTE:
--   - Proposta SQL versionada. NÃO aplicar em produção sem autorização explícita.
--   - Não altera estoque físico, financeiro, rotinas de baixa/estorno/expedição
--     nem a integração OMIE.
--   - Rollback completo em:
--     database/proposals/20261230_composicao_esquadria_cem_v463017_rollback.sql
-- ============================================================================

BEGIN;

-- 1. Identidade interna reutilizável de variantes de esquadria (segregada por empresa).
--    Nunca altera o código visível da esquadria, a tipologia genérica ou o OMIE.
CREATE TABLE IF NOT EXISTS public.ew_esquadrias_variantes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
  versao_algoritmo smallint NOT NULL DEFAULT 1 CHECK (versao_algoritmo >= 1),
  assinatura_hash text NOT NULL CHECK (char_length(assinatura_hash) = 64),
  referencia_tipologia text NOT NULL DEFAULT '',
  tipologia_id uuid NULL REFERENCES public.tipologias(id) ON DELETE SET NULL,
  largura_mm numeric NOT NULL CHECK (largura_mm > 0),
  altura_mm numeric NOT NULL CHECK (altura_mm > 0),
  quantidade_modulos integer NULL CHECK (quantidade_modulos IS NULL OR quantidade_modulos BETWEEN 1 AND 100),
  resumo_canonico jsonb NOT NULL,
  criado_em timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ew_esquadrias_variantes_unica UNIQUE (empresa_id, versao_algoritmo, assinatura_hash)
);

CREATE INDEX IF NOT EXISTS idx_ew_esquadrias_variantes_empresa
  ON public.ew_esquadrias_variantes (empresa_id, referencia_tipologia);

-- 2. Metadados não destrutivos nas esquadrias da obra (compatível com obras legadas).
ALTER TABLE public.esquadrias
  ADD COLUMN IF NOT EXISTS cem_itemobra text NULL,
  ADD COLUMN IF NOT EXISTS composicao_status text NOT NULL DEFAULT 'NAO_IMPORTADA',
  ADD COLUMN IF NOT EXISTS variante_interna_id uuid NULL REFERENCES public.ew_esquadrias_variantes(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS composicao_atualizada_em timestamptz NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'esquadrias_composicao_status_check'
      AND conrelid = 'public.esquadrias'::regclass
  ) THEN
    ALTER TABLE public.esquadrias
      ADD CONSTRAINT esquadrias_composicao_status_check
      CHECK (composicao_status IN ('NAO_IMPORTADA', 'PARCIAL', 'COMPLETA'));
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_esquadrias_empresa_obra_itemobra
  ON public.esquadrias (empresa_id, obra_id, cem_itemobra)
  WHERE cem_itemobra IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_esquadrias_variante_interna
  ON public.esquadrias (empresa_id, variante_interna_id)
  WHERE variante_interna_id IS NOT NULL;

-- 3. Composição individual de materiais (perfis e acessórios) por esquadria da obra.
CREATE TABLE IF NOT EXISTS public.ew_esquadrias_composicao_itens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
  obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
  esquadria_id uuid NOT NULL REFERENCES public.esquadrias(id) ON DELETE CASCADE,
  ordem integer NOT NULL CHECK (ordem >= 1),
  cem_itemobra text NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('perfil', 'acessorio')),
  perfil_id uuid NULL REFERENCES public.ew_perfis(id),
  acessorio_id uuid NULL REFERENCES public.ew_acessorios(id),
  variacao_id uuid NULL REFERENCES public.ew_materiais_variacoes(id),
  codigo_cem text NOT NULL CHECK (char_length(btrim(codigo_cem)) BETWEEN 1 AND 120),
  fabricante_cem text NOT NULL DEFAULT '',
  descricao_cem text NOT NULL DEFAULT '',
  acabamento text NOT NULL DEFAULT 'NÃO INFORMADO',
  cor text NOT NULL DEFAULT 'NÃO INFORMADA',
  codigo_cor text NOT NULL DEFAULT '',
  unidade text NOT NULL CHECK (char_length(btrim(unidade)) BETWEEN 1 AND 30),
  comprimento_corte_mm numeric(12,3) NULL CHECK (comprimento_corte_mm IS NULL OR (comprimento_corte_mm >= 0 AND comprimento_corte_mm <= 100000)),
  quantidade_calculo_total numeric(14,4) NULL CHECK (quantidade_calculo_total IS NULL OR (quantidade_calculo_total >= 0 AND quantidade_calculo_total <= 100000000)),
  quantidade_calculo_unitaria numeric(14,6) NULL CHECK (quantidade_calculo_unitaria IS NULL OR (quantidade_calculo_unitaria >= 0 AND quantidade_calculo_unitaria <= 100000000)),
  linhas_calculo integer NOT NULL DEFAULT 1 CHECK (linhas_calculo BETWEEN 1 AND 1000000),
  status_vinculo text NOT NULL DEFAULT 'VINCULADO' CHECK (status_vinculo IN ('VINCULADO', 'SEM_VINCULO')),
  origem text NOT NULL DEFAULT 'IMPORTACAO_CEM' CHECK (origem IN ('IMPORTACAO_CEM', 'RECUPERACAO_ZIP_LEGADO')),
  operacao_id uuid NULL,
  criado_em timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ew_esq_comp_ordem_unica UNIQUE (empresa_id, esquadria_id, ordem),
  CONSTRAINT ew_esq_comp_tipo_material_check CHECK (
    (tipo = 'perfil' AND acessorio_id IS NULL) OR
    (tipo = 'acessorio' AND perfil_id IS NULL)
  ),
  CONSTRAINT ew_esq_comp_vinculo_check CHECK (
    (status_vinculo = 'VINCULADO' AND variacao_id IS NOT NULL AND (
      (tipo = 'perfil' AND perfil_id IS NOT NULL) OR
      (tipo = 'acessorio' AND acessorio_id IS NOT NULL)
    )) OR
    (status_vinculo = 'SEM_VINCULO' AND variacao_id IS NULL)
  )
);

CREATE INDEX IF NOT EXISTS idx_ew_esq_comp_empresa_obra_esq
  ON public.ew_esquadrias_composicao_itens (empresa_id, obra_id, esquadria_id, ordem);

CREATE INDEX IF NOT EXISTS idx_ew_esq_comp_empresa_obra_var
  ON public.ew_esquadrias_composicao_itens (empresa_id, obra_id, variacao_id)
  WHERE variacao_id IS NOT NULL;

-- 4. RLS e privilégios mínimos (isolamento por empresa + leitura controlada; escrita apenas via RPC).
ALTER TABLE public.ew_esquadrias_variantes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_esquadrias_composicao_itens ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.ew_esquadrias_variantes FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.ew_esquadrias_composicao_itens FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ew_esquadrias_variantes TO authenticated;
GRANT SELECT ON public.ew_esquadrias_composicao_itens TO authenticated;

DROP POLICY IF EXISTS ew_esquadrias_variantes_select ON public.ew_esquadrias_variantes;
CREATE POLICY ew_esquadrias_variantes_select
  ON public.ew_esquadrias_variantes
  FOR SELECT TO authenticated
  USING (public.ew_pode(empresa_id, 'obras.consultar'));

DROP POLICY IF EXISTS ew_esquadrias_composicao_itens_select ON public.ew_esquadrias_composicao_itens;
CREATE POLICY ew_esquadrias_composicao_itens_select
  ON public.ew_esquadrias_composicao_itens
  FOR SELECT TO authenticated
  USING (public.ew_pode(empresa_id, 'obras.consultar'));

-- 5. Função auxiliar transacional para gravar composição de esquadrias e resolver variante interna.
--    Reutiliza exclusivamente cadastros e variações existentes (incluindo aliases), sem duplicar catálogos.
CREATE OR REPLACE FUNCTION public.ew_gravar_composicao_esquadrias_cem(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_esquadrias_ids jsonb,
  p_esquadrias jsonb,
  p_origem text DEFAULT 'IMPORTACAO_CEM',
  p_operacao_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_idx integer := 0;
  v_total integer;
  v_esq_id uuid;
  v_row jsonb;
  v_itemobra text;
  v_status_origem text;
  v_integral_confirmada boolean;
  v_itens jsonb;
  v_comp jsonb;
  v_ordem integer;
  v_tipo text;
  v_codigo text;
  v_fabricante text;
  v_descricao text;
  v_acabamento text;
  v_cor text;
  v_codcor text;
  v_unidade text;
  v_comp_mm numeric(12,3);
  v_qtd_total numeric(14,4);
  v_qtd_unit numeric(14,6);
  v_linhas integer;
  v_mat_id uuid;
  v_var_id uuid;
  v_status_vinculo text;
  v_tem_sem_vinculo boolean;
  v_status_final text;
  v_esq_rec record;
  v_seen_esq uuid[] := ARRAY[]::uuid[];
  v_seen_itemobra text[] := ARRAY[]::text[];
  v_canon_itens jsonb;
  v_canon_obj jsonb;
  v_hash text;
  v_variante_id uuid;
  v_gravadas integer := 0;
  v_completas integer := 0;
  v_parciais integer := 0;
  v_itens_vinculados integer := 0;
  v_itens_sem_vinculo integer := 0;
  v_variantes_vinculadas integer := 0;
BEGIN
  IF v_uid IS NULL OR p_empresa_id IS NULL OR p_obra_id IS NULL THEN
    RAISE EXCEPTION 'Sessão, empresa ou obra inválida para gravar composição.';
  END IF;
  PERFORM public.ew_exigir_sessao_atual();
  IF NOT public.ew_pode(p_empresa_id, 'obras.importar') THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: obras.importar' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.usuarios_empresas ue
    WHERE ue.usuario_id = v_uid AND ue.empresa_id = p_empresa_id
      AND ue.perfil = 'administrador'
  ) THEN
    RAISE EXCEPTION 'Somente um ADM autenticado pode gravar composição CEM.';
  END IF;
  IF p_origem NOT IN ('IMPORTACAO_CEM', 'RECUPERACAO_ZIP_LEGADO') THEN
    RAISE EXCEPTION 'Origem de composição inválida.';
  END IF;

  -- Serializa gravações/recuperações concorrentes de composição na mesma obra.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cem-comp-obra|' || p_empresa_id::text || '|' || p_obra_id::text, 70280)
  );

  IF NOT EXISTS (
    SELECT 1 FROM public.obras o
    WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id AND o.arquivada_em IS NULL
  ) THEN
    RAISE EXCEPTION 'Obra não encontrada ou arquivada para esta empresa.';
  END IF;
  IF jsonb_typeof(p_esquadrias_ids) IS DISTINCT FROM 'array'
     OR jsonb_typeof(p_esquadrias) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_esquadrias_ids) <> jsonb_array_length(p_esquadrias) THEN
    RAISE EXCEPTION 'Lista de esquadrias incompatível para gravar composição.';
  END IF;

  v_total := jsonb_array_length(p_esquadrias);
  WHILE v_idx < v_total LOOP
    v_esq_id := (p_esquadrias_ids ->> v_idx)::uuid;
    v_row := p_esquadrias -> v_idx;
    v_idx := v_idx + 1;

    IF v_esq_id IS NULL OR jsonb_typeof(v_row) <> 'object' THEN
      RAISE EXCEPTION 'Registro de esquadria inválido para gravar composição.';
    END IF;
    IF v_esq_id = ANY(v_seen_esq) THEN
      RAISE EXCEPTION 'Esquadria repetida no lote de gravação de composição.';
    END IF;
    v_seen_esq := array_append(v_seen_esq, v_esq_id);

    SELECT id, empresa_id, obra_id, codigo, largura_mm, altura_mm, quantidade,
           tipologia_id, rotulo_tipologia_relatorio, quantidade_modulos,
           cem_itemobra, composicao_status
      INTO v_esq_rec
      FROM public.esquadrias
     WHERE id = v_esq_id AND empresa_id = p_empresa_id AND obra_id = p_obra_id
       FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Esquadria não pertence à obra/empresa informada.';
    END IF;

    -- Proteção de servidor: nunca sobrescrever composições históricas já completas.
    IF v_esq_rec.composicao_status = 'COMPLETA' THEN
      RAISE EXCEPTION 'A esquadria % já possui composição histórica completa e não pode ser sobrescrita.', v_esq_rec.codigo;
    END IF;

    v_itemobra := nullif(btrim(coalesce(v_row ->> 'cem_itemobra', '')), '');
    IF v_itemobra IS NOT NULL THEN
      IF char_length(v_itemobra) > 80 THEN
        RAISE EXCEPTION 'Identificador ITEMOBRA inválido.';
      END IF;
      IF v_itemobra = ANY(v_seen_itemobra) THEN
        RAISE EXCEPTION 'ITEMOBRA % duplicado no lote de gravação da obra.', v_itemobra;
      END IF;
      v_seen_itemobra := array_append(v_seen_itemobra, v_itemobra);

      IF v_esq_rec.cem_itemobra IS NOT NULL AND v_esq_rec.cem_itemobra <> v_itemobra THEN
        RAISE EXCEPTION 'A esquadria % já está vinculada ao ITEMOBRA % e não pode ser reatribuída para %.',
          v_esq_rec.codigo, v_esq_rec.cem_itemobra, v_itemobra;
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.esquadrias e2
         WHERE e2.empresa_id = p_empresa_id AND e2.obra_id = p_obra_id
           AND e2.cem_itemobra = v_itemobra AND e2.id <> v_esq_id
      ) THEN
        RAISE EXCEPTION 'ITEMOBRA % já está vinculado a outra esquadria desta obra.', v_itemobra;
      END IF;

      -- Preserva ITEMOBRA mesmo quando a esquadria não possui linhas de composição.
      IF v_esq_rec.cem_itemobra IS NULL THEN
        UPDATE public.esquadrias
           SET cem_itemobra = v_itemobra
         WHERE id = v_esq_id AND empresa_id = p_empresa_id;
      END IF;
    END IF;

    v_itens := v_row -> 'composicao';
    IF v_itens IS NULL OR jsonb_typeof(v_itens) <> 'array' THEN
      CONTINUE;
    END IF;

    v_status_origem := upper(btrim(coalesce(v_row ->> 'composicao_status', 'PARCIAL')));
    IF v_status_origem NOT IN ('NAO_IMPORTADA', 'PARCIAL', 'COMPLETA') THEN
      v_status_origem := 'PARCIAL';
    END IF;
    -- Somente quando houver confirmação explícita de composição integral do produto
    -- (incluindo vidros e demais componentes) o servidor permite status COMPLETA e variante integral.
    v_integral_confirmada := (
      jsonb_typeof(v_row -> 'composicao_integral_confirmada') = 'boolean'
      AND (v_row ->> 'composicao_integral_confirmada')::boolean = true
    );

    IF jsonb_array_length(v_itens) = 0 THEN
      UPDATE public.esquadrias
         SET composicao_status = CASE WHEN v_status_origem = 'PARCIAL' THEN 'PARCIAL' ELSE 'NAO_IMPORTADA' END,
             variante_interna_id = NULL,
             composicao_atualizada_em = now()
       WHERE id = v_esq_id AND empresa_id = p_empresa_id;
      CONTINUE;
    END IF;

    IF jsonb_array_length(v_itens) > 600 THEN
      RAISE EXCEPTION 'Quantidade de itens de composição excede o limite seguro na esquadria %.', v_esq_rec.codigo;
    END IF;

    -- Substitui de forma idempotente apenas a composição ainda não completa desta esquadria.
    DELETE FROM public.ew_esquadrias_composicao_itens
     WHERE empresa_id = p_empresa_id AND obra_id = p_obra_id AND esquadria_id = v_esq_id;

    v_ordem := 0;
    v_tem_sem_vinculo := false;

    FOR v_comp IN SELECT value FROM jsonb_array_elements(v_itens) LOOP
      IF jsonb_typeof(v_comp) <> 'object' THEN
        RAISE EXCEPTION 'Item de composição inválido na esquadria %.', v_esq_rec.codigo;
      END IF;
      v_ordem := v_ordem + 1;
      v_tipo := lower(btrim(coalesce(v_comp ->> 'tipo', '')));
      IF v_tipo NOT IN ('perfil', 'acessorio') THEN
        RAISE EXCEPTION 'Tipo de componente inválido na composição da esquadria %.', v_esq_rec.codigo;
      END IF;

      v_codigo := upper(btrim(coalesce(v_comp ->> 'codigo_cem', v_comp ->> 'codigo', '')));
      v_fabricante := upper(btrim(coalesce(v_comp ->> 'fabricante_cem', v_comp ->> 'fabricante', '')));
      v_descricao := left(btrim(coalesce(v_comp ->> 'descricao_cem', v_comp ->> 'descricao', '')), 500);
      IF char_length(v_codigo) NOT BETWEEN 1 AND 120 THEN
        RAISE EXCEPTION 'Código de material inválido na composição da esquadria %.', v_esq_rec.codigo;
      END IF;

      v_acabamento := left(upper(btrim(coalesce(nullif(v_comp ->> 'acabamento', ''), 'NÃO INFORMADO'))), 150);
      v_cor := left(upper(btrim(coalesce(nullif(v_comp ->> 'cor', ''), 'NÃO INFORMADA'))), 150);
      v_codcor := left(upper(btrim(coalesce(v_comp ->> 'codigo_cor', ''))), 150);
      v_unidade := left(upper(btrim(coalesce(nullif(v_comp ->> 'unidade', ''),
        CASE WHEN v_tipo = 'perfil' THEN 'CORTE' ELSE 'PC' END))), 30);

      v_comp_mm := CASE
        WHEN v_tipo = 'perfil' AND jsonb_typeof(v_comp -> 'comprimento_corte_mm') = 'number'
        THEN round((v_comp ->> 'comprimento_corte_mm')::numeric, 3)
        ELSE NULL
      END;
      IF v_comp_mm IS NOT NULL AND (v_comp_mm < 0 OR v_comp_mm > 100000) THEN
        RAISE EXCEPTION 'Comprimento de corte fora dos limites na composição de %.', v_esq_rec.codigo;
      END IF;

      v_qtd_total := CASE
        WHEN jsonb_typeof(v_comp -> 'quantidade_calculo_total') = 'number'
        THEN round((v_comp ->> 'quantidade_calculo_total')::numeric, 4)
        ELSE NULL
      END;
      IF v_qtd_total IS NOT NULL AND (v_qtd_total < 0 OR v_qtd_total > 100000000) THEN
        RAISE EXCEPTION 'Quantidade de cálculo fora dos limites na composição de %.', v_esq_rec.codigo;
      END IF;

      v_qtd_unit := CASE
        WHEN jsonb_typeof(v_comp -> 'quantidade_calculo_unitaria') = 'number'
        THEN round((v_comp ->> 'quantidade_calculo_unitaria')::numeric, 6)
        WHEN v_qtd_total IS NOT NULL AND v_esq_rec.quantidade > 0
        THEN round(v_qtd_total / v_esq_rec.quantidade::numeric, 6)
        ELSE NULL
      END;

      v_linhas := coalesce(
        CASE WHEN jsonb_typeof(v_comp -> 'linhas_calculo') = 'number'
             THEN greatest(1, least(1000000, trunc((v_comp ->> 'linhas_calculo')::numeric)::integer))
             ELSE 1 END,
        1
      );

      -- Resolução estrita em catálogos existentes da mesma empresa (aliases -> cadastro -> variação).
      -- Nunca cria ou duplica perfis, acessórios ou variações aqui.
      v_mat_id := NULL;
      v_var_id := NULL;

      IF v_tipo = 'perfil' THEN
        IF v_fabricante <> '' THEN
          SELECT perfil_id INTO v_mat_id
            FROM public.ew_materiais_alias
           WHERE empresa_id = p_empresa_id AND tipo = 'perfil'
             AND upper(btrim(fabricante)) = v_fabricante
             AND upper(btrim(codigo_alternativo)) = v_codigo
           LIMIT 1;
          IF v_mat_id IS NULL THEN
            SELECT id INTO v_mat_id
              FROM public.ew_perfis
             WHERE empresa_id = p_empresa_id
               AND upper(btrim(codigo)) = v_codigo
               AND upper(btrim(fabricante)) = v_fabricante
             LIMIT 1;
          END IF;
        ELSE
          -- Sem fabricante explícito: só vincula se houver correspondência única e inequívoca na empresa.
          SELECT CASE WHEN count(*) = 1 THEN (array_agg(id))[1] ELSE NULL END
            INTO v_mat_id
            FROM public.ew_perfis
           WHERE empresa_id = p_empresa_id AND upper(btrim(codigo)) = v_codigo;
        END IF;

        IF v_mat_id IS NOT NULL THEN
          SELECT id INTO v_var_id
            FROM public.ew_materiais_variacoes
           WHERE empresa_id = p_empresa_id AND tipo = 'perfil' AND perfil_id = v_mat_id
             AND upper(btrim(acabamento)) = v_acabamento
             AND upper(btrim(cor)) = v_cor
             AND upper(btrim(codigo_cor)) = v_codcor
           LIMIT 1;
        END IF;
      ELSE
        IF v_fabricante <> '' THEN
          SELECT acessorio_id INTO v_mat_id
            FROM public.ew_materiais_alias
           WHERE empresa_id = p_empresa_id AND tipo = 'acessorio'
             AND upper(btrim(fabricante)) = v_fabricante
             AND upper(btrim(codigo_alternativo)) = v_codigo
           LIMIT 1;
          IF v_mat_id IS NULL THEN
            SELECT id INTO v_mat_id
              FROM public.ew_acessorios
             WHERE empresa_id = p_empresa_id
               AND upper(btrim(codigo)) = v_codigo
               AND upper(btrim(fabricante)) = v_fabricante
             LIMIT 1;
          END IF;
        ELSE
          SELECT CASE WHEN count(*) = 1 THEN (array_agg(id))[1] ELSE NULL END
            INTO v_mat_id
            FROM public.ew_acessorios
           WHERE empresa_id = p_empresa_id AND upper(btrim(codigo)) = v_codigo;
        END IF;

        IF v_mat_id IS NOT NULL THEN
          SELECT id INTO v_var_id
            FROM public.ew_materiais_variacoes
           WHERE empresa_id = p_empresa_id AND tipo = 'acessorio' AND acessorio_id = v_mat_id
             AND upper(btrim(acabamento)) = v_acabamento
             AND upper(btrim(cor)) = v_cor
             AND upper(btrim(codigo_cor)) = v_codcor
           LIMIT 1;
        END IF;
      END IF;

      IF v_mat_id IS NOT NULL AND v_var_id IS NOT NULL THEN
        v_status_vinculo := 'VINCULADO';
        v_itens_vinculados := v_itens_vinculados + 1;
      ELSE
        v_status_vinculo := 'SEM_VINCULO';
        v_var_id := NULL;
        v_tem_sem_vinculo := true;
        v_itens_sem_vinculo := v_itens_sem_vinculo + 1;
      END IF;

      INSERT INTO public.ew_esquadrias_composicao_itens(
        empresa_id, obra_id, esquadria_id, ordem, cem_itemobra, tipo,
        perfil_id, acessorio_id, variacao_id,
        codigo_cem, fabricante_cem, descricao_cem,
        acabamento, cor, codigo_cor, unidade,
        comprimento_corte_mm, quantidade_calculo_total, quantidade_calculo_unitaria,
        linhas_calculo, status_vinculo, origem, operacao_id
      ) VALUES (
        p_empresa_id, p_obra_id, v_esq_id, v_ordem,
        coalesce(v_itemobra, ''), v_tipo,
        CASE WHEN v_tipo = 'perfil' THEN v_mat_id ELSE NULL END,
        CASE WHEN v_tipo = 'acessorio' THEN v_mat_id ELSE NULL END,
        v_var_id,
        v_codigo, v_fabricante, v_descricao,
        v_acabamento, v_cor, v_codcor, v_unidade,
        v_comp_mm, v_qtd_total, v_qtd_unit,
        v_linhas, v_status_vinculo, p_origem, p_operacao_id
      );
    END LOOP;

    v_status_final := CASE
      WHEN v_ordem = 0 THEN 'NAO_IMPORTADA'
      WHEN v_tem_sem_vinculo OR v_status_origem <> 'COMPLETA' OR NOT v_integral_confirmada THEN 'PARCIAL'
      ELSE 'COMPLETA'
    END;

    -- Identidade interna de variante: gerada SOMENTE quando a composição está COMPLETA
    -- com cobertura integral confirmada do produto (sem ausência de vidros ou outros componentes)
    -- e todos os componentes possuem vínculo confirmado e quantitativo unitário válido.
    v_variante_id := NULL;
    IF v_status_final = 'COMPLETA' AND v_integral_confirmada AND NOT EXISTS (
      SELECT 1 FROM public.ew_esquadrias_composicao_itens ci
       WHERE ci.empresa_id = p_empresa_id AND ci.esquadria_id = v_esq_id
         AND (ci.status_vinculo <> 'VINCULADO' OR ci.variacao_id IS NULL OR ci.quantidade_calculo_unitaria IS NULL)
    ) THEN
      SELECT jsonb_agg(
        jsonb_build_object(
          'tipo', ci.tipo,
          'material_id', coalesce(ci.perfil_id, ci.acessorio_id),
          'variacao_id', ci.variacao_id,
          'acabamento', ci.acabamento,
          'cor', ci.cor,
          'codigo_cor', ci.codigo_cor,
          'unidade', ci.unidade,
          'comprimento_corte_mm', ci.comprimento_corte_mm,
          'qtd_unitaria', ci.quantidade_calculo_unitaria
        )
        ORDER BY ci.tipo, coalesce(ci.perfil_id, ci.acessorio_id), ci.variacao_id,
                 ci.unidade, coalesce(ci.comprimento_corte_mm, -1), ci.quantidade_calculo_unitaria
      )
      INTO v_canon_itens
      FROM public.ew_esquadrias_composicao_itens ci
      WHERE ci.empresa_id = p_empresa_id AND ci.esquadria_id = v_esq_id;

      v_canon_obj := jsonb_build_object(
        'versao', 1,
        'escopo_composicao', 'INTEGRAL',
        'referencia_tipologia', upper(btrim(coalesce(v_esq_rec.rotulo_tipologia_relatorio, ''))),
        'tipologia_id', v_esq_rec.tipologia_id,
        'largura_mm', round(v_esq_rec.largura_mm::numeric, 3),
        'altura_mm', round(v_esq_rec.altura_mm::numeric, 3),
        'quantidade_modulos', v_esq_rec.quantidade_modulos,
        'itens', coalesce(v_canon_itens, '[]'::jsonb)
      );
      v_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(v_canon_obj::text, 'UTF8')), 'hex');

      INSERT INTO public.ew_esquadrias_variantes(
        empresa_id, versao_algoritmo, assinatura_hash,
        referencia_tipologia, tipologia_id, largura_mm, altura_mm,
        quantidade_modulos, resumo_canonico
      ) VALUES (
        p_empresa_id, 1, v_hash,
        upper(btrim(coalesce(v_esq_rec.rotulo_tipologia_relatorio, ''))),
        v_esq_rec.tipologia_id,
        round(v_esq_rec.largura_mm::numeric, 3),
        round(v_esq_rec.altura_mm::numeric, 3),
        v_esq_rec.quantidade_modulos,
        v_canon_obj
      )
      ON CONFLICT (empresa_id, versao_algoritmo, assinatura_hash) DO NOTHING
      RETURNING id INTO v_variante_id;

      IF v_variante_id IS NULL THEN
        SELECT id INTO v_variante_id
          FROM public.ew_esquadrias_variantes
         WHERE empresa_id = p_empresa_id AND versao_algoritmo = 1 AND assinatura_hash = v_hash;
      END IF;
      IF v_variante_id IS NOT NULL THEN
        v_variantes_vinculadas := v_variantes_vinculadas + 1;
      END IF;
    END IF;

    UPDATE public.esquadrias
       SET composicao_status = v_status_final,
           variante_interna_id = v_variante_id,
           composicao_atualizada_em = now()
     WHERE id = v_esq_id AND empresa_id = p_empresa_id;

    v_gravadas := v_gravadas + 1;
    IF v_status_final = 'COMPLETA' THEN v_completas := v_completas + 1;
    ELSIF v_status_final = 'PARCIAL' THEN v_parciais := v_parciais + 1;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'composicoes_gravadas', v_gravadas,
    'composicoes_completas', v_completas,
    'composicoes_parciais', v_parciais,
    'itens_vinculados', v_itens_vinculados,
    'itens_sem_vinculo', v_itens_sem_vinculo,
    'variantes_internas_vinculadas', v_variantes_vinculadas
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_gravar_composicao_esquadrias_cem(uuid, uuid, jsonb, jsonb, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_gravar_composicao_esquadrias_cem(uuid, uuid, jsonb, jsonb, text, uuid) TO authenticated;

-- 6. Atualizar ew_importar_obra_cem preservando integralmente contrato, atomicidade,
--    compatibilidade com clientes anteriores e chamando ew_gravar_composicao_esquadrias_cem
--    na MESMA transação após conciliação dos materiais.
CREATE OR REPLACE FUNCTION public.ew_importar_obra_cem(
  p_empresa_id uuid,
  p_codigo_obra text,
  p_nome_obra text,
  p_cliente text,
  p_esquadrias jsonb,
  p_perfis jsonb,
  p_acessorios jsonb,
  p_operacao_id uuid,
  p_decisoes jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid:=auth.uid();
  v_codigo text:=upper(btrim(coalesce(p_codigo_obra,'')));
  v_nome text:=btrim(coalesce(p_nome_obra,''));
  v_cliente text:=btrim(coalesce(p_cliente,''));
  v_obra_id uuid;
  v_obra_result jsonb;
  v_material_result jsonb:='{}'::jsonb;
  v_comp_result jsonb:='{}'::jsonb;
  v_row jsonb;
  v_codigo_esq text;
  v_descricao text;
  v_localizacao text;
  v_rotulo text;
  v_itemobra text;
  v_qtd numeric;
  v_largura numeric;
  v_altura numeric;
  v_modulos integer;
  v_geradas integer:=0;
  v_esquadria_id uuid;
  v_esquadrias_ids jsonb:='[]'::jsonb;
  v_seen_itemobra text[]:=ARRAY[]::text[];
  v_materials_selected boolean;
  v_has_composition boolean:=false;
BEGIN
  PERFORM public.ew_exigir_permissao('obras.importar');
  PERFORM public.ew_exigir_sessao_atual();
  IF v_uid IS NULL OR p_empresa_id IS NULL OR p_operacao_id IS NULL OR
     NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
       WHERE ue.usuario_id=v_uid AND ue.empresa_id=p_empresa_id AND ue.perfil='administrador')
  THEN RAISE EXCEPTION 'Somente um ADM autenticado pode importar uma obra do CEM.'; END IF;
  IF length(v_codigo) NOT BETWEEN 1 AND 80 OR length(v_nome) NOT BETWEEN 3 AND 180 OR
     length(v_cliente)>250
  THEN RAISE EXCEPTION 'Confira código (1–80), nome (3–180) e cliente (até 250 caracteres) da obra.'; END IF;
  IF jsonb_typeof(p_esquadrias) IS DISTINCT FROM 'array' OR
     jsonb_array_length(p_esquadrias) NOT BETWEEN 1 AND 1500 OR
     jsonb_typeof(p_perfis) IS DISTINCT FROM 'array' OR
     jsonb_typeof(p_acessorios) IS DISTINCT FROM 'array' OR
     jsonb_typeof(p_decisoes) IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Os dados de esquadrias e materiais são inválidos.'; END IF;
  IF jsonb_array_length(p_perfis)>800 OR jsonb_array_length(p_acessorios)>1200 OR
     jsonb_array_length(p_decisoes)>400 THEN
    RAISE EXCEPTION 'Arquivo CEM acima do limite de importação segura.'; END IF;
  v_materials_selected:=jsonb_array_length(p_perfis)+jsonb_array_length(p_acessorios)>0;
  IF NOT v_materials_selected AND jsonb_array_length(p_decisoes)>0
  THEN RAISE EXCEPTION 'Há conciliações sem materiais selecionados.'; END IF;
  -- Serializa tentativas simultâneas de importação do mesmo código/empresa.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_empresa_id::text||'|'||v_codigo,0));
  IF EXISTS (SELECT 1 FROM public.obras
     WHERE empresa_id=p_empresa_id AND arquivada_em IS NULL
       AND upper(btrim(codigo))=v_codigo)
  THEN RAISE EXCEPTION 'Esta obra já está cadastrada no EWGEST (%). Nenhum item foi duplicado.',v_codigo;
  END IF;
  -- Reutiliza o cadastro protegido existente, que também configura o local de estoque.
  v_obra_result:=public.ew_criar_obra_estoque(p_empresa_id,v_nome,v_codigo);
  v_obra_id:=(v_obra_result->>'id')::uuid;
  IF v_obra_id IS NULL THEN RAISE EXCEPTION 'Não foi possível confirmar o cadastro da obra.';END IF;
  UPDATE public.obras SET cliente=nullif(v_cliente,'') WHERE id=v_obra_id AND empresa_id=p_empresa_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Não foi possível atualizar o cliente da obra.'; END IF;
  FOR v_row IN SELECT value FROM jsonb_array_elements(p_esquadrias) LOOP
    IF jsonb_typeof(v_row) IS DISTINCT FROM 'object' OR
       jsonb_typeof(v_row->'quantidade') IS DISTINCT FROM 'number' OR
       jsonb_typeof(v_row->'largura_mm') IS DISTINCT FROM 'number' OR
       jsonb_typeof(v_row->'altura_mm') IS DISTINCT FROM 'number'
    THEN RAISE EXCEPTION 'Esquadria incompleta no ZIP.'; END IF;
    v_codigo_esq:=btrim(coalesce(v_row->>'codigo',''));
    v_descricao:=btrim(coalesce(v_row->>'descricao',''));
    v_localizacao:=btrim(coalesce(v_row->>'localizacao',''));
    v_rotulo:=btrim(coalesce(v_row->>'referencia_tipologia',''));
    v_itemobra:=nullif(btrim(coalesce(v_row->>'cem_itemobra','')),'');
    v_qtd:=(v_row->>'quantidade')::numeric;
    v_largura:=(v_row->>'largura_mm')::numeric;
    v_altura:=(v_row->>'altura_mm')::numeric;
    IF length(v_codigo_esq) NOT BETWEEN 1 AND 100 OR length(v_descricao)>1000 OR
       length(v_localizacao)>500 OR length(v_rotulo)>150 OR
       (v_itemobra IS NOT NULL AND length(v_itemobra)>80) OR
       v_qtd<>trunc(v_qtd) OR v_qtd NOT BETWEEN 1 AND 100000 OR
       v_largura<=0 OR v_largura>100000 OR v_altura<=0 OR v_altura>100000
    THEN RAISE EXCEPTION 'Dados inválidos da esquadria %: confira medidas e quantidade.',v_codigo_esq; END IF;
    IF v_itemobra IS NOT NULL THEN
      IF v_itemobra = ANY(v_seen_itemobra) THEN
        RAISE EXCEPTION 'ITEMOBRA % duplicado na importação da obra %.', v_itemobra, v_codigo;
      END IF;
      v_seen_itemobra := array_append(v_seen_itemobra, v_itemobra);
    END IF;
    v_modulos:=NULL;
    IF jsonb_typeof(v_row->'quantidade_modulos')='number' AND
       (v_row->>'quantidade_modulos')::numeric BETWEEN 1 AND 100 AND
       (v_row->>'quantidade_modulos')::numeric=trunc((v_row->>'quantidade_modulos')::numeric)
    THEN v_modulos:=(v_row->>'quantidade_modulos')::integer;END IF;
    IF (v_row ? 'composicao') OR v_itemobra IS NOT NULL THEN
      v_has_composition:=true;
    END IF;
    INSERT INTO public.esquadrias(
      empresa_id,obra_id,codigo,descricao,localizacao,largura_mm,altura_mm,quantidade,
      qtd_liberada,qtd_fabricada,rotulo_tipologia_relatorio,quantidade_modulos,
      reconhecimento_regra_cem_id,cem_itemobra)
    VALUES(p_empresa_id,v_obra_id,v_codigo_esq,nullif(v_descricao,''),nullif(v_localizacao,''),
      v_largura,v_altura,v_qtd::integer,0,0,
      nullif(v_rotulo,''),v_modulos,public.ew_buscar_regra_cem(p_empresa_id,v_descricao,v_modulos),
      v_itemobra) RETURNING id INTO v_esquadria_id;
    v_esquadrias_ids:=v_esquadrias_ids||jsonb_build_array(v_esquadria_id);
    v_geradas:=v_geradas+1;
  END LOOP;
  IF v_materials_selected THEN
    -- Chamada transacional: erro em qualquer material desfaz TUDO, inclusive obra e esquadrias.
    v_material_result:=public.ew_importar_cem_conciliado(
      p_empresa_id,v_codigo,p_perfis,p_acessorios,p_operacao_id,p_decisoes);
    IF (v_material_result->>'esquadrias_alteradas')::integer<>0 OR
       (v_material_result->>'estoque_fisico_alterado')::boolean IS DISTINCT FROM false
    THEN RAISE EXCEPTION 'A importação de materiais não garantiu a preservação do estoque.';END IF;
  END IF;
  IF v_has_composition THEN
    -- Grava composição individual na mesma transação após reconciliação de materiais/variações.
    v_comp_result:=public.ew_gravar_composicao_esquadrias_cem(
      p_empresa_id,v_obra_id,v_esquadrias_ids,p_esquadrias,'IMPORTACAO_CEM',p_operacao_id);
  END IF;
  RETURN jsonb_build_object(
    'obra_criada',true,'obra_id',v_obra_id,'codigo_obra',v_codigo,
    'nome_obra',v_nome,'cliente',nullif(v_cliente,''),
    'esquadrias_novas',v_geradas,'esquadrias_ids',v_esquadrias_ids,
    'perfis_novos',coalesce((v_material_result->>'perfis_novos')::integer,0),
    'perfis_existentes',coalesce((v_material_result->>'perfis_existentes')::integer,0),
    'acessorios_novos',coalesce((v_material_result->>'acessorios_novos')::integer,0),
    'acessorios_existentes',coalesce((v_material_result->>'acessorios_existentes')::integer,0),
    'variacoes_novas',coalesce((v_material_result->>'variacoes_novas')::integer,0),
    'vinculos_por_obra',coalesce((v_material_result->>'vinculos_por_obra')::integer,0),
    'composicoes_gravadas',coalesce((v_comp_result->>'composicoes_gravadas')::integer,0),
    'composicoes_completas',coalesce((v_comp_result->>'composicoes_completas')::integer,0),
    'composicoes_parciais',coalesce((v_comp_result->>'composicoes_parciais')::integer,0),
    'variantes_internas_vinculadas',coalesce((v_comp_result->>'variantes_internas_vinculadas')::integer,0),
    'estoque_fisico_alterado',false);
END;
$function$;

-- 7. RPC para recuperação segura da composição de obras anteriormente importadas pelo ZIP original.
--    Somente vincula correspondências inequívocas; nunca altera estoque, financeiro, liberações ou catálogos;
--    nunca sobrescreve composições históricas completas nem cria vínculos ITEMOBRA duplicados.
CREATE OR REPLACE FUNCTION public.ew_recuperar_composicao_obra_cem(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_vinculos jsonb,
  p_operacao_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_row jsonb;
  v_esq_id uuid;
  v_itemobra text;
  v_status_atual text;
  v_itemobra_atual text;
  v_codigo_atual text;
  v_seen_esq uuid[] := ARRAY[]::uuid[];
  v_seen_itemobra text[] := ARRAY[]::text[];
  v_ids jsonb := '[]'::jsonb;
  v_payload jsonb := '[]'::jsonb;
  v_ignoradas_completas integer := 0;
  v_comp_result jsonb := '{}'::jsonb;
BEGIN
  IF v_uid IS NULL OR p_empresa_id IS NULL OR p_obra_id IS NULL OR p_operacao_id IS NULL THEN
    RAISE EXCEPTION 'Parâmetros inválidos para recuperação de composição.';
  END IF;
  PERFORM public.ew_exigir_sessao_atual();
  IF NOT public.ew_pode(p_empresa_id, 'obras.importar') THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: obras.importar' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.usuarios_empresas ue
    WHERE ue.usuario_id = v_uid AND ue.empresa_id = p_empresa_id
      AND ue.perfil = 'administrador'
  ) THEN
    RAISE EXCEPTION 'Somente um ADM autenticado pode recuperar composição de obra legada.';
  END IF;
  IF jsonb_typeof(p_vinculos) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_vinculos) NOT BETWEEN 1 AND 1500 THEN
    RAISE EXCEPTION 'Informe entre 1 e 1500 vínculos inequívocos para recuperação.';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cem-comp-obra|' || p_empresa_id::text || '|' || p_obra_id::text, 70280)
  );

  IF NOT EXISTS (
    SELECT 1 FROM public.obras o
    WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id AND o.arquivada_em IS NULL
  ) THEN
    RAISE EXCEPTION 'Obra não encontrada ou arquivada para esta empresa.';
  END IF;

  FOR v_row IN SELECT value FROM jsonb_array_elements(p_vinculos) LOOP
    IF jsonb_typeof(v_row) <> 'object' OR nullif(btrim(coalesce(v_row ->> 'esquadria_id', '')), '') IS NULL THEN
      RAISE EXCEPTION 'Vínculo de esquadria inválido na recuperação.';
    END IF;
    v_esq_id := (v_row ->> 'esquadria_id')::uuid;
    v_itemobra := nullif(btrim(coalesce(v_row ->> 'cem_itemobra', '')), '');
    IF v_itemobra IS NULL OR char_length(v_itemobra) > 80 THEN
      RAISE EXCEPTION 'ITEMOBRA obrigatório e válido para vincular composição legada.';
    END IF;
    IF v_esq_id = ANY(v_seen_esq) THEN
      RAISE EXCEPTION 'Esquadria repetida no lote de recuperação.';
    END IF;
    IF v_itemobra = ANY(v_seen_itemobra) THEN
      RAISE EXCEPTION 'ITEMOBRA % repetido no lote de recuperação.', v_itemobra;
    END IF;
    v_seen_esq := array_append(v_seen_esq, v_esq_id);
    v_seen_itemobra := array_append(v_seen_itemobra, v_itemobra);

    SELECT composicao_status, cem_itemobra, codigo
      INTO v_status_atual, v_itemobra_atual, v_codigo_atual
      FROM public.esquadrias
     WHERE id = v_esq_id AND empresa_id = p_empresa_id AND obra_id = p_obra_id
       FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Esquadria não pertence à obra selecionada.';
    END IF;

    -- Idempotência: preserva composições históricas já completas sem sobrescrevê-las.
    IF v_status_atual = 'COMPLETA' THEN
      v_ignoradas_completas := v_ignoradas_completas + 1;
      CONTINUE;
    END IF;

    -- Nunca permite reatribuir ITEMOBRA divergente nem duplicar ITEMOBRA já vinculado a outra esquadria da obra.
    IF v_itemobra_atual IS NOT NULL AND v_itemobra_atual <> v_itemobra THEN
      RAISE EXCEPTION 'A esquadria % já está vinculada ao ITEMOBRA % e não pode ser reatribuída para %.',
        v_codigo_atual, v_itemobra_atual, v_itemobra;
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.esquadrias e2
       WHERE e2.empresa_id = p_empresa_id AND e2.obra_id = p_obra_id
         AND e2.cem_itemobra = v_itemobra AND e2.id <> v_esq_id
    ) THEN
      RAISE EXCEPTION 'ITEMOBRA % já está vinculado a outra esquadria desta obra.', v_itemobra;
    END IF;

    v_ids := v_ids || jsonb_build_array(v_esq_id);
    v_payload := v_payload || jsonb_build_array(v_row);
  END LOOP;

  IF jsonb_array_length(v_ids) > 0 THEN
    v_comp_result := public.ew_gravar_composicao_esquadrias_cem(
      p_empresa_id, p_obra_id, v_ids, v_payload, 'RECUPERACAO_ZIP_LEGADO', p_operacao_id
    );
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'obra_id', p_obra_id,
    'esquadrias_atualizadas', coalesce((v_comp_result ->> 'composicoes_gravadas')::integer, 0),
    'composicoes_completas', coalesce((v_comp_result ->> 'composicoes_completas')::integer, 0),
    'composicoes_parciais', coalesce((v_comp_result ->> 'composicoes_parciais')::integer, 0),
    'itens_vinculados', coalesce((v_comp_result ->> 'itens_vinculados')::integer, 0),
    'itens_sem_vinculo', coalesce((v_comp_result ->> 'itens_sem_vinculo')::integer, 0),
    'variantes_internas_vinculadas', coalesce((v_comp_result ->> 'variantes_internas_vinculadas')::integer, 0),
    'ja_completas_preservadas', v_ignoradas_completas,
    'estoque_fisico_alterado', false,
    'financeiro_alterado', false,
    'liberacoes_alteradas', false
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_recuperar_composicao_obra_cem(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_recuperar_composicao_obra_cem(uuid, uuid, jsonb, uuid) TO authenticated;

-- 8. RPC de consulta da composição individual de materiais por esquadria (somente leitura).
CREATE OR REPLACE FUNCTION public.ew_consultar_composicao_esquadria(
  p_empresa_id uuid,
  p_esquadria_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_esq record;
  v_var record;
  v_itens jsonb;
BEGIN
  IF p_empresa_id IS NULL OR p_esquadria_id IS NULL THEN
    RAISE EXCEPTION 'Empresa ou esquadria inválida.';
  END IF;
  PERFORM public.ew_exigir_sessao_atual();
  IF NOT public.ew_pode(p_empresa_id, 'obras.consultar') THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: obras.consultar' USING ERRCODE = '42501';
  END IF;

  SELECT e.id, e.empresa_id, e.obra_id, e.codigo, e.descricao, e.localizacao,
         e.largura_mm, e.altura_mm, e.quantidade, e.tipologia_id,
         e.rotulo_tipologia_relatorio, e.cem_itemobra, e.composicao_status,
         e.variante_interna_id, e.composicao_atualizada_em
    INTO v_esq
    FROM public.esquadrias e
   WHERE e.id = p_esquadria_id AND e.empresa_id = p_empresa_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Esquadria não encontrada nesta empresa.';
  END IF;

  IF v_esq.variante_interna_id IS NOT NULL THEN
    SELECT id, versao_algoritmo, assinatura_hash
      INTO v_var
      FROM public.ew_esquadrias_variantes
     WHERE id = v_esq.variante_interna_id AND empresa_id = p_empresa_id;
  END IF;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'id', ci.id,
      'ordem', ci.ordem,
      'cem_itemobra', ci.cem_itemobra,
      'tipo', ci.tipo,
      'perfil_id', ci.perfil_id,
      'acessorio_id', ci.acessorio_id,
      'variacao_id', ci.variacao_id,
      'codigo_cem', ci.codigo_cem,
      'codigo_catalogo', coalesce(p.codigo, a.codigo),
      'fabricante', coalesce(nullif(coalesce(p.fabricante, a.fabricante), ''), ci.fabricante_cem),
      'descricao', coalesce(nullif(coalesce(p.descricao, a.descricao), ''), ci.descricao_cem),
      'acabamento', coalesce(v.acabamento, ci.acabamento),
      'cor', coalesce(v.cor, ci.cor),
      'codigo_cor', coalesce(v.codigo_cor, ci.codigo_cor),
      'unidade', ci.unidade,
      'comprimento_corte_mm', ci.comprimento_corte_mm,
      'quantidade_calculo_total', ci.quantidade_calculo_total,
      'quantidade_calculo_unitaria', ci.quantidade_calculo_unitaria,
      'linhas_calculo', ci.linhas_calculo,
      'status_vinculo', ci.status_vinculo,
      'origem', ci.origem
    )
    ORDER BY ci.ordem
  ), '[]'::jsonb)
  INTO v_itens
  FROM public.ew_esquadrias_composicao_itens ci
  LEFT JOIN public.ew_perfis p
    ON p.id = ci.perfil_id AND p.empresa_id = p_empresa_id
  LEFT JOIN public.ew_acessorios a
    ON a.id = ci.acessorio_id AND a.empresa_id = p_empresa_id
  LEFT JOIN public.ew_materiais_variacoes v
    ON v.id = ci.variacao_id AND v.empresa_id = p_empresa_id
  WHERE ci.empresa_id = p_empresa_id
    AND ci.obra_id = v_esq.obra_id
    AND ci.esquadria_id = v_esq.id;

  RETURN jsonb_build_object(
    'esquadria', jsonb_build_object(
      'id', v_esq.id,
      'obra_id', v_esq.obra_id,
      'codigo', v_esq.codigo,
      'descricao', v_esq.descricao,
      'localizacao', v_esq.localizacao,
      'largura_mm', v_esq.largura_mm,
      'altura_mm', v_esq.altura_mm,
      'quantidade', v_esq.quantidade,
      'cem_itemobra', v_esq.cem_itemobra,
      'composicao_status', v_esq.composicao_status,
      'composicao_atualizada_em', v_esq.composicao_atualizada_em,
      'variante_interna_id', v_esq.variante_interna_id,
      'variante_versao', CASE WHEN v_esq.variante_interna_id IS NOT NULL THEN v_var.versao_algoritmo ELSE NULL END,
      'variante_assinatura_curta', CASE WHEN v_esq.variante_interna_id IS NOT NULL THEN left(v_var.assinatura_hash, 12) ELSE NULL END
    ),
    'itens', v_itens
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_consultar_composicao_esquadria(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_consultar_composicao_esquadria(uuid, uuid) TO authenticated;

-- 9. RPC de consulta do estoque físico real dos materiais da esquadria para aviso na liberação.
--    Somente leitura: nunca baixa, reserva ou transfere estoque; considera apenas
--    ew_estoque_obras_movimentos da própria empresa e obra, distinguindo galpão selecionado
--    de outros galpões da mesma obra.
CREATE OR REPLACE FUNCTION public.ew_consultar_estoque_composicao_esquadria(
  p_empresa_id uuid,
  p_esquadria_id uuid,
  p_local_estoque text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_esq record;
  v_local text := nullif(upper(btrim(coalesce(p_local_estoque, ''))), '');
  v_itens jsonb;
BEGIN
  IF p_empresa_id IS NULL OR p_esquadria_id IS NULL THEN
    RAISE EXCEPTION 'Empresa ou esquadria inválida.';
  END IF;
  PERFORM public.ew_exigir_sessao_atual();
  IF NOT (
    public.ew_pode(p_empresa_id, 'liberacoes.criar')
    OR public.ew_pode(p_empresa_id, 'estoque.consultar')
  ) THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: liberacoes.criar/estoque.consultar' USING ERRCODE = '42501';
  END IF;

  SELECT e.id, e.empresa_id, e.obra_id, e.codigo, e.largura_mm, e.altura_mm,
         e.quantidade, e.composicao_status, e.cem_itemobra
    INTO v_esq
    FROM public.esquadrias e
   WHERE e.id = p_esquadria_id AND e.empresa_id = p_empresa_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Esquadria não encontrada nesta empresa.';
  END IF;

  WITH comp_agrupada AS (
    SELECT
      min(ci.ordem) AS ordem_min,
      ci.tipo,
      ci.perfil_id,
      ci.acessorio_id,
      ci.variacao_id,
      ci.status_vinculo,
      min(ci.codigo_cem) AS codigo_cem,
      min(ci.fabricante_cem) AS fabricante_cem,
      min(ci.descricao_cem) AS descricao_cem,
      min(ci.acabamento) AS acabamento,
      min(ci.cor) AS cor,
      min(ci.codigo_cor) AS codigo_cor,
      min(ci.unidade) AS unidade_calculo,
      CASE WHEN bool_and(ci.quantidade_calculo_total IS NULL) THEN NULL
           ELSE sum(coalesce(ci.quantidade_calculo_total, 0))
      END AS qtd_calculo_total,
      coalesce(bool_or(ci.quantidade_calculo_total IS NOT NULL AND ci.quantidade_calculo_total > 0), false) AS tem_qtd_positiva,
      count(*)::integer AS linhas_composicao
    FROM public.ew_esquadrias_composicao_itens ci
    WHERE ci.empresa_id = p_empresa_id
      AND ci.obra_id = v_esq.obra_id
      AND ci.esquadria_id = v_esq.id
    GROUP BY ci.tipo, ci.perfil_id, ci.acessorio_id, ci.variacao_id, ci.status_vinculo,
             CASE WHEN ci.variacao_id IS NULL THEN ci.codigo_cem || '|' || ci.acabamento || '|' || ci.cor ELSE '' END
  ),
  saldos_fisicos_local AS (
    SELECT
      m.variacao_id,
      upper(btrim(coalesce(nullif(m.local_estoque, ''), 'IMBIRIBEIRA'))) AS local_estoque,
      m.unidade,
      sum(m.quantidade_delta) AS saldo
    FROM public.ew_estoque_obras_movimentos m
    WHERE m.empresa_id = p_empresa_id
      AND m.obra_id = v_esq.obra_id
      AND m.variacao_id IN (SELECT DISTINCT variacao_id FROM comp_agrupada WHERE variacao_id IS NOT NULL)
    GROUP BY m.variacao_id, upper(btrim(coalesce(nullif(m.local_estoque, ''), 'IMBIRIBEIRA'))), m.unidade
  ),
  saldos_por_var AS (
    SELECT
      s.variacao_id,
      sum(CASE WHEN s.saldo > 0 THEN s.saldo ELSE 0 END) AS saldo_geral_obra,
      sum(CASE WHEN v_local IS NOT NULL AND s.local_estoque = v_local AND s.saldo > 0 THEN s.saldo ELSE 0 END) AS saldo_no_galpao,
      coalesce(jsonb_agg(
        jsonb_build_object('local_estoque', s.local_estoque, 'unidade', s.unidade, 'saldo', s.saldo)
        ORDER BY s.local_estoque, s.unidade
      ) FILTER (WHERE s.saldo > 0), '[]'::jsonb) AS galpoes_com_saldo,
      coalesce(jsonb_agg(
        jsonb_build_object('local_estoque', s.local_estoque, 'unidade', s.unidade, 'saldo', s.saldo)
        ORDER BY s.local_estoque, s.unidade
      ) FILTER (WHERE v_local IS NOT NULL AND s.local_estoque <> v_local AND s.saldo > 0), '[]'::jsonb) AS outros_galpoes_com_saldo
    FROM saldos_fisicos_local s
    GROUP BY s.variacao_id
  )
  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'tipo', c.tipo,
      'perfil_id', c.perfil_id,
      'acessorio_id', c.acessorio_id,
      'variacao_id', c.variacao_id,
      'status_vinculo', c.status_vinculo,
      'codigo', coalesce(p.codigo, a.codigo, c.codigo_cem),
      'fabricante', coalesce(nullif(coalesce(p.fabricante, a.fabricante), ''), c.fabricante_cem),
      'descricao', coalesce(nullif(coalesce(p.descricao, a.descricao), ''), c.descricao_cem),
      'acabamento', coalesce(v.acabamento, c.acabamento),
      'cor', coalesce(v.cor, c.cor),
      'unidade_calculo', c.unidade_calculo,
      'qtd_calculo_total', c.qtd_calculo_total,
      'tem_qtd_positiva', coalesce(c.tem_qtd_positiva, false),
      'linhas_composicao', c.linhas_composicao,
      'saldo_geral_obra', coalesce(sv.saldo_geral_obra, 0),
      'saldo_no_galpao', CASE WHEN v_local IS NOT NULL THEN coalesce(sv.saldo_no_galpao, 0) ELSE NULL END,
      'galpoes_com_saldo', coalesce(sv.galpoes_com_saldo, '[]'::jsonb),
      'outros_galpoes_com_saldo', coalesce(sv.outros_galpoes_com_saldo, '[]'::jsonb),
      'suficiencia_confirmada', false,
      'status_estoque', CASE
        WHEN c.status_vinculo <> 'VINCULADO' OR c.variacao_id IS NULL THEN 'SEM_VINCULO'
        WHEN NOT coalesce(c.tem_qtd_positiva, false) THEN 'SEM_NECESSIDADE_CONFIRMADA'
        WHEN v_local IS NOT NULL THEN
          CASE
            WHEN coalesce(sv.saldo_no_galpao, 0) > 0 THEN 'SALDO_POSITIVO'
            WHEN jsonb_array_length(coalesce(sv.outros_galpoes_com_saldo, '[]'::jsonb)) > 0 THEN 'SOMENTE_OUTRO_GALPAO'
            ELSE 'ZERADO'
          END
        ELSE
          CASE
            WHEN coalesce(sv.saldo_geral_obra, 0) > 0 THEN 'SALDO_POSITIVO'
            ELSE 'ZERADO'
          END
      END
    )
    ORDER BY c.ordem_min
  ), '[]'::jsonb)
  INTO v_itens
  FROM comp_agrupada c
  LEFT JOIN public.ew_perfis p
    ON p.id = c.perfil_id AND p.empresa_id = p_empresa_id
  LEFT JOIN public.ew_acessorios a
    ON a.id = c.acessorio_id AND a.empresa_id = p_empresa_id
  LEFT JOIN public.ew_materiais_variacoes v
    ON v.id = c.variacao_id AND v.empresa_id = p_empresa_id
  LEFT JOIN saldos_por_var sv
    ON sv.variacao_id = c.variacao_id;

  RETURN jsonb_build_object(
    'esquadria_id', v_esq.id,
    'obra_id', v_esq.obra_id,
    'codigo_esquadria', v_esq.codigo,
    'composicao_status', v_esq.composicao_status,
    'escopo_galpao', v_local,
    'escopo_tipo', CASE WHEN v_local IS NOT NULL THEN 'GALPAO_OBRA' ELSE 'GERAL_OBRA' END,
    'consulta_completa', true,
    'itens', v_itens
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_consultar_estoque_composicao_esquadria(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_consultar_estoque_composicao_esquadria(uuid, uuid, text) TO authenticated;

COMMIT;
