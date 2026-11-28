-- PROPOSTA privada de ensaio, após #192/#200–203. Não aplicar ao Supabase.
-- Conciliação, não criação de títulos. Uma origem integral por título neste primeiro recorte.
CREATE VIEW ew_financeiro_interna.origens_industriais_conferencia WITH (security_invoker=true) AS
 SELECT f.empresa_id,'FOLHA'::text tipo,f.id origem_id,f.galpao_id,f.competencia,
 (f.salarios+f.encargos+f.beneficios)::bigint valor_centavos,f.estornado_em IS NULL ativa,'CUSTO_MAO_OBRA'::text classe
 FROM ew_financeiro_interna.folhas_industriais f
 UNION ALL
 SELECT o.empresa_id,'MANUTENCAO',o.id,o.local_id,date_trunc('month',o.criado_em AT TIME ZONE 'America/Recife')::date,
 o.custo_centavos,NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes d WHERE d.empresa_id=o.empresa_id AND d.id=o.devolucao_id AND d.estorno_id IS NOT NULL),'CUSTO_INDIRETO'
 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.custo_centavos>0 AND o.estado='DISPONIVEL'
 UNION ALL
 SELECT d.empresa_id,'DEPRECIACAO',d.operacao_id,coalesce(m.destino_id,a.galpao_id),d.competencia,d.valor_centavos,true,'CUSTO_INDIRETO'
 FROM ew_financeiro_interna.depreciacoes_industriais d JOIN ew_financeiro_interna.ativos_industriais a ON a.empresa_id=d.empresa_id AND a.id=d.ativo_id
 LEFT JOIN LATERAL(SELECT destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=d.empresa_id AND m.tipo='ATIVO' AND m.entidade_id=a.id AND m.data_evento<=d.competencia ORDER BY m.data_evento DESC LIMIT 1)m ON true;
CREATE TABLE ew_financeiro_interna.vinculos_origens_industriais(
 empresa_id uuid NOT NULL, id uuid NOT NULL, tipo text NOT NULL CHECK(tipo IN ('FOLHA','MANUTENCAO')),
 origem_id uuid NOT NULL,titulo_id uuid NOT NULL,galpao_id uuid NOT NULL,competencia date NOT NULL CHECK(extract(day from competencia)=1),
 valor_centavos bigint NOT NULL CHECK(valor_centavos>0),classe text NOT NULL,classe_versao integer NOT NULL,
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 300),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estorno_id uuid,estornado_por uuid,estornado_em timestamptz,estorno_motivo text,
 PRIMARY KEY(empresa_id,id),
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),
 CHECK((tipo='FOLHA' AND classe='CUSTO_MAO_OBRA') OR (tipo='MANUTENCAO' AND classe='CUSTO_INDIRETO')),
 CHECK((estorno_id IS NULL AND estornado_por IS NULL AND estornado_em IS NULL AND estorno_motivo IS NULL) OR
 (estorno_id IS NOT NULL AND estornado_por IS NOT NULL AND estornado_em IS NOT NULL AND estorno_motivo IS NOT NULL AND length(estorno_motivo) BETWEEN 5 AND 300))
);
CREATE UNIQUE INDEX vinculo_industrial_origem_ativa ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,tipo,origem_id) WHERE estornado_em IS NULL;
CREATE UNIQUE INDEX vinculo_industrial_titulo_ativo ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE UNIQUE INDEX vinculo_industrial_estorno_unico ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,estorno_id) WHERE estorno_id IS NOT NULL;
ALTER TABLE ew_financeiro_interna.vinculos_origens_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.vinculos_origens_industriais,ew_financeiro_interna.origens_industriais_conferencia FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ew_financeiro_interna.vinculo_industrial_criar(e uuid,op uuid,tipo_origem text,origem uuid,titulo uuid,justificativa text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE v ew_financeiro_interna.vinculos_origens_industriais%ROWTYPE; s record; t ew_financeiro_interna.titulos%ROWTYPE; c record;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(e,true);
 IF auth.uid() IS NULL OR op IS NULL OR origem IS NULL OR titulo IS NULL OR tipo_origem IS NULL OR tipo_origem NOT IN ('FOLHA','MANUTENCAO') OR length(btrim(coalesce(justificativa,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Vínculo inválido ou origem sem política definida';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||'|VINCULO_INDUSTRIAL',0));
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND id=op;
 IF FOUND THEN
  IF (v.tipo,v.origem_id,v.titulo_id,v.motivo) IS DISTINCT FROM (tipo_origem,origem,titulo,btrim(justificativa)) THEN RAISE EXCEPTION 'Operação reutilizada';END IF;
  RETURN 'REPETIDO';
 END IF;
 IF tipo_origem='FOLHA' THEN
  PERFORM 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=e AND id=origem FOR UPDATE;
 ELSE
  PERFORM 1 FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=e AND id=origem FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Origem indisponível';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND id=titulo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível';END IF;
 SELECT * INTO s FROM ew_financeiro_interna.origens_industriais_conferencia WHERE empresa_id=e AND tipo=tipo_origem AND origem_id=origem AND ativa;
 IF NOT FOUND OR s.valor_centavos<=0 THEN RAISE EXCEPTION 'Origem sem valor ativo';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=e AND titulo_id=titulo;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL'
 OR t.valor_centavos IS DISTINCT FROM s.valor_centavos OR t.galpao_id IS DISTINCT FROM s.galpao_id OR date_trunc('month',t.competencia)::date IS DISTINCT FROM s.competencia OR c.classe IS DISTINCT FROM s.classe
 THEN RAISE EXCEPTION 'Título não corresponde integralmente à origem';END IF;
 INSERT INTO ew_financeiro_interna.vinculos_origens_industriais(empresa_id,id,tipo,origem_id,titulo_id,galpao_id,competencia,valor_centavos,classe,classe_versao,motivo,criado_por)
 VALUES(e,op,tipo_origem,origem,titulo,s.galpao_id,s.competencia,s.valor_centavos,s.classe,c.versao,btrim(justificativa),auth.uid());
 RETURN 'VINCULADO';
END;$fn$;
CREATE FUNCTION ew_financeiro_interna.vinculo_industrial_estornar(e uuid,op uuid,vinculo uuid,justificativa text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE v ew_financeiro_interna.vinculos_origens_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(e,true);
 IF public.ew_pode(e,'financeiro.cancelar_despesas') IS DISTINCT FROM true OR op IS NULL OR vinculo IS NULL OR length(btrim(coalesce(justificativa,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Estorno não autorizado';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||'|VINCULO_INDUSTRIAL',0));
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND estorno_id=op;
 IF FOUND THEN
  IF v.id IS DISTINCT FROM vinculo OR v.estorno_motivo IS DISTINCT FROM btrim(justificativa) THEN RAISE EXCEPTION 'Operação reutilizada';END IF;
  RETURN 'REPETIDO';
 END IF;
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND id=vinculo AND estornado_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Vínculo ativo indisponível';END IF;
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND id=v.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=e AND titulo_id=v.titulo_id AND estornado_em IS NULL)
 OR EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=e AND titulo_id=v.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro os rateios e apropriações ativos';END IF;
 UPDATE ew_financeiro_interna.vinculos_origens_industriais SET estorno_id=op,estornado_por=auth.uid(),estornado_em=now(),estorno_motivo=btrim(justificativa) WHERE empresa_id=e AND id=vinculo;
 RETURN 'ESTORNADO';
END;$fn$;
CREATE VIEW ew_financeiro_interna.vinculos_industriais_estado WITH (security_invoker=true) AS
 SELECT v.*,CASE WHEN v.estornado_em IS NOT NULL THEN 'ESTORNADO'
 WHEN s.origem_id IS NULL OR NOT s.ativa THEN 'ORIGEM_INATIVA'
 WHEN t.id IS NULL OR t.cancelado_em IS NOT NULL THEN 'TITULO_INATIVO'
 WHEN s.valor_centavos IS DISTINCT FROM v.valor_centavos OR s.galpao_id IS DISTINCT FROM v.galpao_id OR s.competencia IS DISTINCT FROM v.competencia
 OR t.valor_centavos IS DISTINCT FROM v.valor_centavos OR t.galpao_id IS DISTINCT FROM v.galpao_id OR date_trunc('month',t.competencia)::date IS DISTINCT FROM v.competencia OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL' OR c.classe IS DISTINCT FROM v.classe OR c.versao IS DISTINCT FROM v.classe_versao THEN 'DIVERGENTE'
 ELSE 'CONCILIADO' END estado
 FROM ew_financeiro_interna.vinculos_origens_industriais v
 LEFT JOIN ew_financeiro_interna.origens_industriais_conferencia s ON s.empresa_id=v.empresa_id AND s.tipo=v.tipo AND s.origem_id=v.origem_id
 LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=v.empresa_id AND t.id=v.titulo_id
 LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=v.empresa_id AND c.titulo_id=v.titulo_id;
CREATE FUNCTION ew_financeiro_interna.homem_hora_conferencia(e uuid,mes date)
RETURNS TABLE(galpao_id uuid,folha_centavos numeric,minutos numeric,custo_hora_centavos numeric,situacao text)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(e,false);
 IF mes IS NULL OR extract(day from mes)<>1 OR mes>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida';END IF;
 RETURN QUERY
 WITH f AS(SELECT x.galpao_id,sum(x.salarios+x.encargos+x.beneficios) valor FROM ew_financeiro_interna.folhas_industriais x WHERE x.empresa_id=e AND x.competencia=mes AND x.estornado_em IS NULL GROUP BY x.galpao_id),
 h AS(SELECT x.galpao_id,sum(x.minutos) total FROM ew_financeiro_interna.horas_industriais x WHERE x.empresa_id=e AND x.data_trabalho>=mes AND x.data_trabalho<mes+interval '1 month' AND x.estornado_em IS NULL GROUP BY x.galpao_id)
 SELECT coalesce(f.galpao_id,h.galpao_id),f.valor,h.total,CASE WHEN h.total>0 AND f.valor IS NOT NULL THEN f.valor*60/h.total END,
 CASE WHEN f.valor IS NULL THEN 'SEM_FOLHA' WHEN h.total IS NULL OR h.total=0 THEN 'SEM_HORAS' ELSE 'BASE_INFORMADA' END
 FROM f FULL JOIN h ON h.galpao_id=f.galpao_id;
END;$fn$;
REVOKE ALL ON ew_financeiro_interna.vinculos_industriais_estado FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.vinculo_industrial_criar(uuid,uuid,text,uuid,uuid,text),ew_financeiro_interna.vinculo_industrial_estornar(uuid,uuid,uuid,text),ew_financeiro_interna.homem_hora_conferencia(uuid,date) FROM PUBLIC,anon,authenticated,service_role;
