-- Exclusivamente fixture PostgreSQL descartável. Funções copiadas do catálogo de homologação.
\set ON_ERROR_STOP on
BEGIN;
ALTER TABLE ew_compras_interna.custo_eventos ADD COLUMN parte integer, ADD COLUMN criado_por uuid, ADD COLUMN estornado_por uuid, ADD COLUMN estorno_operacao uuid;
ALTER TABLE ew_compras_interna.custo_eventos ALTER COLUMN evento_id SET DEFAULT gen_random_uuid();
ALTER TABLE ew_compras_interna.custo_fragmentos ALTER COLUMN fragmento_id SET DEFAULT gen_random_uuid();
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_estornar_evento(p_empresa uuid, p_lote uuid, p_evento uuid, p_op uuid, p_usuario uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e ew_compras_interna.custo_eventos%ROWTYPE;
BEGIN
 IF p_op IS NULL OR p_usuario IS NULL THEN RAISE EXCEPTION 'Estorno inválido'; END IF;
 PERFORM 1 FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote AND cancelado_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
 IF NOT FOUND THEN RAISE EXCEPTION 'Evento inexistente'; END IF;
 IF e.estornado_em IS NOT NULL THEN IF e.estorno_operacao=p_op THEN RETURN; END IF; RAISE EXCEPTION 'Evento já estornado'; END IF;
 IF EXISTS(SELECT 1 FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_eventos z ON z.empresa_id=f.empresa_id AND z.lote_id=f.lote_id AND z.fragmento_origem=f.fragmento_id AND z.estornado_em IS NULL WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.evento_origem=p_evento) THEN RAISE EXCEPTION 'Estorne primeiro as movimentações dependentes'; END IF;
 UPDATE ew_compras_interna.custo_eventos SET estornado_em=clock_timestamp(),estornado_por=p_usuario,estorno_operacao=p_op WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
END;$function$;
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_mover_fragmento(p_empresa uuid, p_lote uuid, p_fragmento uuid, p_op uuid, p_parte integer, p_qtd numeric, p_tipo text, p_local uuid, p_galpao text, p_usuario uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE l ew_compras_interna.custo_lotes%ROWTYPE; a ew_compras_interna.custo_fragmentos%ROWTYPE; e ew_compras_interna.custo_eventos%ROWTYPE; v uuid; cent bigint;
BEGIN
 IF p_usuario IS NULL OR p_op IS NULL OR p_qtd IS NULL OR p_qtd<=0 OR p_qtd>1000000 OR p_qtd<>round(p_qtd,3) THEN RAISE EXCEPTION 'Operação inválida'; END IF;
 SELECT * INTO l FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote FOR UPDATE;
 IF NOT FOUND OR l.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND operacao_id=p_op AND parte=p_parte;
 IF FOUND THEN
  IF e.estornado_em IS NOT NULL OR (e.lote_id,e.fragmento_origem,e.quantidade,e.destino_tipo,e.destino_id,e.destino_galpao) IS DISTINCT FROM (p_lote,p_fragmento,p_qtd,p_tipo,p_local,p_galpao) THEN RAISE EXCEPTION 'Operação reutilizada'; END IF;
  RETURN e.evento_id;
 END IF;
 SELECT f.* INTO a FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_saldos_fragmentos s USING(empresa_id,lote_id,fragmento_id)
 WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.fragmento_id=p_fragmento;
 IF NOT FOUND OR a.tipo='PRODUCAO' OR p_qtd>a.fim-a.inicio OR (a.tipo,a.local_id,a.galpao)=(p_tipo,p_local,p_galpao)
 OR (p_tipo='PRODUCAO' AND (a.tipo<>'OBRA' OR a.local_id<>p_local)) THEN RAISE EXCEPTION 'Fragmento indisponível ou destino inválido'; END IF;
 cent:=(round(l.custo_centavos::numeric*(a.inicio+p_qtd)/l.quantidade)-round(l.custo_centavos::numeric*a.inicio/l.quantidade))::bigint;
 INSERT INTO ew_compras_interna.custo_eventos(empresa_id,lote_id,operacao_id,parte,fragmento_origem,quantidade,destino_tipo,destino_id,destino_galpao,custo_centavos,criado_por)
 VALUES(p_empresa,p_lote,p_op,p_parte,p_fragmento,p_qtd,p_tipo,p_local,p_galpao,cent,p_usuario) RETURNING evento_id INTO v;
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio,a.inicio+p_qtd,p_tipo,p_local,p_galpao,v);
 IF a.inicio+p_qtd<a.fim THEN
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio+p_qtd,a.fim,a.tipo,a.local_id,a.galpao,v);
 END IF;
 RETURN v;
END;$function$;
DO $fluxo$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';o uuid:='00000000-0000-0000-0000-000000000002';l uuid:='00000000-0000-0000-0000-000000000003';o2 uuid:=gen_random_uuid();u uuid:=gen_random_uuid();op uuid:=gen_random_uuid();op2 uuid:=gen_random_uuid();rev uuid:=gen_random_uuid();f uuid;f2 uuid;tr uuid;co uuid;m uuid:=gen_random_uuid();negado boolean;
BEGIN
 INSERT INTO public.obras VALUES(o2,e);
 SELECT fragmento_id INTO STRICT f FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l AND tipo='OBRA' AND local_id=o;
 tr:=ew_compras_interna.custo_mover_fragmento(e,l,f,op,1,3,'OBRA',o2,'IMBIRIBEIRA',u);
 IF ew_compras_interna.custo_mover_fragmento(e,l,f,op,1,3,'OBRA',o2,'IMBIRIBEIRA',u) IS DISTINCT FROM tr THEN RAISE EXCEPTION 'Idempotência falhou';END IF;
 IF (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l)<>100000 THEN RAISE EXCEPTION 'Transferência alterou total';END IF;
 SELECT fragmento_id INTO STRICT f2 FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l AND tipo='OBRA' AND local_id=o2;
 co:=ew_compras_interna.custo_mover_fragmento(e,l,f2,op2,1,1,'PRODUCAO',o2,'IMBIRIBEIRA',u);
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(m,e,o2,-1,'PLANO_CORTE','IMBIRIBEIRA');
 INSERT INTO ew_compras_interna.custo_consumos_integrados VALUES(e,m,op2,1,NULL);
 PERFORM public.test_esperar('SEM_DIVERGENCIAS_NOS_CRITERIOS');
 IF (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l AND tipo='PRODUCAO')<>30000 THEN RAISE EXCEPTION 'Custo consumido incorreto';END IF;
 negado:=false;BEGIN PERFORM ew_compras_interna.custo_estornar_evento(e,l,tr,rev,u);EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Estorne primeiro as movimentações dependentes%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Estorno sem resolver dependências';END IF;
 PERFORM ew_compras_interna.custo_estornar_evento(e,l,co,rev,u);
 UPDATE ew_compras_interna.custo_consumos_integrados SET estornado_em=now() WHERE movimento_id=m;
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(gen_random_uuid(),e,o2,1,'ESTORNO','IMBIRIBEIRA');
 PERFORM ew_compras_interna.custo_estornar_evento(e,l,tr,rev,u);
 PERFORM ew_compras_interna.custo_estornar_evento(e,l,tr,rev,u);
 IF (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l AND tipo='OBRA' AND local_id=o)<>80000 OR EXISTS(SELECT 1 FROM ew_compras_interna.custo_saldos_fragmentos WHERE lote_id=l AND local_id=o2) THEN RAISE EXCEPTION 'Estorno não restituiu saldo';END IF;
 PERFORM public.test_esperar('SEM_DIVERGENCIAS_NOS_CRITERIOS');
END;$fluxo$;
ROLLBACK;
SELECT 'PASS: funções vigentes de transferência de custo, consumo, dependência e estorno' resultado;
