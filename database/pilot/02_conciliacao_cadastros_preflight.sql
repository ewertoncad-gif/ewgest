-- Stage 02: only inside the same rollback-only preflight transaction as stage 01.
CREATE TEMP TABLE ew_piloto_flags_antes ON COMMIT DROP AS SELECT * FROM public.ew_niveis_permissoes;
CREATE TEMP TABLE ew_piloto_niveis_antes ON COMMIT DROP AS SELECT * FROM public.ew_niveis_acesso;
-- FONTE 5db3ae69d79ff87b97fa8ced911a82878b74c120 database/test_support/20261128_proposta_homologacao_vinculos_custos_industriais.sql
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

-- FONTE a7f1be8f5de5431a0ff08220d24773c814d04e1c database/test_support/20261128_proposta_homologacao_guardas_origens_industriais.sql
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

-- FONTE 68a78b759de5d6e44410a882b1beb4e23c0df979 database/test_support/20261128_proposta_homologacao_relatorios_origem_divergente.sql
-- Proposta para fixture, após #205. Preservar DRE registrado, não aplicar no Supabase.
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_gerencial jsonb;v_dre jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_gerencial:=public.ew_resultados_gerenciais(p_empresa_id,p_inicio,p_fim);
 v_dre:=public.ew_dre_consultar(p_empresa_id,p_inicio,p_fim);
 WITH titulos AS MATERIALIZED (
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,t.centro_custo,t.galpao_id,c.classe,c.versao,
 coalesce(a.usado,0)::bigint usado_centavos
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.tipo='PAGAR' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')
 ), rateios AS MATERIALIZED (
 SELECT r.id,r.titulo_id,r.obra_id,r.esquadria_id,r.liberacao_id,r.fabrica,r.competencia,r.valor_centavos,r.classe,r.motivo,o.nome obra,e.codigo,
 coalesce(t.id IS NOT NULL AND t.versao=r.classe_versao AND t.classe=r.classe AND t.competencia=r.competencia AND t.usado_centavos<=t.valor_centavos
 AND l.id IS NOT NULL AND l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND e.id IS NOT NULL AND l.esquadria_id=e.id AND btrim(l.fabrica)=r.fabrica
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=r.fabrica)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_origem_pendente p WHERE p.empresa_id=r.empresa_id AND p.id=r.id),false) valido
 FROM ew_financeiro_interna.rateios_industriais r LEFT JOIN titulos t ON t.id=r.titulo_id
 LEFT JOIN public.liberacoes_corte l ON l.id=r.liberacao_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id AND e.id=r.esquadria_id
 LEFT JOIN public.obras o ON o.empresa_id=r.empresa_id AND o.id=r.obra_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), materiais AS MATERIALIZED (
 SELECT r.obra_id,r.esquadria_id,r.fabrica,r.valor_centavos
 FROM jsonb_to_recordset(v_dre->'reconhecimentos') x(id uuid,valido boolean)
 JOIN ew_financeiro_interna.reconhecimento_material r ON r.empresa_id=p_empresa_id AND r.id=x.id WHERE x.valido
 ), faturamentos AS MATERIALIZED (
 SELECT f.id,f.obra_id,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.categoria='fabricacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), linhas AS (
 SELECT f.id doc_id,f.obra_id,i.esquadria_id,e.id item_ok,round(i.valor_total*100)::bigint cents,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=f.id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
 ), docs_ok AS (
 SELECT f.id FROM faturamentos f JOIN linhas l ON l.doc_id=f.id GROUP BY f.id,f.cents HAVING sum(l.cents)=f.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
 ), receita_item AS (
 SELECT l.obra_id,l.esquadria_id,sum(l.cents)::bigint receita,sum(l.area) area FROM linhas l JOIN docs_ok k ON k.id=l.doc_id GROUP BY l.obra_id,l.esquadria_id
 UNION ALL SELECT f.obra_id,NULL,sum(f.cents)::bigint,0::numeric FROM faturamentos f WHERE NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=f.id) GROUP BY f.obra_id
 ), por_fabrica AS (
 SELECT fabrica,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (
 SELECT fabrica,faturamento_centavos receita,0::bigint material,0::bigint rateio FROM jsonb_to_recordset(v_gerencial->'fabrica') x(fabrica text,faturamento_centavos bigint)
 UNION ALL SELECT fabrica,0,valor_centavos,0 FROM materiais UNION ALL SELECT fabrica,0,0,valor_centavos FROM rateios WHERE valido
 ) x GROUP BY fabrica
 ), por_obra AS (
 SELECT x.obra_id,o.nome obra,o.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (SELECT obra_id,cents receita,0::bigint material,0::bigint rateio FROM faturamentos UNION ALL SELECT obra_id,0,valor_centavos,0 FROM materiais UNION ALL SELECT obra_id,0,0,valor_centavos FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
 ), por_item AS (
 SELECT x.obra_id,x.esquadria_id,o.nome obra,e.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos,sum(area) area_faturada
 FROM (SELECT obra_id,esquadria_id,receita,0::bigint material,0::bigint rateio,area FROM receita_item UNION ALL SELECT obra_id,esquadria_id,0,valor_centavos,0,0 FROM materiais UNION ALL SELECT obra_id,esquadria_id,0,0,valor_centavos,0 FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id GROUP BY x.obra_id,x.esquadria_id,o.nome,e.codigo
 ), liberacoes AS (
 SELECT l.id,e.obra_id,e.id esquadria_id,o.nome obra,e.codigo,btrim(l.fabrica) fabrica,l.quantidade,l.data_liberacao
 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id JOIN public.obras o ON o.empresa_id=e.empresa_id AND o.id=e.obra_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL AND l.data_liberacao<=(date_trunc('month',p_fim::timestamp)+interval '1 month - 1 day')::date
 ORDER BY l.data_liberacao DESC,l.id LIMIT 500
 )
 SELECT jsonb_build_object('receita_centavos',coalesce((SELECT sum(cents) FROM faturamentos),0),'material_centavos',coalesce((SELECT sum(valor_centavos) FROM materiais),0),
 'industrial_classificado_centavos',coalesce((SELECT sum(valor_centavos) FROM titulos),0),'rateado_centavos',coalesce((SELECT sum(valor_centavos) FROM rateios WHERE valido),0),
 'rateios_pendentes',(SELECT count(*) FROM rateios WHERE NOT valido),
 'vinculos_divergentes',(SELECT count(*) FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=p_empresa_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO' AND v.competencia BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date),
 'origens_divergentes_centavos',coalesce((SELECT sum(p.valor_centavos) FROM ew_financeiro_interna.rateios_origem_pendente p JOIN rateios r ON r.id=p.id WHERE p.empresa_id=p_empresa_id),0),'titulos_total',(SELECT count(*) FROM titulos),'itens_total',(SELECT count(*) FROM por_item),
 'titulos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY competencia,id) FROM (SELECT * FROM titulos ORDER BY competencia,id LIMIT 500)t),'[]'::jsonb),
 'liberacoes',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY data_liberacao DESC,id) FROM liberacoes l),'[]'::jsonb),
 'rateios',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY competencia,id) FROM rateios r),'[]'::jsonb),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY receita_centavos DESC,fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY obra,obra_id) FROM por_obra o),'[]'::jsonb),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY obra,codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
-- Apenas fixture. Não conceder privilégios adicionais.

CREATE OR REPLACE FUNCTION public.ew_rentabilidade_obra_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE base jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 base:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH a AS MATERIALIZED(
 SELECT a.*,t.descricao,coalesce(t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.competencia=a.competencia AND c.versao=a.classe_versao AND c.classe=a.classe AND t.id IS NOT NULL,false) valido
 FROM ew_financeiro_interna.apropriacoes_obra a LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=a.empresa_id AND t.id=a.titulo_id LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=a.empresa_id AND c.titulo_id=a.titulo_id
 WHERE a.empresa_id=p_empresa_id AND a.competencia BETWEEN p_inicio AND p_fim
 ), ap AS(
 SELECT obra_id,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='INSTALACAO'),0) instalacao,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='DESPESA_OBRA'),0) despesas,count(*) FILTER(WHERE NOT valido AND estornado_em IS NULL) pendencias FROM a GROUP BY obra_id
 ), fab AS(SELECT * FROM jsonb_to_recordset(base->'obras') x(obra_id uuid,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)),
 docs AS(SELECT obra_id,coalesce(sum(round(valor_total*100)::bigint) FILTER(WHERE categoria='instalacao'),0) instalacao FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND status='emitido' AND cancelado_em IS NULL AND data_faturamento BETWEEN p_inicio AND p_fim GROUP BY obra_id),
 t AS(
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,c.versao,c.classe,coalesce((SELECT sum(x.valor_centavos) FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=t.empresa_id AND x.titulo_id=t.id AND x.estornado_em IS NULL),0) usado
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO')
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)
 )
 SELECT jsonb_build_object(
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'receita_fabricacao',coalesce(f.receita_centavos,0),'receita_instalacao',coalesce(d.instalacao,0),'material',coalesce(f.material_centavos,0),'industrial',coalesce(f.rateio_centavos,0),'custo_instalacao',coalesce(ap.instalacao,0),'despesas',coalesce(ap.despesas,0),'pendencias',coalesce(ap.pendencias,0)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN fab f ON f.obra_id=o.id LEFT JOIN docs d ON d.obra_id=o.id LEFT JOIN ap ON ap.obra_id=o.id WHERE o.empresa_id=p_empresa_id),
 'titulos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY competencia,descricao,id),'[]') FROM t WHERE usado<valor_centavos),
 'historico',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY criado_em DESC),'[]') FROM a),
 'rateios_pendentes',base->'rateios_pendentes',
 'origens_divergentes_centavos',base->'origens_divergentes_centavos',
 'vinculos_divergentes',base->'vinculos_divergentes',
 'resultado_provisorio',((base->>'rateios_pendentes')::bigint>0 OR (base->>'vinculos_divergentes')::bigint>0 OR (base->>'industrial_classificado_centavos')::bigint>(base->>'rateado_centavos')::bigint),
 'divergencias_por_obra',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.obra_id),'[]') FROM (SELECT p.obra_id,sum(p.valor_centavos) valor_centavos FROM ew_financeiro_interna.rateios_origem_pendente p JOIN ew_financeiro_interna.rateios_industriais r ON r.empresa_id=p.empresa_id AND r.id=p.id WHERE p.empresa_id=p_empresa_id AND r.competencia BETWEEN p_inicio AND p_fim GROUP BY p.obra_id)z),
 'industrial_sem_rateio_bruto',greatest((base->>'industrial_classificado_centavos')::bigint-(base->>'rateado_centavos')::bigint,0),
 'instalacao_apropriada',(SELECT coalesce(sum(instalacao),0) FROM ap)) INTO resultado;
 RETURN resultado;
END $function$;
CREATE FUNCTION ew_financeiro_interna.dre_conciliacao_industrial(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE d jsonb;r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(e,false,false);
 d:=public.ew_dre_consultar(e,inicio,fim);
 r:=public.ew_rateio_industrial_consultar(e,inicio,fim);
 RETURN jsonb_build_object('dre_registrado',d,'rateado_validado_centavos',r->'rateado_centavos','origens_divergentes_centavos',r->'origens_divergentes_centavos','rateios_pendentes',r->'rateios_pendentes','vinculos_divergentes',r->'vinculos_divergentes','resultado_provisorio',((r->>'rateios_pendentes')::bigint>0 OR (r->>'vinculos_divergentes')::bigint>0 OR (r->>'industrial_classificado_centavos')::bigint>(r->>'rateado_centavos')::bigint));
END;$fn$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.dre_conciliacao_industrial(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- Proposta conservadora: título já identificado como custo de origem industrial não
-- volta a aceitar rateio automaticamente após desvinculação; exigir nova conciliação.
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Título industrial desvinculado; reconcilie a origem antes de ratear';
 END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_rateio_reconciliacao BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao();
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao() FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 60e5aca55100389473aa230a7265e4e6185d5aba database/test_support/20261128_proposta_homologacao_manutencao_vigente.sql
-- Ensaio descartável: autoridade vigente de manutenção, sem dados reais. Não aplicar ao Supabase.
CREATE TABLE ew_financeiro_interna.manutencao_conciliacoes(
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 ocorrencia_id uuid NOT NULL,
 titulo_id uuid NOT NULL,
 valor_centavos bigint NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_id uuid,
 estorno_motivo text
);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT ew_fk_manut_titulo_empresa FOREIGN KEY (empresa_id, titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_empresa_id_estorno_id_key UNIQUE (empresa_id, estorno_id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_empresa_id_ocorrencia_id_fkey FOREIGN KEY (empresa_id, ocorrencia_id) REFERENCES ew_financeiro_interna.ferramentas_ocorrencias(empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 400)));
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_valor_centavos_check CHECK ((valor_centavos > 0));
CREATE UNIQUE INDEX manutencao_conciliacao_ativa ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, ocorrencia_id) WHERE (estornado_em IS NULL);
CREATE INDEX manutencao_conciliacao_titulo ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, titulo_id) WHERE (estornado_em IS NULL);
CREATE INDEX ew_audit_manut_titulo_empresa_idx ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, titulo_id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.manutencao_conciliacoes FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.manutencao_titulo_valido(p_empresa uuid, p_ocorrencia uuid, p_titulo uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.titulos t ON t.empresa_id=o.empresa_id AND t.id=p_titulo
 JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 WHERE o.empresa_id=p_empresa AND o.id=p_ocorrencia AND o.custo_centavos>0 AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.galpao_id=o.local_id
 AND date_trunc('month',t.competencia::timestamp)=date_trunc('month',o.criado_em AT TIME ZONE 'America/Recife') AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS'))
$function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.manutencao_titulo_valido(p_empresa uuid, p_ocorrencia uuid, p_titulo uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar(p_empresa_id uuid, p_operacao_id uuid, p_ocorrencia_id uuid, p_titulo_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.manutencao_conciliacoes%ROWTYPE;v bigint;lim bigint;usado bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_ocorrencia_id IS NULL OR p_titulo_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Conciliação inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MANUTENCAO_CONCILIACAO',0));
 SELECT * INTO a FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.ocorrencia_id,a.titulo_id,a.motivo) IS DISTINCT FROM (p_ocorrencia_id,p_titulo_id,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'estornado',a.estornado_em IS NOT NULL);
 END IF;
 SELECT custo_centavos INTO v FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa_id AND id=p_ocorrencia_id;
 SELECT valor_centavos INTO lim FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF v IS NULL OR lim IS NULL OR NOT ew_financeiro_interna.manutencao_titulo_valido(p_empresa_id,p_ocorrencia_id,p_titulo_id) THEN RAISE EXCEPTION 'Título incompatível: confira competência, fábrica e classificação.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND ocorrencia_id=p_ocorrencia_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Ocorrência já vinculada.';END IF;
 SELECT coalesce(sum(valor_centavos),0) INTO usado FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id AND estornado_em IS NULL;
 IF v>lim-usado THEN RAISE EXCEPTION 'Custo supera saldo do título disponível para conciliação.';END IF;
 INSERT INTO ew_financeiro_interna.manutencao_conciliacoes(empresa_id,id,ocorrencia_id,titulo_id,valor_centavos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_ocorrencia_id,p_titulo_id,v,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar(p_empresa_id uuid, p_operacao_id uuid, p_ocorrencia_id uuid, p_titulo_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 WITH o AS(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN ew_financeiro_interna.manutencao_titulo_valido(p_empresa_id,o.id,c.titulo_id) THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 )
 SELECT jsonb_build_object(
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY criado_em DESC),'[]') FROM v),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_estornar_conciliacao(p_empresa_id uuid, p_operacao_id uuid, p_conciliacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.manutencao_conciliacoes%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,true);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_conciliacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MANUTENCAO_CONCILIACAO',0));
 SELECT * INTO a FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND id=p_conciliacao_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Conciliação inexistente.';END IF;
 IF a.estornado_em IS NOT NULL THEN
  IF a.estorno_id=p_operacao_id AND a.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('repetido',true);END IF;
  RAISE EXCEPTION 'Conciliação já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.manutencao_conciliacoes SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_conciliacao_id;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_estornar_conciliacao(p_empresa_id uuid, p_operacao_id uuid, p_conciliacao_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 60e5aca55100389473aa230a7265e4e6185d5aba database/test_support/20261128_proposta_homologacao_manutencao_autoridade_unica.sql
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

-- FONTE 4dc514540d54ac02c72b94fc5825a2990b0ac24e database/test_support/20261128_proposta_homologacao_manutencao_estornos_mensais.sql
-- PROPOSTA em fixture descartável, dependência #208 revisada. Não aplicar ao Supabase.
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 WITH o AS(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=p_empresa_id AND m.id=c.id AND m.estado='CONCILIADO') THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 )
 SELECT jsonb_build_object(
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY criado_em DESC),'[]') FROM v),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_gerencial jsonb;v_dre jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_gerencial:=public.ew_resultados_gerenciais(p_empresa_id,p_inicio,p_fim);
 v_dre:=public.ew_dre_consultar(p_empresa_id,p_inicio,p_fim);
 WITH titulos AS MATERIALIZED (
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,t.centro_custo,t.galpao_id,c.classe,c.versao,
 coalesce(a.usado,0)::bigint usado_centavos
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.tipo='PAGAR' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')
 ), rateios AS MATERIALIZED (
 SELECT r.id,r.titulo_id,r.obra_id,r.esquadria_id,r.liberacao_id,r.fabrica,r.competencia,r.valor_centavos,r.classe,r.motivo,o.nome obra,e.codigo,
 coalesce(t.id IS NOT NULL AND t.versao=r.classe_versao AND t.classe=r.classe AND t.competencia=r.competencia AND t.usado_centavos<=t.valor_centavos
 AND l.id IS NOT NULL AND l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND e.id IS NOT NULL AND l.esquadria_id=e.id AND btrim(l.fabrica)=r.fabrica
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=r.fabrica)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_origem_pendente p WHERE p.empresa_id=r.empresa_id AND p.id=r.id),false) valido
 FROM ew_financeiro_interna.rateios_industriais r LEFT JOIN titulos t ON t.id=r.titulo_id
 LEFT JOIN public.liberacoes_corte l ON l.id=r.liberacao_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id AND e.id=r.esquadria_id
 LEFT JOIN public.obras o ON o.empresa_id=r.empresa_id AND o.id=r.obra_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), materiais AS MATERIALIZED (
 SELECT r.obra_id,r.esquadria_id,r.fabrica,r.valor_centavos
 FROM jsonb_to_recordset(v_dre->'reconhecimentos') x(id uuid,valido boolean)
 JOIN ew_financeiro_interna.reconhecimento_material r ON r.empresa_id=p_empresa_id AND r.id=x.id WHERE x.valido
 ), faturamentos AS MATERIALIZED (
 SELECT f.id,f.obra_id,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.categoria='fabricacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), linhas AS (
 SELECT f.id doc_id,f.obra_id,i.esquadria_id,e.id item_ok,round(i.valor_total*100)::bigint cents,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=f.id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
 ), docs_ok AS (
 SELECT f.id FROM faturamentos f JOIN linhas l ON l.doc_id=f.id GROUP BY f.id,f.cents HAVING sum(l.cents)=f.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
 ), receita_item AS (
 SELECT l.obra_id,l.esquadria_id,sum(l.cents)::bigint receita,sum(l.area) area FROM linhas l JOIN docs_ok k ON k.id=l.doc_id GROUP BY l.obra_id,l.esquadria_id
 UNION ALL SELECT f.obra_id,NULL,sum(f.cents)::bigint,0::numeric FROM faturamentos f WHERE NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=f.id) GROUP BY f.obra_id
 ), por_fabrica AS (
 SELECT fabrica,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (
 SELECT fabrica,faturamento_centavos receita,0::bigint material,0::bigint rateio FROM jsonb_to_recordset(v_gerencial->'fabrica') x(fabrica text,faturamento_centavos bigint)
 UNION ALL SELECT fabrica,0,valor_centavos,0 FROM materiais UNION ALL SELECT fabrica,0,0,valor_centavos FROM rateios WHERE valido
 ) x GROUP BY fabrica
 ), por_obra AS (
 SELECT x.obra_id,o.nome obra,o.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (SELECT obra_id,cents receita,0::bigint material,0::bigint rateio FROM faturamentos UNION ALL SELECT obra_id,0,valor_centavos,0 FROM materiais UNION ALL SELECT obra_id,0,0,valor_centavos FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
 ), por_item AS (
 SELECT x.obra_id,x.esquadria_id,o.nome obra,e.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos,sum(area) area_faturada
 FROM (SELECT obra_id,esquadria_id,receita,0::bigint material,0::bigint rateio,area FROM receita_item UNION ALL SELECT obra_id,esquadria_id,0,valor_centavos,0,0 FROM materiais UNION ALL SELECT obra_id,esquadria_id,0,0,valor_centavos,0 FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id GROUP BY x.obra_id,x.esquadria_id,o.nome,e.codigo
 ), liberacoes AS (
 SELECT l.id,e.obra_id,e.id esquadria_id,o.nome obra,e.codigo,btrim(l.fabrica) fabrica,l.quantidade,l.data_liberacao
 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id JOIN public.obras o ON o.empresa_id=e.empresa_id AND o.id=e.obra_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL AND l.data_liberacao<=(date_trunc('month',p_fim::timestamp)+interval '1 month - 1 day')::date
 ORDER BY l.data_liberacao DESC,l.id LIMIT 500
 )
 SELECT jsonb_build_object('receita_centavos',coalesce((SELECT sum(cents) FROM faturamentos),0),'material_centavos',coalesce((SELECT sum(valor_centavos) FROM materiais),0),
 'industrial_classificado_centavos',coalesce((SELECT sum(valor_centavos) FROM titulos),0),'rateado_centavos',coalesce((SELECT sum(valor_centavos) FROM rateios WHERE valido),0),
 'rateios_pendentes',(SELECT count(*) FROM rateios WHERE NOT valido),
 'vinculos_divergentes',((SELECT count(*) FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=p_empresa_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO' AND v.competencia BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date)+(SELECT count(*) FROM ew_financeiro_interna.manutencao_vinculos_estado m JOIN ew_financeiro_interna.ferramentas_ocorrencias o ON o.empresa_id=m.empresa_id AND o.id=m.ocorrencia_id WHERE m.empresa_id=p_empresa_id AND m.estornado_em IS NULL AND m.estado='DIVERGENTE' AND date_trunc('month',o.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date)),
 'origens_divergentes_centavos',coalesce((SELECT sum(p.valor_centavos) FROM ew_financeiro_interna.rateios_origem_pendente p JOIN rateios r ON r.id=p.id WHERE p.empresa_id=p_empresa_id),0),'titulos_total',(SELECT count(*) FROM titulos),'itens_total',(SELECT count(*) FROM por_item),
 'titulos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY competencia,id) FROM (SELECT * FROM titulos ORDER BY competencia,id LIMIT 500)t),'[]'::jsonb),
 'liberacoes',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY data_liberacao DESC,id) FROM liberacoes l),'[]'::jsonb),
 'rateios',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY competencia,id) FROM rateios r),'[]'::jsonb),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY receita_centavos DESC,fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY obra,obra_id) FROM por_obra o),'[]'::jsonb),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY obra,codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
-- Apenas fixture. Não conceder privilégios adicionais.
CREATE FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF OLD.estornado_em IS NULL AND NEW.estornado_em IS NOT NULL THEN
  PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=OLD.empresa_id AND id=OLD.titulo_id FOR UPDATE;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=OLD.empresa_id AND r.titulo_id=OLD.titulo_id AND r.estornado_em IS NULL)
  OR EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra a WHERE a.empresa_id=OLD.empresa_id AND a.titulo_id=OLD.titulo_id AND a.estornado_em IS NULL)
  THEN RAISE EXCEPTION 'Estorne primeiro os rateios e apropriações de manutenção';END IF;
 END IF;RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_estorno_manutencao_rateada BEFORE UPDATE ON ew_financeiro_interna.manutencao_conciliacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada();
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao_reconciliada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NULL)
 THEN RAISE EXCEPTION 'Título de manutenção desvinculado; reconcilie antes de ratear';END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_rateio_manutencao_reconciliada BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao_reconciliada();
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada(),ew_financeiro_interna.guardar_rateio_manutencao_reconciliada() FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 71a0559be32a19a2184e25deb36c46c17526db04 database/test_support/20261128_proposta_homologacao_identidade_documental.sql
-- PROPOSTA de teste após base financeira #192. Não aplicar no Supabase.
-- Identidade opcional de documento manual PAGAR; não inferir identidade de texto livre.
ALTER TABLE ew_financeiro_interna.titulos
 ADD COLUMN documento_fornecedor_id uuid,
 ADD COLUMN documento_tipo text,
 ADD COLUMN documento_serie text,
 ADD COLUMN documento_numero_chave text,
 ADD COLUMN documento_parcela integer,
 ADD CONSTRAINT ew_titulo_identidade_documental_completa CHECK(
 (documento_fornecedor_id IS NULL AND documento_tipo IS NULL AND documento_serie IS NULL AND documento_numero_chave IS NULL AND documento_parcela IS NULL)
 OR (origem_tipo='MANUAL' AND tipo='PAGAR' AND documento_fornecedor_id IS NOT NULL AND documento_tipo IS NOT NULL AND documento_serie IS NOT NULL AND documento_numero_chave IS NOT NULL AND documento_parcela IS NOT NULL AND documento_parcela BETWEEN 1 AND 9999));
CREATE UNIQUE INDEX ew_fin_titulo_documento_parcela_ativa ON ew_financeiro_interna.titulos(empresa_id,documento_fornecedor_id,documento_tipo,documento_serie,documento_numero_chave,documento_parcela)
 WHERE cancelado_em IS NULL AND documento_fornecedor_id IS NOT NULL;
CREATE FUNCTION ew_financeiro_interna.titulo_identidade_documental()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE d jsonb; fornecedor uuid; nome_fornecedor text; modelo text; serie text; numero text; parcela integer;
BEGIN
 IF TG_OP='UPDATE' THEN
  IF (OLD.documento_fornecedor_id,OLD.documento_tipo,OLD.documento_serie,OLD.documento_numero_chave,OLD.documento_parcela,OLD.dados_operacao,OLD.empresa_id,OLD.tipo,OLD.origem_tipo,OLD.numero_documento)
     IS DISTINCT FROM (NEW.documento_fornecedor_id,NEW.documento_tipo,NEW.documento_serie,NEW.documento_numero_chave,NEW.documento_parcela,NEW.dados_operacao,NEW.empresa_id,NEW.tipo,NEW.origem_tipo,NEW.numero_documento)
  THEN RAISE EXCEPTION 'Identidade documental imutável; revise pelo fluxo de cancelamento';END IF;
  RETURN NEW;
 END IF;
 IF NEW.dados_operacao ? 'identidade_documental' THEN
  d:=NEW.dados_operacao->'identidade_documental';
  IF NEW.tipo IS DISTINCT FROM 'PAGAR' OR NEW.origem_tipo IS DISTINCT FROM 'MANUAL' OR jsonb_typeof(d) IS DISTINCT FROM 'object'
  OR jsonb_typeof(d->'fornecedor_id') IS DISTINCT FROM 'string' OR jsonb_typeof(d->'tipo') IS DISTINCT FROM 'string'
  OR jsonb_typeof(d->'serie') IS DISTINCT FROM 'string' OR jsonb_typeof(d->'parcela') IS DISTINCT FROM 'number'
  THEN RAISE EXCEPTION 'Identidade documental incompleta ou incompatível';END IF;
  fornecedor:=(d->>'fornecedor_id')::uuid;
  modelo:=upper(btrim(d->>'tipo'));serie:=upper(btrim(d->>'serie'));numero:=upper(btrim(NEW.numero_documento));
  IF (d->>'parcela')::numeric<>trunc((d->>'parcela')::numeric) OR (d->>'parcela')::numeric NOT BETWEEN 1 AND 9999
  OR modelo NOT IN ('NF','NFS','BOLETO','OUTRO') OR length(serie)>40 OR length(numero) NOT BETWEEN 1 AND 120
  OR numero ~ '[[:cntrl:]]' OR serie ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'Identidade documental inválida';END IF;
  parcela:=(d->>'parcela')::integer;
  SELECT nome INTO nome_fornecedor FROM public.ew_fornecedores WHERE empresa_id=NEW.empresa_id AND id=fornecedor AND ativo;
  IF NOT FOUND OR lower(btrim(NEW.contraparte)) IS DISTINCT FROM lower(btrim(nome_fornecedor)) THEN RAISE EXCEPTION 'Fornecedor não corresponde à empresa ou à contraparte';END IF;
  NEW.documento_fornecedor_id:=fornecedor;NEW.documento_tipo:=modelo;NEW.documento_serie:=serie;NEW.documento_numero_chave:=numero;NEW.documento_parcela:=parcela;
 ELSE
  IF NEW.documento_fornecedor_id IS NOT NULL OR NEW.documento_tipo IS NOT NULL OR NEW.documento_serie IS NOT NULL OR NEW.documento_numero_chave IS NOT NULL OR NEW.documento_parcela IS NOT NULL THEN RAISE EXCEPTION 'Informe identidade documental na operação';END IF;
 END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER titulo_identidade_documental BEFORE INSERT OR UPDATE ON ew_financeiro_interna.titulos FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.titulo_identidade_documental();
REVOKE ALL ON FUNCTION ew_financeiro_interna.titulo_identidade_documental() FROM PUBLIC,anon,authenticated,service_role;
CREATE VIEW ew_financeiro_interna.titulos_documentais_cobertura WITH(security_invoker=true) AS
 SELECT empresa_id,count(*) total_ativos,count(*) FILTER(WHERE documento_fornecedor_id IS NOT NULL) identificados,count(*) FILTER(WHERE documento_fornecedor_id IS NULL) sem_identidade
 FROM ew_financeiro_interna.titulos WHERE tipo='PAGAR' AND origem_tipo='MANUAL' AND cancelado_em IS NULL GROUP BY empresa_id;
REVOKE ALL ON ew_financeiro_interna.titulos_documentais_cobertura FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 9e15fecd8689c28ea56a7d9d32e05329f58d060c database/test_support/20261128_proposta_homologacao_nfe_compras_financeiro.sql
-- Proposta de fixture após #210. Não aplicar no Supabase. Nunca altera a nota física.
ALTER TABLE ew_financeiro_interna.titulos ADD COLUMN documento_chave_nfe text CHECK(documento_chave_nfe IS NULL OR documento_chave_nfe ~ '^[0-9]{44}$');
CREATE TABLE ew_financeiro_interna.documentos_nfe_travas(
 empresa_id uuid NOT NULL REFERENCES public.empresas(id), chave_nfe text NOT NULL CHECK(chave_nfe ~ '^[0-9]{44}$'),
 PRIMARY KEY(empresa_id,chave_nfe)
);
ALTER TABLE ew_financeiro_interna.documentos_nfe_travas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.documentos_nfe_travas FROM PUBLIC,anon,authenticated,service_role;
CREATE UNIQUE INDEX ew_fin_nfe_integral_ativa ON ew_financeiro_interna.titulos(empresa_id,documento_chave_nfe)
 WHERE documento_chave_nfe IS NOT NULL AND origem_tipo IN ('NOTA_ESTOQUE','DESPESA_OBRA') AND cancelado_em IS NULL;
CREATE UNIQUE INDEX ew_fin_nfe_parcela_ativa ON ew_financeiro_interna.titulos(empresa_id,documento_chave_nfe,documento_parcela)
 WHERE documento_chave_nfe IS NOT NULL AND origem_tipo='MANUAL' AND cancelado_em IS NULL;
CREATE FUNCTION ew_financeiro_interna.titulo_nfe_compartilhada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE k text; d jsonb;
BEGIN
 IF TG_OP='UPDATE' THEN
  IF OLD.documento_chave_nfe IS DISTINCT FROM NEW.documento_chave_nfe OR OLD.origem_id IS DISTINCT FROM NEW.origem_id THEN RAISE EXCEPTION 'Chave documental imutável';END IF;
  RETURN NEW;
 END IF;
 IF NEW.documento_chave_nfe IS NOT NULL THEN RAISE EXCEPTION 'Chave deve vir do documento de origem';END IF;
 IF NEW.tipo IS DISTINCT FROM 'PAGAR' THEN RETURN NEW;END IF;
 IF NEW.origem_tipo='NOTA_ESTOQUE' THEN
  SELECT nullif(btrim(n.chave_nfe),'') INTO k FROM public.ew_compras_notas_empresa n WHERE n.empresa_id=NEW.empresa_id AND n.id=NEW.origem_id AND n.status='ATIVA' AND n.cancelado_em IS NULL FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Documento de origem indisponível';END IF;
 ELSIF NEW.origem_tipo='DESPESA_OBRA' THEN
  SELECT nullif(btrim(n.chave_nfe),'') INTO k FROM public.ew_obra_despesas n WHERE n.empresa_id=NEW.empresa_id AND n.id=NEW.origem_id AND n.status='aprovada' AND n.cancelado_em IS NULL FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Documento de origem indisponível';END IF;
 ELSIF NEW.origem_tipo='MANUAL' THEN
  d:=NEW.dados_operacao->'identidade_documental';
  IF d ? 'chave_nfe' THEN
   IF jsonb_typeof(d->'chave_nfe') IS DISTINCT FROM 'string' OR NEW.documento_tipo IS DISTINCT FROM 'NF' OR NEW.documento_fornecedor_id IS NULL OR NEW.documento_parcela IS NULL THEN RAISE EXCEPTION 'Identidade NF-e incompleta';END IF;
   k:=btrim(d->>'chave_nfe');
  END IF;
 END IF;
 IF k IS NULL THEN RETURN NEW;END IF;
 IF k !~ '^[0-9]{44}$' THEN RAISE EXCEPTION 'Chave NF-e inválida';END IF;
 -- Upsert serializa todos os modos da mesma chave; escrita concorrente em isolamento
 -- mais forte poderá abortar por serialização, jamais autorizar dois modos ativos.
 INSERT INTO ew_financeiro_interna.documentos_nfe_travas(empresa_id,chave_nfe) VALUES(NEW.empresa_id,k)
 ON CONFLICT(empresa_id,chave_nfe) DO UPDATE SET chave_nfe=excluded.chave_nfe;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.empresa_id=NEW.empresa_id AND t.documento_chave_nfe=k AND t.cancelado_em IS NULL
 AND (NEW.origem_tipo<>'MANUAL' OR t.origem_tipo<>'MANUAL')) THEN RAISE EXCEPTION 'NF-e já possui programação financeira incompatível';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.nfe_programacao_legada l WHERE l.empresa_id=NEW.empresa_id AND l.chave=k) THEN RAISE EXCEPTION 'NF-e com programação legada; revise antes de criar novo título';END IF;
 NEW.documento_chave_nfe:=k;
 RETURN NEW;
END;$fn$;
-- PostgreSQL executa triggers de mesmo evento em ordem alfabética: identidade antes de nfe.
CREATE TRIGGER titulo_nfe_compartilhada BEFORE INSERT OR UPDATE ON ew_financeiro_interna.titulos FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.titulo_nfe_compartilhada();
REVOKE ALL ON FUNCTION ew_financeiro_interna.titulo_nfe_compartilhada() FROM PUBLIC,anon,authenticated,service_role;
-- Diagnóstico de títulos legados ainda sem snapshot; não preencher ou apagar histórico.
CREATE VIEW ew_financeiro_interna.nfe_programacao_legada WITH(security_invoker=true) AS
 WITH fontes AS(
 SELECT empresa_id,id,'NOTA_ESTOQUE'::text origem_tipo,nullif(btrim(chave_nfe),'') chave FROM public.ew_compras_notas_empresa
 UNION ALL SELECT empresa_id,id,'DESPESA_OBRA',nullif(btrim(chave_nfe),'') FROM public.ew_obra_despesas
 )
 SELECT t.empresa_id,t.id titulo_id,f.chave FROM ew_financeiro_interna.titulos t JOIN fontes f ON f.empresa_id=t.empresa_id AND f.origem_tipo=t.origem_tipo AND f.id=t.origem_id
 WHERE t.cancelado_em IS NULL AND t.documento_chave_nfe IS NULL AND f.chave ~ '^[0-9]{44}$';
REVOKE ALL ON ew_financeiro_interna.nfe_programacao_legada FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_homologacao_manutencao_paginada.sql
-- PROPOSTA em fixture descartável, dependência #208 revisada. Não aplicar ao Supabase.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id uuid, p_competencia date, p_limite integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 200 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Paginação inválida';END IF;
 WITH o AS MATERIALIZED(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS MATERIALIZED(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=p_empresa_id AND m.id=c.id AND m.estado='CONCILIADO') THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 ), pagina AS MATERIALIZED (SELECT * FROM v ORDER BY criado_em DESC,id DESC LIMIT p_limite OFFSET p_offset)
 SELECT jsonb_build_object(
 'paginacao',jsonb_build_object('limite',p_limite,'offset',p_offset,'total_ocorrencias',(SELECT count(*) FROM v),'historico_da_pagina',true),
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(pagina) ORDER BY criado_em DESC,id DESC),'[]') FROM pagina),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao,t.id),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC,c.id DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN pagina o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;

REVOKE ALL ON FUNCTION ew_financeiro_interna.manutencao_consultar_pagina(uuid,date,integer,integer) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_homologacao_api_documental.sql
-- Proposta de fixture após #210/#212; não aplicar no Supabase.
CREATE FUNCTION ew_financeiro_interna.documental_permitido(e uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $fn$
 SELECT auth.uid() IS NOT NULL AND coalesce(public.ew_pode(e,'financeiro.consultar'),false)
 AND coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 AND coalesce(public.ew_pode(e,'financeiro.despesas'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar_valores'),false)
$fn$;
-- Adapter de contrato em fixture, sem privilégios API. Revisar a fronteira de execução antes da publicação.
CREATE FUNCTION public.ew_fin_empresa_criar_titulo_documental(p_empresa_id uuid,p_operacao_id uuid,p_dados jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;t ew_financeiro_interna.titulos%ROWTYPE;d jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT ew_financeiro_interna.documental_permitido(p_empresa_id) THEN RAISE EXCEPTION 'Sem acesso à identificação documental';END IF;
 d:=p_dados->'identidade_documental';
 IF p_operacao_id IS NULL OR p_dados->>'tipo' IS DISTINCT FROM 'PAGAR' OR p_dados->>'origem_tipo' IS DISTINCT FROM 'MANUAL'
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Identidade documental obrigatória';END IF;
 r:=public.ew_fin_empresa_criar_titulo(p_empresa_id,p_operacao_id,p_dados);
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=(r->>'id')::uuid AND operacao_id=p_operacao_id AND cancelado_em IS NULL;
 IF NOT FOUND OR t.dados_operacao IS DISTINCT FROM p_dados OR t.documento_fornecedor_id IS NULL OR t.documento_parcela IS NULL
 OR t.documento_tipo IS NULL OR t.documento_serie IS NULL OR t.documento_numero_chave IS NULL
 OR t.documento_fornecedor_id IS DISTINCT FROM (d->>'fornecedor_id')::uuid
 OR t.documento_parcela IS DISTINCT FROM (d->>'parcela')::integer
 OR t.documento_chave_nfe IS DISTINCT FROM (CASE WHEN d ? 'chave_nfe' THEN btrim(d->>'chave_nfe') ELSE NULL END)
 THEN RAISE EXCEPTION 'Identidade documental não confirmada; operação revertida';END IF;
 RETURN r||jsonb_build_object('identidade_confirmada',true);
END;$fn$;
-- O contrato de consulta é testável, mas não substitui a RPC vigente.
CREATE FUNCTION ew_financeiro_interna.fin_consulta_documental(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;fs jsonb;n bigint;
BEGIN
 r:=public.ew_fin_empresa_consultar(e,inicio,fim);
 IF NOT ew_financeiro_interna.documental_permitido(e) THEN RETURN r;END IF;
 SELECT count(*) INTO n FROM public.ew_fornecedores WHERE empresa_id=e AND ativo;
 IF n>5000 THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome,id),'[]') INTO fs FROM public.ew_fornecedores WHERE empresa_id=e AND ativo;
 RETURN r||jsonb_build_object('identidade_documental',jsonb_build_object('versao',1,'nfe',true,'fornecedores',fs));
END;$fn$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.documental_permitido(uuid),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb),ew_financeiro_interna.fin_consulta_documental(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_homologacao_capacidades_paginacao.sql
-- Adapter candidato sem grants, somente fixture após #213 e #215.
CREATE FUNCTION public.ew_manutencao_conciliar_pagina(p_empresa_id uuid,p_competencia date,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $fn$
 SELECT ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id,p_competencia,p_limite,p_offset)
$fn$;
CREATE FUNCTION ew_financeiro_interna.fin_consulta_capacidades(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;
BEGIN
 r:=ew_financeiro_interna.fin_consulta_documental(e,inicio,fim);
 IF auth.uid() IS NOT NULL AND coalesce(public.ew_pode(e,'financeiro.consultar'),false) AND coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 AND coalesce(public.ew_pode(e,'estoque.consultar'),false) AND coalesce(public.ew_pode(e,'compras.consultar_valores'),false)
 THEN RETURN r||jsonb_build_object('manutencao_paginada_versao',1);END IF;
 RETURN r;
END;$fn$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),ew_financeiro_interna.fin_consulta_capacidades(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_fronteira_piloto.sql
-- Exclusivamente fixture descartável; NÃO é migração.
-- Fronteira candidata: proprietário confiável, sem login, revisão de ACL obrigatória.
CREATE FUNCTION public.ew_fin_empresa_consultar_piloto(p_empresa_id uuid,p_inicio date,p_fim date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) OR NOT coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN RAISE EXCEPTION 'Sem acesso' USING ERRCODE='42501'; END IF;
 RETURN ew_financeiro_interna.fin_consulta_capacidades(p_empresa_id,p_inicio,p_fim);
END $$;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_pagina(p_empresa_id uuid,p_competencia date,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Sem acesso' USING ERRCODE='42501'; END IF;
 RETURN ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id,p_competencia,p_limite,p_offset);
END $$;
-- O adapter documental existente já exige sessão e cinco flags; elevar somente na fixture.
ALTER FUNCTION public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) SECURITY DEFINER;
REVOKE ALL ON FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date),public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- Sem grants nesta proposta: habilitar apenas em fixture com owner e ACL revisados.

-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_rh_funcoes.sql
-- Candidate for isolated testing only. Historical employee descriptions remain intact.
-- Transaction controlled by preflight
CREATE TABLE ew_financeiro_interna.rh_funcoes(
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),id uuid NOT NULL,nome text NOT NULL CHECK(char_length(btrim(nome)) BETWEEN 2 AND 100),ativo boolean NOT NULL DEFAULT true,
 criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(empresa_id,id)
);
CREATE UNIQUE INDEX rh_funcoes_nome_unico ON ew_financeiro_interna.rh_funcoes(empresa_id,lower(regexp_replace(btrim(nome),'[[:space:]]+',' ','g')));
CREATE TABLE ew_financeiro_interna.rh_funcoes_auditoria(empresa_id uuid NOT NULL,operacao_id uuid NOT NULL,funcao_id uuid NOT NULL,antes jsonb,depois jsonb NOT NULL,usuario_id uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(empresa_id,operacao_id),FOREIGN KEY(empresa_id,funcao_id) REFERENCES ew_financeiro_interna.rh_funcoes(empresa_id,id));
ALTER TABLE ew_financeiro_interna.rh_funcoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.rh_funcoes_auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.rh_funcoes,ew_financeiro_interna.rh_funcoes_auditoria FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD COLUMN funcao_id uuid,ADD CONSTRAINT funcionarios_funcao_fk FOREIGN KEY(empresa_id,funcao_id) REFERENCES ew_financeiro_interna.rh_funcoes(empresa_id,id);
-- Import distinct historical spellings, without altering the recorded original names.
INSERT INTO ew_financeiro_interna.rh_funcoes(empresa_id,id,nome,criado_por)
 SELECT DISTINCT ON (empresa_id,lower(regexp_replace(btrim(funcao),'[[:space:]]+',' ','g'))) empresa_id,gen_random_uuid(),regexp_replace(btrim(funcao),'[[:space:]]+',' ','g'),criado_por
 FROM ew_financeiro_interna.funcionarios_industriais WHERE char_length(btrim(funcao)) BETWEEN 2 AND 100
 ORDER BY empresa_id,lower(regexp_replace(btrim(funcao),'[[:space:]]+',' ','g')),criado_em,id;
UPDATE ew_financeiro_interna.funcionarios_industriais f SET funcao_id=c.id FROM ew_financeiro_interna.rh_funcoes c WHERE c.empresa_id=f.empresa_id AND lower(c.nome)=lower(regexp_replace(btrim(f.funcao),'[[:space:]]+',' ','g'));
CREATE FUNCTION public.ew_rh_funcoes_listar(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome,'ativo',ativo) ORDER BY nome,id),'[]'::jsonb) FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id);
END $fn$;
CREATE FUNCTION public.ew_rh_funcao_salvar(p_empresa_id uuid,p_operacao_id uuid,p_funcao_id uuid,p_nome text,p_ativo boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE a ew_financeiro_interna.rh_funcoes%ROWTYPE;old jsonb;payload jsonb;v_id uuid;v_nome text;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 v_nome:=regexp_replace(btrim(p_nome),'[[:space:]]+',' ','g');
 IF p_operacao_id IS NULL OR p_ativo IS NULL OR v_nome IS NULL OR char_length(v_nome) NOT BETWEEN 2 AND 100 OR v_nome~'[[:cntrl:]]' THEN RAISE EXCEPTION 'Função inválida.';END IF;
 v_id:=coalesce(p_funcao_id,p_operacao_id);
 payload:=jsonb_build_object('id',v_id,'nome',v_nome,'ativo',p_ativo);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RH_FUNCOES',0));
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rh_funcoes_auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id) THEN
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rh_funcoes_auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id AND depois=payload) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
 RETURN payload||jsonb_build_object('repetido',true);END IF;
 SELECT * INTO a FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id AND id=v_id FOR UPDATE;
 IF p_funcao_id IS NOT NULL AND NOT FOUND THEN RAISE EXCEPTION 'Função inexistente.';END IF;
 IF p_funcao_id IS NULL AND FOUND THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
 IF p_funcao_id IS NULL THEN INSERT INTO ew_financeiro_interna.rh_funcoes(empresa_id,id,nome,ativo,criado_por) VALUES(p_empresa_id,v_id,v_nome,p_ativo,auth.uid());
 ELSE old:=jsonb_build_object('id',a.id,'nome',a.nome,'ativo',a.ativo);UPDATE ew_financeiro_interna.rh_funcoes SET nome=v_nome,ativo=p_ativo WHERE empresa_id=p_empresa_id AND id=v_id;END IF;
 INSERT INTO ew_financeiro_interna.rh_funcoes_auditoria(empresa_id,operacao_id,funcao_id,antes,depois,usuario_id) VALUES(p_empresa_id,p_operacao_id,v_id,old,payload,auth.uid());
 RETURN payload||jsonb_build_object('repetido',false);
END $fn$;
-- All new employees, even through an older client, must resolve to a registered active function.
CREATE FUNCTION ew_financeiro_interna.rh_guardar_funcao() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE f ew_financeiro_interna.rh_funcoes%ROWTYPE;
BEGIN
 SELECT * INTO f FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=NEW.empresa_id AND ativo
 AND lower(nome)=lower(regexp_replace(btrim(NEW.funcao),'[[:space:]]+',' ','g')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Selecione uma função ativa cadastrada no RH.';END IF;
 NEW.funcao_id:=f.id;NEW.funcao:=f.nome;RETURN NEW;
END $fn$;
CREATE TRIGGER rh_funcao_obrigatoria BEFORE INSERT ON ew_financeiro_interna.funcionarios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.rh_guardar_funcao();
CREATE FUNCTION public.ew_rh_funcionario_cadastrar(p_empresa_id uuid,p_operacao_id uuid,p_funcao_id uuid,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE nome_func text;old_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 IF p_operacao_id IS NULL OR p_funcao_id IS NULL OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RH_FUNCOES',0));
 SELECT funcao_id,funcao INTO old_id,nome_func FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN IF old_id IS DISTINCT FROM p_funcao_id THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
 ELSE SELECT nome INTO nome_func FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id AND id=p_funcao_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Função indisponível.';END IF;END IF;
 RETURN public.ew_industrial_cadastrar(p_empresa_id,p_operacao_id,'FUNCIONARIO',p_dados||jsonb_build_object('funcao',nome_func));
END $fn$;
REVOKE ALL ON FUNCTION public.ew_rh_funcoes_listar(uuid),public.ew_rh_funcao_salvar(uuid,uuid,uuid,text,boolean),public.ew_rh_funcionario_cadastrar(uuid,uuid,uuid,jsonb),ew_financeiro_interna.rh_guardar_funcao() FROM PUBLIC,anon,authenticated,service_role;
-- No production grants. Fixture grants only.
-- Transaction controlled by preflight
-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/test_support/20261128_proposta_ferramentas_patrimonio.sql
-- Candidate: associate custody inventory with the existing single depreciation ledger.
-- Transaction controlled by preflight
CREATE TABLE ew_financeiro_interna.ferramentas_patrimonio(
 empresa_id uuid NOT NULL,item_id uuid NOT NULL,ativo_id uuid NOT NULL,aquisicao date NOT NULL,operacao_id uuid NOT NULL,payload jsonb NOT NULL,
 criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,item_id),UNIQUE(empresa_id,ativo_id),UNIQUE(empresa_id,operacao_id),
 FOREIGN KEY(empresa_id,item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id,id),
 FOREIGN KEY(empresa_id,ativo_id) REFERENCES ew_financeiro_interna.ativos_industriais(empresa_id,id)
);
ALTER TABLE ew_financeiro_interna.ferramentas_patrimonio ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_patrimonio FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ew_ferramentas_patrimonio_consultar(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 RETURN jsonb_build_object('versao',1,'ativos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'codigo',a.codigo,'descricao',a.descricao,'local_id',a.galpao_id,'inicio',a.inicio,'valor_centavos',a.valor_centavos,'residual_centavos',a.residual_centavos,'vida_meses',a.vida_meses,'item_id',v.item_id,'aquisicao',v.aquisicao,'depreciado_centavos',(SELECT coalesce(sum(d.valor_centavos),0) FROM ew_financeiro_interna.depreciacoes_industriais d WHERE d.empresa_id=a.empresa_id AND d.ativo_id=a.id)) ORDER BY a.codigo,a.id),'[]') FROM ew_financeiro_interna.ativos_industriais a LEFT JOIN ew_financeiro_interna.ferramentas_patrimonio v ON v.empresa_id=a.empresa_id AND v.ativo_id=a.id WHERE a.empresa_id=p_empresa_id));
END $fn$;
CREATE FUNCTION public.ew_ferramenta_patrimonio_vincular(p_empresa_id uuid,p_operacao_id uuid,p_item_id uuid,p_ativo_id uuid,p_aquisicao date,p_inicio date,p_valor_centavos bigint,p_residual_centavos bigint,p_vida_meses integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE f ew_financeiro_interna.ferramentas%ROWTYPE;a ew_financeiro_interna.ativos_industriais%ROWTYPE;v ew_financeiro_interna.ferramentas_patrimonio%ROWTYPE;j jsonb;id_ativo uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_item_id IS NULL OR p_aquisicao IS NULL OR p_aquisicao>(now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Dados patrimoniais inválidos.';END IF;
 IF p_ativo_id IS NOT NULL AND (p_inicio IS NOT NULL OR p_valor_centavos IS NOT NULL OR p_residual_centavos IS NOT NULL OR p_vida_meses IS NOT NULL) THEN RAISE EXCEPTION 'Não sobrescreva dados de ativo existente.';END IF;
 j:=jsonb_build_object('item',p_item_id,'ativo',p_ativo_id,'aquisicao',p_aquisicao,'inicio',p_inicio,'valor',p_valor_centavos,'residual',p_residual_centavos,'vida',p_vida_meses);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO v FROM ew_financeiro_interna.ferramentas_patrimonio WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN IF v.payload IS DISTINCT FROM j THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;RETURN jsonb_build_object('ativo_id',v.ativo_id,'repetido',true);END IF;
 SELECT * INTO f FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_item_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ferramenta indisponível.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_patrimonio WHERE empresa_id=p_empresa_id AND item_id=p_item_id) THEN RAISE EXCEPTION 'Ferramenta já vinculada a patrimônio.';END IF;
 IF p_ativo_id IS NULL THEN
  IF p_inicio IS NULL OR p_inicio<date_trunc('month',p_aquisicao::timestamp)::date OR extract(day from p_inicio)<>1 OR p_valor_centavos IS NULL OR p_residual_centavos IS NULL OR p_vida_meses IS NULL THEN RAISE EXCEPTION 'Informe o início e os dados de depreciação.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND codigo=f.codigo) THEN RAISE EXCEPTION 'Já existe ativo com este código. Vincule o existente.';END IF;
  PERFORM public.ew_industrial_cadastrar(p_empresa_id,p_operacao_id,'ATIVO',jsonb_build_object('galpao_id',f.local_id,'data',p_inicio,'codigo',f.codigo,'nome',f.nome,'valor',p_valor_centavos,'residual',p_residual_centavos,'vida',p_vida_meses));
  id_ativo:=p_operacao_id;
 ELSE id_ativo:=p_ativo_id;END IF;
 SELECT * INTO a FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=id_ativo FOR UPDATE;
 IF NOT FOUND OR a.galpao_id<>f.local_id OR a.inicio<date_trunc('month',p_aquisicao::timestamp)::date THEN RAISE EXCEPTION 'Ativo incompatível com local ou aquisição.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_patrimonio WHERE empresa_id=p_empresa_id AND ativo_id=id_ativo) THEN RAISE EXCEPTION 'Ativo já vinculado a outro item.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_patrimonio(empresa_id,item_id,ativo_id,aquisicao,operacao_id,payload,criado_por) VALUES(p_empresa_id,p_item_id,id_ativo,p_aquisicao,p_operacao_id,j,auth.uid());
 RETURN jsonb_build_object('ativo_id',id_ativo,'repetido',false);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_ferramentas_patrimonio_consultar(uuid),public.ew_ferramenta_patrimonio_vincular(uuid,uuid,uuid,uuid,date,date,bigint,bigint,integer) FROM PUBLIC,anon,authenticated,service_role;
-- Transaction controlled by preflight
-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/proposals/20261128_dez_niveis_nomes_candidato.sql
-- Candidate only. Do not apply directly in production.
-- Transaction controlled by preflight
ALTER TABLE public.ew_niveis_acesso DROP CONSTRAINT ew_niveis_acesso_nivel_check, ADD CONSTRAINT ew_niveis_acesso_nivel_check CHECK(nivel BETWEEN 1 AND 10);
ALTER TABLE public.usuarios_login DROP CONSTRAINT usuarios_login_nivel_acesso_check, ADD CONSTRAINT usuarios_login_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 10);
ALTER TABLE public.usuarios_empresas DROP CONSTRAINT usuarios_empresas_nivel_acesso_check, ADD CONSTRAINT usuarios_empresas_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 10);
INSERT INTO public.ew_niveis_acesso(empresa_id,nivel,nome)
 SELECT e.empresa_id,v.nivel,v.nome FROM (SELECT DISTINCT empresa_id FROM public.ew_niveis_acesso) e
 CROSS JOIN (VALUES (9::smallint,'Reserva 09'),(10::smallint,'Reserva 10')) v(nivel,nome)
 ON CONFLICT (empresa_id,nivel) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT n.empresa_id,n.nivel,c.chave,false FROM public.ew_niveis_acesso n CROSS JOIN public.ew_permissoes_catalogo c WHERE n.nivel IN (9,10)
 ON CONFLICT (empresa_id,nivel,chave) DO NOTHING;
CREATE TABLE public.ew_niveis_nomes_auditoria(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,nivel smallint NOT NULL CHECK(nivel BETWEEN 1 AND 10),usuario_id uuid NOT NULL,antes text NOT NULL,depois text NOT NULL,criado_em timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ew_niveis_nomes_auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ew_niveis_nomes_auditoria FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_salvar_nivel(p_empresa_id uuid, p_nivel smallint, p_flags text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 DECLARE v_old jsonb;v_new jsonb;v_unknown integer;
 BEGIN
 PERFORM public.ew_exigir_permissao('niveis.gerenciar');
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login ul
 WHERE ul.usuario_id=(SELECT auth.uid()) AND ul.empresa_id=p_empresa_id
 AND ul.nivel_acesso=1 AND ul.ativo AND ul.excluido_em IS NULL)
 THEN RAISE EXCEPTION 'Somente nível 01 pode editar níveis.';END IF;
 IF p_nivel IS NULL OR p_nivel NOT BETWEEN 2 AND 10 THEN
  RAISE EXCEPTION 'Nível 01 é protegido para evitar perda do acesso administrativo.';
 END IF;
 IF p_flags IS NULL THEN RAISE EXCEPTION 'Selecione as flags (ou lista vazia).';END IF;
 SELECT count(*) INTO v_unknown FROM unnest(p_flags) k
 WHERE NOT EXISTS(SELECT 1 FROM public.ew_permissoes_catalogo c WHERE c.chave=k);
 IF v_unknown>0 THEN RAISE EXCEPTION 'Existem flags de acesso desconhecidas.';END IF;
 PERFORM 1 FROM public.ew_niveis_acesso
 WHERE empresa_id=p_empresa_id AND nivel=p_nivel FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Nível inexistente.';END IF;
 SELECT coalesce(jsonb_object_agg(chave,permitido),'{}'::jsonb)
 INTO v_old FROM public.ew_niveis_permissoes WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT p_empresa_id,p_nivel,c.chave,c.chave=ANY(p_flags) FROM public.ew_permissoes_catalogo c
 ON CONFLICT (empresa_id,nivel,chave) DO UPDATE SET permitido=excluded.permitido;
 SELECT coalesce(jsonb_object_agg(chave,permitido),'{}'::jsonb)
 INTO v_new FROM public.ew_niveis_permissoes WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_auditoria(empresa_id,nivel,usuario_id,antes,depois)
 VALUES(p_empresa_id,p_nivel,(SELECT auth.uid()),v_old,v_new);
 RETURN jsonb_build_object('nivel',p_nivel,'flags',v_new);
 END;
$function$
;
CREATE OR REPLACE FUNCTION public.ew_listar_niveis(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 DECLARE v_levels jsonb;v_catalog jsonb;
 BEGIN
 PERFORM public.ew_exigir_permissao('niveis.gerenciar');
 IF NOT EXISTS (SELECT 1 FROM public.usuarios_login
 WHERE usuario_id=(select auth.uid()) AND empresa_id=p_empresa_id AND nivel_acesso=1)
 THEN RAISE EXCEPTION 'Somente nível 01 configura a matriz de acesso.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('nivel',n.nivel,'nome',n.nome,
   'flags',(SELECT coalesce(jsonb_object_agg(p.chave,p.permitido),'{}'::jsonb)
    FROM public.ew_niveis_permissoes p WHERE p.empresa_id=n.empresa_id AND p.nivel=n.nivel))
 ORDER BY n.nivel),'[]'::jsonb) INTO v_levels
 FROM public.ew_niveis_acesso n WHERE n.empresa_id=p_empresa_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('chave',chave,'grupo',grupo,
   'descricao',descricao,'ordem',ordem) ORDER BY ordem),'[]'::jsonb) INTO v_catalog
 FROM public.ew_permissoes_catalogo;
 RETURN jsonb_build_object('niveis',v_levels,'catalogo',v_catalog,'versao_niveis',2);
 END;
$function$
;
CREATE FUNCTION public.ew_niveis_rotulos(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 IF auth.uid() IS NULL OR NOT (coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false) OR coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false)) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('nivel',nivel,'nome',nome) ORDER BY nivel),'[]'::jsonb) FROM public.ew_niveis_acesso WHERE empresa_id=p_empresa_id);
END $fn$;
CREATE FUNCTION public.ew_renomear_nivel(p_empresa_id uuid,p_nivel smallint,p_nome text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_nome text;v_old text;
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false)
 OR NOT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas e ON e.usuario_id=l.usuario_id AND e.empresa_id=l.empresa_id WHERE l.usuario_id=auth.uid() AND l.empresa_id=p_empresa_id AND l.ativo AND l.excluido_em IS NULL AND l.nivel_acesso=1 AND e.nivel_acesso=1 AND l.perfil='administrador' AND e.perfil=l.perfil)
 THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501';END IF;
 v_nome:=btrim(p_nome);IF v_nome IS NULL OR char_length(v_nome) NOT BETWEEN 2 AND 80 OR v_nome ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'Nome inválido';END IF;
 SELECT nome INTO v_old FROM public.ew_niveis_acesso WHERE empresa_id=p_empresa_id AND nivel=p_nivel FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Nível inexistente';END IF;
 IF v_old IS DISTINCT FROM v_nome THEN
 UPDATE public.ew_niveis_acesso SET nome=v_nome WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_nomes_auditoria(empresa_id,nivel,usuario_id,antes,depois) VALUES(p_empresa_id,p_nivel,auth.uid(),v_old,v_nome);
 END IF;
 RETURN jsonb_build_object('nivel',p_nivel,'nome',v_nome);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_niveis_rotulos(uuid),public.ew_renomear_nivel(uuid,smallint,text),public.ew_salvar_nivel(uuid,smallint,text[]),public.ew_listar_niveis(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_niveis_rotulos(uuid),public.ew_renomear_nivel(uuid,smallint,text),public.ew_salvar_nivel(uuid,smallint,text[]),public.ew_listar_niveis(uuid) TO authenticated;
-- Transaction controlled by preflight
-- FONTE 1dbe37437a50058c63e7d501108cec26ed9b846b database/proposals/20261128_cadastro_fiscal_multiplos_emissores.sql
-- Candidate fiscal registry. No SEFAZ/municipal calls, no certificate or secret storage.
-- Transaction controlled by preflight
CREATE SCHEMA IF NOT EXISTS ew_fiscal_interna;
REVOKE ALL ON SCHEMA ew_fiscal_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ew_fiscal_interna.emissores(
 empresa_id uuid NOT NULL,emissor_id uuid NOT NULL,dados jsonb NOT NULL CHECK(jsonb_typeof(dados)='object'),atualizado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,emissor_id),FOREIGN KEY(empresa_id,emissor_id) REFERENCES public.ew_empresas_faturamento_catalogo(empresa_id,id) ON DELETE RESTRICT
);
CREATE TABLE ew_fiscal_interna.obras(
 empresa_id uuid NOT NULL,obra_id uuid NOT NULL,dados jsonb NOT NULL CHECK(jsonb_typeof(dados)='object'),atualizado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,obra_id),FOREIGN KEY(empresa_id,obra_id) REFERENCES public.obras(empresa_id,id) ON DELETE RESTRICT
);
CREATE TABLE ew_fiscal_interna.auditoria(
 empresa_id uuid NOT NULL,operacao_id uuid NOT NULL,tipo text NOT NULL CHECK(tipo IN('EMISSOR','OBRA')),entidade_id uuid NOT NULL,antes jsonb,depois jsonb NOT NULL,usuario_id uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(empresa_id,operacao_id)
);
ALTER TABLE ew_fiscal_interna.emissores ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_fiscal_interna.obras ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_fiscal_interna.auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ew_fiscal_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ew_fiscal_interna.exigir(e uuid,editar boolean) RETURNS void LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(e,'cadastros.consultar'),false) OR NOT coalesce(public.ew_pode(e,'financeiro.consultar'),false) OR NOT coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 OR (editar AND (NOT coalesce(public.ew_pode(e,'cadastros.editar'),false) OR NOT coalesce(public.ew_pode(e,'financeiro.faturar'),false)))
 THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501';END IF;
END $fn$;
CREATE FUNCTION public.ew_fiscal_cadastros(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_fiscal_interna.exigir(p_empresa_id,false);
 RETURN jsonb_build_object('versao',1,'emissores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'nome',e.nome,'ativo',e.ativo,'dados',coalesce(f.dados,'{}'::jsonb)) ORDER BY e.nome,e.id),'[]') FROM public.ew_empresas_faturamento_catalogo e LEFT JOIN ew_fiscal_interna.emissores f ON f.empresa_id=e.empresa_id AND f.emissor_id=e.id WHERE e.empresa_id=p_empresa_id),
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'nome',o.nome,'codigo',o.codigo,'dados',coalesce(f.dados,'{}'::jsonb)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN ew_fiscal_interna.obras f ON f.empresa_id=o.empresa_id AND f.obra_id=o.id WHERE o.empresa_id=p_empresa_id AND o.arquivada_em IS NULL),'ambiente','HOMOLOGACAO','emissao_habilitada',false);
END $fn$;
CREATE FUNCTION public.ew_fiscal_cadastro_salvar(p_empresa_id uuid,p_operacao_id uuid,p_tipo text,p_id uuid,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v jsonb;old jsonb;campos text[];k text;doc text;
BEGIN
 PERFORM ew_fiscal_interna.exigir(p_empresa_id,true);
 IF p_operacao_id IS NULL OR p_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN('EMISSOR','OBRA') OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Cadastro inválido';END IF;
 campos:=CASE p_tipo WHEN 'EMISSOR' THEN ARRAY['documento','razao','ie','im','regime','uf','municipio','endereco','cep'] ELSE ARRAY['documento','razao','ie','uf','municipio','endereco','cep','entrega'] END;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_dados) x WHERE NOT x.key=ANY(campos) OR jsonb_typeof(x.value)<>'string' OR char_length(x.value#>>'{}')>300) THEN RAISE EXCEPTION 'Campo fiscal desconhecido ou inválido';END IF;
 v:='{}';FOREACH k IN ARRAY campos LOOP v:=v||jsonb_build_object(k,btrim(coalesce(p_dados->>k,'')));END LOOP;
 doc:=upper(regexp_replace(v->>'documento','[ ./-]','','g'));
 IF doc<>'' AND NOT (doc~'^[A-Z0-9]{12}[0-9]{2}$' OR (p_tipo='OBRA' AND doc~'^[0-9]{11}$')) THEN RAISE EXCEPTION 'Documento com formato inválido';END IF;
 v:=v||jsonb_build_object('documento',doc,'uf',upper(v->>'uf'));
 IF v->>'uf'<>'' AND (v->>'uf') !~ '^(AC|AL|AP|AM|BA|CE|DF|ES|GO|MA|MT|MS|MG|PA|PB|PR|PE|PI|RJ|RN|RS|RO|RR|SC|SP|SE|TO)$' THEN RAISE EXCEPTION 'UF inválida';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FISCAL_CADASTRO',0));
 IF EXISTS(SELECT 1 FROM ew_fiscal_interna.auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id) THEN
  IF NOT EXISTS(SELECT 1 FROM ew_fiscal_interna.auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id AND tipo=p_tipo AND entidade_id=p_id AND depois=v) THEN RAISE EXCEPTION 'Operação reutilizada';END IF;
  RETURN jsonb_build_object('repetido',true,'dados',v);END IF;
 IF p_tipo='EMISSOR' THEN
  PERFORM 1 FROM public.ew_empresas_faturamento_catalogo WHERE empresa_id=p_empresa_id AND id=p_id AND ativo FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Emissor indisponível';END IF;
  SELECT dados INTO old FROM ew_fiscal_interna.emissores WHERE empresa_id=p_empresa_id AND emissor_id=p_id FOR UPDATE;
  INSERT INTO ew_fiscal_interna.emissores VALUES(p_empresa_id,p_id,v,now()) ON CONFLICT(empresa_id,emissor_id) DO UPDATE SET dados=excluded.dados,atualizado_em=excluded.atualizado_em;
 ELSE
  PERFORM 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_id AND arquivada_em IS NULL FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Obra indisponível';END IF;
  SELECT dados INTO old FROM ew_fiscal_interna.obras WHERE empresa_id=p_empresa_id AND obra_id=p_id FOR UPDATE;
  INSERT INTO ew_fiscal_interna.obras VALUES(p_empresa_id,p_id,v,now()) ON CONFLICT(empresa_id,obra_id) DO UPDATE SET dados=excluded.dados,atualizado_em=excluded.atualizado_em;
 END IF;
 INSERT INTO ew_fiscal_interna.auditoria(empresa_id,operacao_id,tipo,entidade_id,antes,depois,usuario_id) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_id,old,v,auth.uid());
 RETURN jsonb_build_object('repetido',false,'dados',v);
END $fn$;
-- Group by actual issuer FK, never by name or by global work issuer. These are contractual values, NOT an invoice.
CREATE FUNCTION public.ew_fiscal_previa_obra(p_empresa_id uuid,p_obra_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE grupos jsonb;
BEGIN
 PERFORM ew_fiscal_interna.exigir(p_empresa_id,false);
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id AND arquivada_em IS NULL) THEN RAISE EXCEPTION 'Obra indisponível';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('emissor_id',g.id,'emissor',g.nome,'ativo',g.ativo,'valor_contratual',g.total,'linhas',g.linhas,'cadastro_fiscal',g.configurado) ORDER BY g.nome,g.id),'[]') INTO grupos FROM (
 SELECT c.id,c.nome,c.ativo,sum(n.valor) total,jsonb_agg(jsonb_build_object('id',n.id,'linha',n.linha,'nome',n.nivel_nome,'categoria',n.categoria_base,'valor',n.valor) ORDER BY n.linha) linhas,coalesce(f.dados->>'documento','')<>'' AND coalesce(f.dados->>'razao','')<>'' configurado
 FROM public.ew_obra_orcamento_niveis n JOIN public.ew_empresas_faturamento_catalogo c ON c.empresa_id=n.empresa_id AND c.id=n.empresa_faturamento_id LEFT JOIN ew_fiscal_interna.emissores f ON f.empresa_id=c.empresa_id AND f.emissor_id=c.id
 WHERE n.empresa_id=p_empresa_id AND n.obra_id=p_obra_id AND n.faturar GROUP BY c.id,c.nome,c.ativo,f.dados
 )g;
 RETURN jsonb_build_object('obra_id',p_obra_id,'grupos',grupos,'destinatario_cadastrado',EXISTS(SELECT 1 FROM ew_fiscal_interna.obras WHERE empresa_id=p_empresa_id AND obra_id=p_obra_id AND coalesce(dados->>'documento','')<>'' AND coalesce(dados->>'razao','')<>''),'emissao_habilitada',false,'status','PREPARACAO_SEM_VALOR_FISCAL');
END $fn$;
REVOKE ALL ON FUNCTION ew_fiscal_interna.exigir(uuid,boolean),public.ew_fiscal_cadastros(uuid),public.ew_fiscal_cadastro_salvar(uuid,uuid,text,uuid,jsonb),public.ew_fiscal_previa_obra(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Transaction controlled by preflight
DO $acl$
DECLARE f record;
BEGIN
 FOR f IN SELECT p.oid::regprocedure AS assinatura FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna','ew_financeiro_interna','ew_fiscal_interna') AND NOT EXISTS(SELECT 1 FROM pg_temp.ew_piloto_funcoes_antes a WHERE a.oid=p.oid)
 LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',f.assinatura);END LOOP;
 IF EXISTS(SELECT * FROM pg_temp.ew_piloto_flags_antes EXCEPT SELECT * FROM public.ew_niveis_permissoes) OR EXISTS(SELECT * FROM pg_temp.ew_piloto_niveis_antes EXCEPT SELECT * FROM public.ew_niveis_acesso) THEN RAISE EXCEPTION 'Níveis ou flags anteriores modificados';END IF;
 IF EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel IN(9,10) AND permitido) THEN RAISE EXCEPTION 'Reserva com permissão';END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN('ew_financeiro_interna','ew_fiscal_interna') AND c.relkind='r' AND NOT c.relrowsecurity) THEN RAISE EXCEPTION 'Tabela privada sem RLS';END IF;
END $acl$;
