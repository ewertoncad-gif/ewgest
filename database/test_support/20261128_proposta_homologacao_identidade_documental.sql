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
