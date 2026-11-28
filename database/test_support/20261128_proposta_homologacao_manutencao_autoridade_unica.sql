-- Proposta dependente dos ensaios #204–206. Não aplicar ao Supabase.
-- Esta proposta nunca migra/exclui vínculos históricos da autoridade anterior.
ALTER TABLE ew_financeiro_interna.vinculos_origens_industriais ADD CONSTRAINT vinculos_industriais_somente_folha CHECK(tipo='FOLHA');
CREATE VIEW ew_financeiro_interna.manutencao_vinculos_estado WITH (security_invoker=true) AS
 SELECT c.*,CASE WHEN c.estornado_em IS NOT NULL THEN 'ESTORNADO'
 WHEN o.id IS NULL OR t.id IS NULL OR NOT ew_financeiro_interna.manutencao_titulo_valido(c.empresa_id,c.ocorrencia_id,c.titulo_id)
 OR o.custo_centavos IS DISTINCT FROM c.valor_centavos OR coalesce(a.total,0)>t.valor_centavos
 OR EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes d WHERE d.empresa_id=o.empresa_id AND d.id=o.devolucao_id AND d.estorno_id IS NOT NULL)
 THEN 'DIVERGENTE' ELSE 'CONCILIADO' END estado
 FROM ew_financeiro_interna.manutencao_conciliacoes c
 LEFT JOIN ew_financeiro_interna.ferramentas_ocorrencias o ON o.empresa_id=c.empresa_id AND o.id=c.ocorrencia_id
 LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=c.empresa_id AND t.id=c.titulo_id
 LEFT JOIN (SELECT empresa_id,titulo_id,sum(valor_centavos) total FROM ew_financeiro_interna.manutencao_conciliacoes WHERE estornado_em IS NULL GROUP BY empresa_id,titulo_id)a ON a.empresa_id=c.empresa_id AND a.titulo_id=c.titulo_id;
-- Uma única linha por rateio, mesmo que várias ocorrências estejam divergentes.
CREATE OR REPLACE VIEW ew_financeiro_interna.rateios_origem_pendente WITH (security_invoker=true) AS
 SELECT r.empresa_id,r.id,r.titulo_id,r.obra_id,r.valor_centavos,v.estado
 FROM ew_financeiro_interna.rateios_industriais r JOIN ew_financeiro_interna.vinculos_industriais_estado v
 ON v.empresa_id=r.empresa_id AND v.titulo_id=r.titulo_id
 WHERE r.estornado_em IS NULL AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO'
 UNION ALL
 SELECT r.empresa_id,r.id,r.titulo_id,r.obra_id,r.valor_centavos,'DIVERGENTE'::text
 FROM ew_financeiro_interna.rateios_industriais r WHERE r.estornado_em IS NULL
 AND EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=r.empresa_id AND m.titulo_id=r.titulo_id AND m.estornado_em IS NULL AND m.estado IS DISTINCT FROM 'CONCILIADO')
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=r.empresa_id AND v.titulo_id=r.titulo_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO');
-- A conciliação vigente já bloqueia o título. Guarda impede cruzamento com folha.
CREATE FUNCTION ew_financeiro_interna.guardar_manutencao_autoridade()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id AND v.estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já vinculado à folha';END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_manutencao_autoridade BEFORE INSERT ON ew_financeiro_interna.manutencao_conciliacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_manutencao_autoridade();
CREATE FUNCTION ew_financeiro_interna.guardar_folha_autoridade()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já vinculado à manutenção';END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_folha_autoridade BEFORE INSERT ON ew_financeiro_interna.vinculos_origens_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_folha_autoridade();
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NULL AND m.estado IS DISTINCT FROM 'CONCILIADO') THEN RAISE EXCEPTION 'Conciliação de manutenção divergente';END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_rateio_manutencao BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao();
REVOKE ALL ON ew_financeiro_interna.manutencao_vinculos_estado,ew_financeiro_interna.rateios_origem_pendente FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_manutencao_autoridade(),ew_financeiro_interna.guardar_folha_autoridade(),ew_financeiro_interna.guardar_rateio_manutencao() FROM PUBLIC,anon,authenticated,service_role;
