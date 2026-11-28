\set ON_ERROR_STOP on
\ir test-auditoria-tratamento-postgres.sql
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN status text DEFAULT 'cancelado', ADD COLUMN valor_total numeric DEFAULT 0;
ALTER TABLE public.ew_obra_faturamentos_itens ADD COLUMN valor_total numeric DEFAULT 0;
ALTER TABLE public.ew_compras_pedidos ADD COLUMN obra_id uuid;
ALTER TABLE ew_compras_interna.custo_consumos_integrados ADD COLUMN quantidade numeric;
ALTER TABLE ew_compras_interna.custo_eventos ADD COLUMN quantidade numeric;
BEGIN;
\ir ../database/proposals/20261128_auditoria_valores_v462990.sql
COMMIT;
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; o uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); f uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); n uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); q uuid:=gen_random_uuid();
BEGIN
 INSERT INTO public.obras VALUES(o,e);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo) VALUES(s,e,o,'VALIDA');
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,status,valor_total) VALUES(f,e,o,'emitido',100),(g,e,o,'emitido',80),(gen_random_uuid(),e,o,'cancelado',90),(gen_random_uuid(),b,o,'emitido',50);
 INSERT INTO public.ew_obra_faturamentos_itens(id,empresa_id,faturamento_id,esquadria_id,valor_total) VALUES(gen_random_uuid(),e,f,s,100),(gen_random_uuid(),e,g,s,70);
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,local_estoque,variacao_id,comprimento_mm,unidade,quantidade_delta) VALUES(m,e,o,'A',gen_random_uuid(),6000,'BT',-2),(n,e,o,'A',gen_random_uuid(),6000,'BT',-3);
 INSERT INTO ew_compras_interna.custo_consumos_integrados(empresa_id,movimento_id,operacao_custo,estornado_em,quantidade) VALUES(e,m,p,null,2),(e,n,q,null,4),(e,gen_random_uuid(),gen_random_uuid(),now(),8),(b,m,gen_random_uuid(),null,20);
 INSERT INTO ew_compras_interna.custo_eventos(empresa_id,operacao_id,estornado_em,quantidade) VALUES(e,p,null,2),(e,q,null,3),(e,q,now(),1),(b,q,null,1);
END $$;
UPDATE ew_auditoria_interna.historico SET consultado_em=consultado_em-interval '2 minutes';
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; r jsonb; x jsonb; d jsonb; n integer:=0; a uuid; negado boolean;
BEGIN
 r:=public.ew_auditoria_integrada(e);
 IF (r->>'total_previsto')::int<>33 OR jsonb_array_length(r->'verificacoes')<>33 THEN RAISE EXCEPTION 'Cobertura incorreta'; END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
  IF x->>'chave' IN ('faturamento_total_itens','consumo_quantidade_fisica','consumo_quantidade_eventos') THEN
   d:=public.ew_auditoria_detalhar(e,x->>'chave');n:=n+1;
   IF (x->>'registros')::int<>2 OR (x->>'divergencias')::int<>1 OR jsonb_array_length(d->'itens')<>1 THEN RAISE EXCEPTION 'Conciliação incorreta: %',x; END IF;
  END IF;
 END LOOP;
 IF n<>3 THEN RAISE EXCEPTION 'Regra ausente'; END IF;
 a:=gen_random_uuid();PERFORM public.ew_auditoria_registrar(e,a);
 r:=public.ew_auditoria_tratamentos(e,a,'consumo_quantidade_eventos');IF r->>'setor'<>'financeiro' THEN RAISE EXCEPTION 'Setor incorreto';END IF;
 r:=public.ew_auditoria_historico(e);
 FOR x IN SELECT * FROM jsonb_array_elements(r->'historico'->0->'verificacoes') LOOP
  IF x->>'chave' IN ('faturamento_total_itens','consumo_quantidade_fisica','consumo_quantidade_eventos') AND ((x->>'evidencia_completa')::boolean IS DISTINCT FROM true OR jsonb_array_length(x->'referencias')<>1) THEN RAISE EXCEPTION 'Evidência ausente: %',x;END IF;
 END LOOP;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e,'faturamento_total_itens'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Financeiro sem flag'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_index x JOIN pg_class i ON i.oid=x.indexrelid WHERE i.relname IN ('ew_audit_cot_solic_empresa_idx','ew_audit_ped_obra_empresa_idx','ew_audit_receb_ped_empresa_idx','ew_audit_fatura_esq_empresa_idx') AND x.indisvalid AND x.indisready)<>4 THEN RAISE EXCEPTION 'Índices inválidos';END IF;
END $$;
