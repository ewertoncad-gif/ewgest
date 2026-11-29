-- Exclusivo do projeto piloto evvoqgkldmpesmyyivzt; nunca produção.
-- Índices não únicos para consultas por empresa/obra. Sem alterações de dados.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas)<>2
 OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 THEN RAISE EXCEPTION 'Ambiente piloto divergente'; END IF;
END $guard$;
CREATE INDEX piloto_mov_estoque_empresa_idx ON public.ew_estoque_movimentacoes(empresa_id);
CREATE INDEX piloto_mov_obra_empresa_obra_variacao_idx ON public.ew_estoque_obras_movimentos(empresa_id,obra_id,variacao_id);
CREATE INDEX piloto_locais_empresa_nome_idx ON public.ew_locais_fisicos(empresa_id,nome);
COMMIT;
