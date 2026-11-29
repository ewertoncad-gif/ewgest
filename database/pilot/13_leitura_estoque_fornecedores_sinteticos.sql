-- Exclusivo do piloto evvoqgkldmpesmyyivzt; nunca produção.
-- Nenhuma alteração de flags, nenhum grant novo, nenhuma política de escrita.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $guard$
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas)<>2
 OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relname IN ('ew_estoque_movimentacoes','ew_estoque_obras_movimentos','ew_locais_fisicos','ew_fornecedores') AND c.relrowsecurity AND NOT has_table_privilege('anon',c.oid,'SELECT'))<>4
 OR EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename IN ('ew_estoque_movimentacoes','ew_estoque_obras_movimentos','ew_locais_fisicos'))
 THEN RAISE EXCEPTION 'Estado ou proteção do piloto divergente'; END IF;
END $guard$;
-- ew_pode exige vínculo ativo, flag configurada e sessão atual.
CREATE POLICY piloto_estoque_leitura ON public.ew_estoque_movimentacoes
 FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'estoque.consultar'));
CREATE POLICY piloto_estoque_obra_leitura ON public.ew_estoque_obras_movimentos
 FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'estoque.consultar'));
-- Locais físicos são referências utilizadas também por compras e recebimento.
CREATE POLICY piloto_locais_leitura ON public.ew_locais_fisicos
 FOR SELECT TO authenticated USING(
 public.ew_pode(empresa_id,'estoque.consultar') OR public.ew_pode(empresa_id,'estoque.gerenciar_locais')
 OR public.ew_pode(empresa_id,'compras.consultar') OR public.ew_pode(empresa_id,'compras.receber')
 OR public.ew_pode(empresa_id,'estoque.receber') OR public.ew_pode(empresa_id,'liberacoes.criar')
 OR public.ew_pode(empresa_id,'romaneios.emitir') OR public.ew_pode(empresa_id,'romaneios.transferir'));
-- Não ampliar a política de vínculo existente de fornecedores.
CREATE POLICY piloto_fornecedores_flag ON public.ew_fornecedores AS RESTRICTIVE
 FOR SELECT TO authenticated USING(
 public.ew_pode(empresa_id,'compras.consultar') OR public.ew_pode(empresa_id,'compras.receber')
 OR public.ew_pode(empresa_id,'compras.gerenciar_grupos') OR public.ew_pode(empresa_id,'estoque.receber')
 OR public.ew_pode(empresa_id,'cadastros.consultar') OR public.ew_pode(empresa_id,'financeiro.consultar'));
-- Somente catálogo fictício, sem contato pessoal, pedido ou movimento de estoque.
INSERT INTO public.ew_fornecedores(empresa_id,nome,ativo)
SELECT p.empresa_id,'FORNECEDOR SINTETICO '||p.codigo||' - '||v.nome,true
FROM ew_financeiro_interna.piloto_empresas_sinteticas p
CROSS JOIN (VALUES ('PERFIS 01'),('PERFIS 02')) v(nome)
WHERE NOT EXISTS (SELECT 1 FROM public.ew_fornecedores f WHERE f.empresa_id=p.empresa_id AND f.nome='FORNECEDOR SINTETICO '||p.codigo||' - '||v.nome);
-- Classificação comercial exige RPC autenticada e autoria real; não forjar autoria.
NOTIFY pgrst,'reload schema';
COMMIT;
