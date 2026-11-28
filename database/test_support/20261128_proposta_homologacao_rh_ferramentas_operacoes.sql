-- PROPOSTA exclusiva de fixture, após base vazia #200. Não aplicar ao Supabase.
-- Correção da identidade omitida no primeiro inventário de colunas.
DO $guard$ BEGIN IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias) THEN RAISE EXCEPTION 'Exige base vazia';END IF;END;$guard$;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ALTER COLUMN sequencia ADD GENERATED ALWAYS AS IDENTITY;
REVOKE ALL ON SEQUENCE ew_financeiro_interna.ferramentas_ocorrencias_sequencia_seq FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_codigo text, p_nome text, p_tipo text, p_local_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_codigo,''))) NOT BETWEEN 1 AND 50 OR length(btrim(coalesce(p_nome,''))) NOT BETWEEN 2 AND 150 OR p_tipo IS NULL OR p_tipo NOT IN ('MAQUINA','FERRAMENTA','BATERIA','CARREGADOR','MALETA','ACESSORIO') THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.codigo,a.nome,a.tipo,a.local_id) IS DISTINCT FROM (upper(btrim(p_codigo)),btrim(p_nome),p_tipo,p_local_id) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_local_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local indisponível.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas(empresa_id,id,codigo,nome,tipo,local_id,criado_por) VALUES(p_empresa_id,p_operacao_id,upper(btrim(p_codigo)),btrim(p_nome),p_tipo,p_local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_codigo text, p_nome text, p_tipo text, p_local_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_compor_maleta(p_empresa_id uuid, p_maleta_id uuid, p_itens uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 IF p_itens IS NULL OR cardinality(p_itens)>100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) THEN RAISE EXCEPTION 'Composição inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_maleta_id AND tipo='MALETA') OR EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id AND f.id=i AND f.tipo<>'MALETA')) THEN RAISE EXCEPTION 'Maleta ou item inválido.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=p_empresa_id AND c.devolucao_id IS NULL AND NOT c.cancelada AND (c.item_id=p_maleta_id OR c.item_id=ANY(p_itens) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.maleta_itens m WHERE m.empresa_id=c.empresa_id AND m.maleta_id=p_maleta_id AND m.item_id=c.item_id))) THEN RAISE EXCEPTION 'Devolva os componentes antes de alterar a composição.';END IF;
 DELETE FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id AND maleta_id=p_maleta_id;
 INSERT INTO ew_financeiro_interna.maleta_itens SELECT p_empresa_id,p_maleta_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('ok',true);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_compor_maleta(p_empresa_id uuid, p_maleta_id uuid, p_itens uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid, p_operacao_id uuid, p_entrega_id uuid, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;v jsonb;ids uuid[];n bigint;q int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.devolver');
 IF p_operacao_id IS NULL OR jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Devolução inválida.';END IF;
 SELECT array_agg(id ORDER BY id),jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',id,'condicao',btrim(condicao),'estado_retorno',estado_retorno)) ORDER BY id) INTO ids,v FROM jsonb_to_recordset(p_itens)x(id uuid,condicao text,estado_retorno text);
 IF array_position(ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(ids)i)<>cardinality(ids) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(id uuid,condicao text) WHERE length(coalesce(condicao,'')) NOT BETWEEN 2 AND 300) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(estado_retorno text) WHERE estado_retorno NOT IN ('BOM','AVARIA')) THEN RAISE EXCEPTION 'Informe condição de cada item.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.entrega_id IS DISTINCT FROM p_entrega_id OR a.itens IS DISTINCT FROM v THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT count(*) INTO q FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 IF q<>cardinality(ids) THEN RAISE EXCEPTION 'Item não pertence à entrega ou já devolvido.';END IF;
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_devolucoes(empresa_id,id,entrega_id,numero,itens,criado_por) VALUES(p_empresa_id,p_operacao_id,p_entrega_id,n,v,auth.uid());
 UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 -- Avaria confirmada na recepção bloqueia imediatamente nova entrega.
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por,devolucao_id)
 SELECT p_empresa_id,gen_random_uuid(),x.id,'AVARIA',left('Devolução: '||x.condicao,300),0,p_entrega_id,f.local_id,auth.uid(),p_operacao_id
 FROM jsonb_to_recordset(v)x(id uuid,condicao text,estado_retorno text) JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=p_empresa_id AND f.id=x.id
 WHERE x.estado_retorno='AVARIA';
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid, p_operacao_id uuid, p_entrega_id uuid, p_itens jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_entregar(p_empresa_id uuid, p_operacao_id uuid, p_funcionario_id uuid, p_itens uuid[], p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE f ew_financeiro_interna.funcionarios_industriais%ROWTYPE; a ew_financeiro_interna.ferramentas_entregas%ROWTYPE;v jsonb;n bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.entregar');
 IF p_operacao_id IS NULL OR p_itens IS NULL OR cardinality(p_itens) NOT BETWEEN 1 AND 100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Entrega inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.funcionario_id IS DISTINCT FROM p_funcionario_id OR a.motivo IS DISTINCT FROM btrim(p_motivo) OR (SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'id')::uuid) FROM jsonb_array_elements(a.itens)x) IS DISTINCT FROM (SELECT array_agg(i ORDER BY i) FROM unnest(p_itens)i) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_funcionario_id FOR UPDATE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND tipo='FUNCIONARIO' AND entidade_id=p_funcionario_id AND evento='DESLIGAMENTO') THEN RAISE EXCEPTION 'Funcionário indisponível.';END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=i)) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=ANY(p_itens) AND devolucao_id IS NULL AND NOT cancelada) THEN RAISE EXCEPTION 'Item indisponível ou já entregue.';END IF;
 SELECT jsonb_agg(jsonb_build_object('id',id,'codigo',codigo,'nome',nome,'tipo',tipo) ORDER BY id) INTO v FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=ANY(p_itens);
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_entregas(empresa_id,id,numero,funcionario_id,funcionario_nome,matricula,itens,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,n,f.id,f.nome,f.matricula,v,btrim(p_motivo),auth.uid());
 INSERT INTO ew_financeiro_interna.ferramentas_custodia(empresa_id,entrega_id,item_id) SELECT p_empresa_id,p_operacao_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_entregar(p_empresa_id uuid, p_operacao_id uuid, p_funcionario_id uuid, p_itens uuid[], p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_romaneio_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_estornos%ROWTYPE;e ew_financeiro_interna.ferramentas_entregas%ROWTYPE;d ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;ids uuid[];
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.estornar');
 IF p_operacao_id IS NULL OR p_romaneio_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('ENTREGA','DEVOLUCAO') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.tipo,a.romaneio_id,a.motivo) IS DISTINCT FROM (p_tipo,p_romaneio_id,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 IF p_tipo='ENTREGA' THEN
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR e.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Entrega inexistente ou estornada.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND estorno_id IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro as devoluções ativas.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id IS NULL AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(e.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND (o.entrega_id=e.id OR o.criado_em>=e.criado_em)) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 ELSE
  SELECT * INTO d FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR d.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Devolução inexistente ou estornada.';END IF;
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=d.entrega_id AND estorno_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Entrega original indisponível.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(d.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c JOIN ew_financeiro_interna.ferramentas_entregas t ON t.empresa_id=c.empresa_id AND t.id=c.entrega_id WHERE c.empresa_id=p_empresa_id AND c.item_id=ANY(ids) AND t.numero>e.numero AND NOT c.cancelada) THEN RAISE EXCEPTION 'Item já movimentado em entrega posterior.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND o.devolucao_id IS DISTINCT FROM d.id AND o.criado_em>=d.criado_em) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_estornos(empresa_id,id,tipo,romaneio_id,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_romaneio_id,btrim(p_motivo),auth.uid());
 IF p_tipo='ENTREGA' THEN
  UPDATE ew_financeiro_interna.ferramentas_entregas SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=e.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET cancelada=true WHERE empresa_id=p_empresa_id AND entrega_id=e.id;
 ELSE
  UPDATE ew_financeiro_interna.ferramentas_devolucoes SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=d.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=NULL WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id;
 END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_romaneio_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid, p_operacao_id uuid, p_item_id uuid, p_estado text, p_motivo text, p_custo_centavos bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ferramentas_ocorrencias%ROWTYPE; f ew_financeiro_interna.ferramentas%ROWTYPE; anterior text; entrega uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.ocorrencias');
 IF p_operacao_id IS NULL OR p_item_id IS NULL OR p_estado IS NULL OR p_estado NOT IN ('DISPONIVEL','AVARIA','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA','EXTRAVIO')
 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 OR p_custo_centavos IS NULL OR p_custo_centavos NOT BETWEEN 0 AND 100000000000
 OR (p_custo_centavos>0 AND p_estado<>'DISPONIVEL') THEN RAISE EXCEPTION 'Ocorrência inválida; custo efetivo somente no encerramento.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.item_id,a.estado,a.motivo,a.custo_centavos) IS DISTINCT FROM (p_item_id,p_estado,btrim(p_motivo),p_custo_centavos) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_item_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ferramenta inexistente.';END IF;
 SELECT entrega_id INTO entrega FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=p_item_id AND devolucao_id IS NULL AND NOT cancelada;
 anterior:=ew_financeiro_interna.ferramenta_estado(p_empresa_id,p_item_id);
 IF anterior=p_estado THEN RAISE EXCEPTION 'Estado já registrado.';END IF;
 IF entrega IS NOT NULL AND p_estado IN ('DISPONIVEL','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Registre a devolução física antes de liberar ou enviar para manutenção.';END IF;
 IF anterior='EXTRAVIO' AND p_estado NOT IN ('DISPONIVEL','AVARIA') THEN RAISE EXCEPTION 'Registre a recuperação antes da manutenção.';END IF;
 IF p_custo_centavos>0 AND anterior NOT IN ('MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Custo permitido somente no encerramento da manutenção.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_item_id,p_estado,btrim(p_motivo),p_custo_centavos,entrega,f.local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid, p_operacao_id uuid, p_item_id uuid, p_estado text, p_motivo text, p_custo_centavos bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE g uuid;d date;cod text;nom text;fun text;a bigint;b bigint;c bigint;vida int;
BEGIN
 IF p_tipo='FUNCIONARIO' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 ELSIF p_tipo='FOLHA' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.folha');
 ELSE PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);END IF;
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('FUNCIONARIO','FOLHA','ATIVO') OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 g:=(p_dados->>'galpao_id')::uuid;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=g AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local ativo indisponível.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|CAD_INDUSTRIAL|'||p_operacao_id::text,0));
 d:=(p_dados->>'data')::date;
 IF d IS NULL OR d>(now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Data inválida.';END IF;
 IF p_tipo='FUNCIONARIO' THEN
  cod:=upper(btrim(coalesce(p_dados->>'codigo','')));nom:=btrim(coalesce(p_dados->>'nome',''));fun:=btrim(coalesce(p_dados->>'funcao',''));
  IF length(cod) NOT BETWEEN 1 AND 50 OR length(nom) NOT BETWEEN 2 AND 150 OR length(fun) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Dados de funcionário inválidos.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND matricula=cod AND nome=nom AND funcao=fun AND galpao_id=g AND admissao=d) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.funcionarios_industriais(empresa_id,id,matricula,nome,funcao,galpao_id,admissao,criado_por) VALUES(p_empresa_id,p_operacao_id,cod,nom,fun,g,d,auth.uid());
 ELSIF p_tipo='FOLHA' THEN
  a:=(p_dados->>'salarios')::bigint;b:=(p_dados->>'encargos')::bigint;c:=(p_dados->>'beneficios')::bigint;nom:=btrim(coalesce(p_dados->>'referencia',''));
  IF a IS NULL OR b IS NULL OR c IS NULL OR least(a,b,c)<0 OR greatest(a,b,c)>100000000000000 OR length(nom) NOT BETWEEN 5 AND 300 OR extract(day from d)<>1 THEN RAISE EXCEPTION 'Folha gerencial inválida.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND galpao_id=g AND competencia=d AND salarios=a AND encargos=b AND beneficios=c AND referencia=nom) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.folhas_industriais(empresa_id,id,galpao_id,competencia,salarios,encargos,beneficios,referencia,criado_por) VALUES(p_empresa_id,p_operacao_id,g,d,a,b,c,nom,auth.uid());
 ELSE
  cod:=upper(btrim(coalesce(p_dados->>'codigo','')));nom:=btrim(coalesce(p_dados->>'nome',''));a:=(p_dados->>'valor')::bigint;b:=(p_dados->>'residual')::bigint;vida:=(p_dados->>'vida')::int;
  IF length(cod) NOT BETWEEN 1 AND 50 OR length(nom) NOT BETWEEN 2 AND 150 OR a IS NULL OR b IS NULL OR vida IS NULL OR a NOT BETWEEN 1 AND 100000000000000 OR b NOT BETWEEN 0 AND a OR vida NOT BETWEEN 1 AND 1200 OR extract(day from d)<>1 THEN RAISE EXCEPTION 'Ativo inválido.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id) THEN
   IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id AND codigo=cod AND descricao=nom AND galpao_id=g AND inicio=d AND valor_centavos=a AND residual_centavos=b AND vida_meses=vida) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
   RETURN jsonb_build_object('repetido',true);
  END IF;
  INSERT INTO ew_financeiro_interna.ativos_industriais(empresa_id,id,codigo,descricao,galpao_id,inicio,valor_centavos,residual_centavos,vida_meses,criado_por) VALUES(p_empresa_id,p_operacao_id,cod,nom,g,d,a,b,vida,auth.uid());
 END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_cadastrar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_dados jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_estornar_folha(p_empresa_id uuid, p_operacao_id uuid, p_folha_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE f ew_financeiro_interna.folhas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.folha');
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.estornar_folha');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Justificativa inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FOLHA_ESTORNO|'||p_operacao_id::text,0));
 SELECT * INTO f FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=p_empresa_id AND estorno_id=p_operacao_id;
 IF FOUND THEN
  IF f.id IS DISTINCT FROM p_folha_id OR f.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 UPDATE ew_financeiro_interna.folhas_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_folha_id AND estornado_em IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Folha ativa indisponível.';END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_estornar_folha(p_empresa_id uuid, p_operacao_id uuid, p_folha_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.estornar_horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Informe justificativa válida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS_ESTORNO|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND estorno_operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.operacao_id IS DISTINCT FROM p_registro_id OR h.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 UPDATE ew_financeiro_interna.horas_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_operacao_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND operacao_id=p_registro_id AND estornado_em IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registro ativo indisponível.';END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_data IS NULL OR p_data>(now() AT TIME ZONE 'America/Recife')::date OR p_minutos IS NULL OR p_minutos NOT BETWEEN 0 AND 10000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Dados de horas inválidos.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.galpao_id IS DISTINCT FROM p_galpao_id OR h.data_trabalho IS DISTINCT FROM p_data OR h.minutos IS DISTINCT FROM p_minutos OR h.motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_galpao_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local ativo indisponível.';END IF;
 INSERT INTO ew_financeiro_interna.horas_industriais(empresa_id,operacao_id,galpao_id,data_trabalho,minutos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_galpao_id,p_data,p_minutos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
