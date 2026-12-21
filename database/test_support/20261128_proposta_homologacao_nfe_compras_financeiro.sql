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
