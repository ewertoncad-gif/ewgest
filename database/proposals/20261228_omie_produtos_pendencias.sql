-- EWGEST — Proposta de tabela dedicada para pendências e itens ignorados no envio de produtos ao OMIE.
-- STATUS: PROPOSTO (NÃO aplicar em produção sem autorização explícita).
-- Compatibilidade: a Edge Function ewgest-omie opera imediatamente com fallback seguro
-- em ew_omie_sync_historico e passa a utilizar esta tabela automaticamente após sua aplicação.
-- Preserva 100% dos dados originais das obras, vínculos existentes e históricos.

BEGIN;

CREATE TABLE IF NOT EXISTS public.ew_omie_produtos_pendencias (
  empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
  obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
  codigo_produto text NOT NULL CHECK (char_length(btrim(codigo_produto)) BETWEEN 1 AND 80),
  grupo text NOT NULL DEFAULT 'Outros',
  descricao text NOT NULL DEFAULT '',
  decisao text NOT NULL DEFAULT 'pendente' CHECK (decisao IN ('pendente', 'ignorado')),
  motivo text NOT NULL DEFAULT '',
  categoria_erro text NOT NULL DEFAULT '',
  confirmacao_incerta boolean NOT NULL DEFAULT false,
  vinculo_fornecedor_pendente boolean NOT NULL DEFAULT false,
  atualizado_por uuid NOT NULL,
  atualizado_em timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (empresa_id, obra_id, codigo_produto)
);

ALTER TABLE public.ew_omie_produtos_pendencias
  ADD COLUMN IF NOT EXISTS vinculo_fornecedor_pendente boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS idx_ew_omie_prod_pend_obra
  ON public.ew_omie_produtos_pendencias(empresa_id, obra_id, decisao);

-- Migração idempotente das decisões já salvas no fallback ew_omie_sync_historico
-- (preserva integralmente pendências e itens ignorados anteriores à criação desta tabela).
INSERT INTO public.ew_omie_produtos_pendencias (
  empresa_id,
  obra_id,
  codigo_produto,
  grupo,
  descricao,
  decisao,
  motivo,
  categoria_erro,
  confirmacao_incerta,
  vinculo_fornecedor_pendente,
  atualizado_por,
  atualizado_em
)
SELECT
  h.empresa_id,
  h.obra_id,
  btrim(COALESCE(NULLIF(kv.value->>'codigo', ''), kv.key)) AS codigo_produto,
  COALESCE(NULLIF(btrim(kv.value->>'grupo'), ''), 'Outros') AS grupo,
  COALESCE(btrim(kv.value->>'descricao'), '') AS descricao,
  CASE WHEN kv.value->>'decisao' = 'ignorado' THEN 'ignorado' ELSE 'pendente' END AS decisao,
  COALESCE(btrim(kv.value->>'motivo'), '') AS motivo,
  COALESCE(btrim(kv.value->>'categoria_erro'), '') AS categoria_erro,
  COALESCE((kv.value->>'confirmacao_incerta')::boolean, false) AS confirmacao_incerta,
  COALESCE((kv.value->>'vinculo_fornecedor_pendente')::boolean, false) AS vinculo_fornecedor_pendente,
  h.executado_por AS atualizado_por,
  COALESCE(NULLIF(kv.value->>'atualizado_em', '')::timestamptz, h.executado_em, now()) AS atualizado_em
FROM public.ew_omie_sync_historico h
CROSS JOIN LATERAL jsonb_each(COALESCE(h.detalhes->'itens', '{}'::jsonb)) AS kv(key, value)
WHERE h.acao = 'pendencias_produtos_estado'
  AND h.obra_id IS NOT NULL
  AND jsonb_typeof(h.detalhes->'itens') = 'object'
  AND COALESCE((h.detalhes->>'migrado_tabela')::boolean, false) = false
  AND char_length(btrim(COALESCE(NULLIF(kv.value->>'codigo', ''), kv.key))) BETWEEN 1 AND 80
ON CONFLICT (empresa_id, obra_id, codigo_produto) DO NOTHING;

UPDATE public.ew_omie_sync_historico
SET detalhes = jsonb_set(
  COALESCE(detalhes, '{}'::jsonb),
  '{migrado_tabela}',
  'true'::jsonb,
  true
)
WHERE acao = 'pendencias_produtos_estado'
  AND obra_id IS NOT NULL
  AND COALESCE((detalhes->>'migrado_tabela')::boolean, false) = false;

ALTER TABLE public.ew_omie_produtos_pendencias ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.ew_omie_produtos_pendencias FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT USAGE ON SCHEMA public TO service_role;
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.ew_omie_produtos_pendencias TO service_role;
  END IF;
END $$;

COMMIT;
