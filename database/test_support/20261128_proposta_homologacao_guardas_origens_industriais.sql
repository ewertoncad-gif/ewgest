-- PROPOSTA restrita a fixture. Dependência #204. Não aplicar ao Supabase.
-- As rotinas vigentes de vínculo, classificação, rateio e estorno já bloqueiam as linhas
-- de origem/título antes da escrita. Guardas não adquirem locks na ordem inversa.
CREATE FUNCTION ew_financeiro_interna.guardar_origem_folha_vinculada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF TG_OP='UPDATE' THEN
  IF (OLD.empresa_id,OLD.id,OLD.galpao_id,OLD.competencia,OLD.salarios,OLD.encargos,OLD.beneficios,OLD.estornado_em)
   IS NOT DISTINCT FROM (NEW.empresa_id,NEW.id,NEW.galpao_id,NEW.competencia,NEW.salarios,NEW.encargos,NEW.beneficios,NEW.estornado_em) THEN RETURN NEW;END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=OLD.empresa_id AND v.tipo='FOLHA' AND v.origem_id=OLD.id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Estorne o vínculo industrial antes de alterar a folha';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END;$fn$;
CREATE FUNCTION ew_financeiro_interna.guardar_titulo_industrial_vinculado()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF TG_OP='UPDATE' THEN
  IF (OLD.empresa_id,OLD.id,OLD.tipo,OLD.origem_tipo,OLD.galpao_id,OLD.centro_custo,OLD.competencia,OLD.valor_centavos,OLD.cancelado_em)
   IS NOT DISTINCT FROM (NEW.empresa_id,NEW.id,NEW.tipo,NEW.origem_tipo,NEW.galpao_id,NEW.centro_custo,NEW.competencia,NEW.valor_centavos,NEW.cancelado_em) THEN RETURN NEW;END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=OLD.empresa_id AND v.titulo_id=OLD.id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Estorne o vínculo industrial antes de alterar o título';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END;$fn$;
CREATE FUNCTION ew_financeiro_interna.guardar_classificacao_industrial_vinculada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Estorne o vínculo industrial antes de revisar a classificação';
 END IF;
 RETURN NEW;
END;$fn$;
CREATE FUNCTION ew_financeiro_interna.guardar_ocorrencia_industrial_vinculada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=OLD.empresa_id AND v.tipo='MANUTENCAO' AND v.origem_id=OLD.id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Estorne o vínculo industrial antes de alterar a ocorrência';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END;$fn$;
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_origem_industrial()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO') THEN
  RAISE EXCEPTION 'Origem industrial divergente; revise a conciliação';
 END IF;RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_origem_folha_vinculada BEFORE UPDATE OR DELETE ON ew_financeiro_interna.folhas_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_origem_folha_vinculada();
CREATE TRIGGER guardar_titulo_industrial_vinculado BEFORE UPDATE OR DELETE ON ew_financeiro_interna.titulos FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_titulo_industrial_vinculado();
CREATE TRIGGER guardar_classificacao_industrial_vinculada BEFORE INSERT ON ew_financeiro_interna.classificacoes_resultado FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_classificacao_industrial_vinculada();
CREATE TRIGGER guardar_ocorrencia_industrial_vinculada BEFORE UPDATE OR DELETE ON ew_financeiro_interna.ferramentas_ocorrencias FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_ocorrencia_industrial_vinculada();
CREATE TRIGGER guardar_rateio_origem_industrial BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_origem_industrial();
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_origem_folha_vinculada(),ew_financeiro_interna.guardar_titulo_industrial_vinculado(),ew_financeiro_interna.guardar_classificacao_industrial_vinculada(),ew_financeiro_interna.guardar_ocorrencia_industrial_vinculada(),ew_financeiro_interna.guardar_rateio_origem_industrial() FROM PUBLIC,anon,authenticated,service_role;
-- Diagnóstico conservador, não é prova de duplicação nem autorização de cancelamento.
CREATE VIEW ew_financeiro_interna.titulos_manuais_suspeitos WITH (security_invoker=true) AS
 SELECT empresa_id,tipo,lower(regexp_replace(btrim(contraparte),'[[:space:]]+',' ','g')) contraparte_normalizada,
 lower(btrim(numero_documento)) documento_normalizado,competencia,vencimento,valor_centavos,count(*) quantidade
 FROM ew_financeiro_interna.titulos
 WHERE origem_tipo='MANUAL' AND cancelado_em IS NULL AND nullif(btrim(numero_documento),'') IS NOT NULL AND nullif(btrim(contraparte),'') IS NOT NULL
 GROUP BY 1,2,3,4,5,6,7 HAVING count(*)>1;
REVOKE ALL ON ew_financeiro_interna.titulos_manuais_suspeitos FROM PUBLIC,anon,authenticated,service_role;
-- Não reescrever DRE: relatório de exceções separa rateio válido pela regra atual de lastro divergente.
CREATE VIEW ew_financeiro_interna.rateios_origem_pendente WITH (security_invoker=true) AS
 SELECT r.empresa_id,r.id,r.titulo_id,r.obra_id,r.valor_centavos,v.estado
 FROM ew_financeiro_interna.rateios_industriais r JOIN ew_financeiro_interna.vinculos_industriais_estado v
 ON v.empresa_id=r.empresa_id AND v.titulo_id=r.titulo_id
 WHERE r.estornado_em IS NULL AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO';
REVOKE ALL ON ew_financeiro_interna.rateios_origem_pendente FROM PUBLIC,anon,authenticated,service_role;
