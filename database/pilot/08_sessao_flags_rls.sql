-- Exclusivo do projeto piloto evvoqgkldmpesmyyivzt; não aplicar em produção.
BEGIN;
DO $guard$ BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.obras) OR EXISTS(SELECT 1 FROM storage.objects) THEN RAISE EXCEPTION 'Ambiente piloto divergente'; END IF;
END $guard$;
-- Restrições cumulativas: não ampliam os grants nem substituem as políticas existentes.
DO $gate$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['obras','esquadrias','ew_estoques_locais','ew_obra_orcamento','ew_obra_orcamento_niveis'] LOOP
 EXECUTE format('CREATE POLICY piloto_sessao_obrigatoria ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING ((SELECT public.ew_sessao_eh_atual())) WITH CHECK ((SELECT public.ew_sessao_eh_atual()))',t);
 END LOOP;
END $gate$;
CREATE POLICY piloto_flag_consulta ON public.obras AS RESTRICTIVE FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_flag_consulta ON public.esquadrias AS RESTRICTIVE FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_flag_consulta ON public.ew_estoques_locais AS RESTRICTIVE FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'estoque.consultar') OR public.ew_pode(empresa_id,'estoque.gerenciar_locais'));
CREATE POLICY piloto_flag_consulta ON public.ew_obra_orcamento AS RESTRICTIVE FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'financeiro.consultar'));
CREATE POLICY piloto_flag_consulta ON public.ew_obra_orcamento_niveis AS RESTRICTIVE FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'financeiro.consultar'));
NOTIFY pgrst,'reload schema';
COMMIT;
