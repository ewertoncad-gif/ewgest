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
  atualizado_por uuid NOT NULL,
  atualizado_em timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (empresa_id, obra_id, codigo_produto)
);

CREATE INDEX IF NOT EXISTS idx_ew_omie_prod_pend_obra
  ON public.ew_omie_produtos_pendencias(empresa_id, obra_id, decisao);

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
