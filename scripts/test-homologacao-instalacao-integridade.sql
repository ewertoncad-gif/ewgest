\set ON_ERROR_STOP on
-- Read-only, deterministic fingerprints of disposable finance tables.
BEGIN READ ONLY;
DO $$ BEGIN
 IF current_database() NOT IN ('ewgest_instalacao_ci','ewgest_instalacao_restore_ci') THEN RAISE EXCEPTION 'Auditoria exclusiva CI';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes a JOIN ew_financeiro_interna.rateios_industriais r ON r.empresa_id=a.empresa_id AND r.titulo_id=a.titulo_id WHERE a.estornado_em IS NULL AND r.estornado_em IS NULL) THEN RAISE EXCEPTION 'Dupla destinação ativa';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_lotes l WHERE (SELECT count(*) FROM ew_financeiro_interna.instalacao_apropriacoes a WHERE a.empresa_id=l.empresa_id AND a.lote_id=l.id)<>jsonb_array_length(l.linhas) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes a WHERE a.empresa_id=l.empresa_id AND a.lote_id=l.id AND (a.estornado_em IS NULL)<>(l.estornado_em IS NULL))) THEN RAISE EXCEPTION 'Histórico de lote inconsistente';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.ferramentas_ocorrencias)<>10000 THEN RAISE EXCEPTION 'Carga de manutenção incompleta';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE (SELECT coalesce(sum(b.valor_centavos),0) FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL)>t.valor_centavos) THEN RAISE EXCEPTION 'Baixa supera título';END IF;
END $$;
SELECT 'titulos',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.titulos t
UNION ALL SELECT 'baixas',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.baixas t
UNION ALL SELECT 'lotes',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.instalacao_lotes t
UNION ALL SELECT 'instalacao',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.instalacao_apropriacoes t
UNION ALL SELECT 'industrial',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.rateios_industriais t
UNION ALL SELECT 'manutencao',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.manutencao_conciliacoes t
UNION ALL SELECT 'folha',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.vinculos_origens_industriais t
UNION ALL SELECT 'ocorrencias',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.ferramentas_ocorrencias t
ORDER BY 1;
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.prosecdef,coalesce(p.proacl::text,'DEFAULT'),coalesce(p.proconfig::text,'')
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','ew_financeiro_interna') AND p.proname LIKE 'ew_%' ORDER BY 1,2,3;
COMMIT;
