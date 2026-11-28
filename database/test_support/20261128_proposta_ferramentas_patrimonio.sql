-- Candidate: associate custody inventory with the existing single depreciation ledger.
BEGIN;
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
COMMIT;
