-- Candidate fiscal registry. No SEFAZ/municipal calls, no certificate or secret storage.
BEGIN;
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
COMMIT;
