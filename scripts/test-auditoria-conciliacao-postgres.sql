\set ON_ERROR_STOP on
\ir test-auditoria-rastreabilidade-postgres.sql
CREATE TABLE public.liberacoes_corte(id uuid,esquadria_id uuid,cancelado_em timestamptz);
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN cancelado_em timestamptz;
CREATE TABLE ew_financeiro_interna.rateios_industriais(id uuid,empresa_id uuid,titulo_id uuid,liberacao_id uuid,obra_id uuid,esquadria_id uuid,estornado_em timestamptz);
CREATE TABLE ew_financeiro_interna.reconhecimento_material(id uuid,empresa_id uuid,movimento_id uuid,faturamento_id uuid,obra_id uuid,estornado_em timestamptz);
BEGIN;
\ir ../database/proposals/20261128_auditoria_conciliacao_v462988.sql
COMMIT;
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; o uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); l uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); f uuid:=gen_random_uuid();
BEGIN
 INSERT INTO public.obras VALUES(o,e);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo) VALUES(s,e,o,'VALIDA');
 INSERT INTO ew_financeiro_interna.titulos VALUES(e,t,1000,null);
 INSERT INTO public.liberacoes_corte VALUES(l,s,null);
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,local_estoque,variacao_id,comprimento_mm,unidade,quantidade_delta) VALUES(m,e,o,'A',gen_random_uuid(),6000,'BT',1);
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id) VALUES(f,e,o);
 INSERT INTO ew_financeiro_interna.rateios_industriais VALUES(gen_random_uuid(),e,t,l,o,s,null),(gen_random_uuid(),e,gen_random_uuid(),gen_random_uuid(),o,s,null),(gen_random_uuid(),e,gen_random_uuid(),gen_random_uuid(),o,s,now()),(gen_random_uuid(),b,t,l,o,s,null);
 INSERT INTO ew_financeiro_interna.reconhecimento_material VALUES(gen_random_uuid(),e,m,f,o,null),(gen_random_uuid(),e,gen_random_uuid(),gen_random_uuid(),o,null),(gen_random_uuid(),e,gen_random_uuid(),gen_random_uuid(),o,now()),(gen_random_uuid(),b,m,f,o,null);
END $$;
UPDATE ew_auditoria_interna.historico SET consultado_em=consultado_em-interval '2 minutes';
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; r jsonb; x jsonb; d jsonb; n integer:=0; negado boolean;
BEGIN
 r:=public.ew_auditoria_integrada(e);
 IF (r->>'total_previsto')::int<>30 OR jsonb_array_length(r->'verificacoes')<>30 THEN RAISE EXCEPTION 'Cobertura incorreta'; END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
  IF x->>'chave' IN ('rateio_liberacao','rateio_titulo','reconhecimento_faturamento','reconhecimento_movimento') THEN
   d:=public.ew_auditoria_detalhar(e,x->>'chave');n:=n+1;
   IF (x->>'registros')::int<>2 OR (x->>'divergencias')::int<>1 OR jsonb_array_length(d->'itens')<>1 THEN RAISE EXCEPTION 'Conciliação incorreta: %',x; END IF;
  END IF;
 END LOOP;
 IF n<>4 THEN RAISE EXCEPTION 'Regra ausente'; END IF;
 PERFORM public.ew_auditoria_registrar(e,gen_random_uuid());
 r:=public.ew_auditoria_historico(e);
 FOR x IN SELECT * FROM jsonb_array_elements(r->'historico'->0->'verificacoes') LOOP
  IF x->>'chave' IN ('rateio_liberacao','rateio_titulo','reconhecimento_faturamento','reconhecimento_movimento') AND ((x->>'evidencia_completa')::boolean IS DISTINCT FROM true OR jsonb_array_length(x->'referencias')<>1) THEN RAISE EXCEPTION 'Evidência ausente: %',x; END IF;
 END LOOP;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e,'rateio_titulo'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Financeiro sem flag'; END IF;
 r:=public.ew_auditoria_historico(e); IF jsonb_array_length(r->'historico'->0->'verificacoes')<>1 THEN RAISE EXCEPTION 'Histórico sem filtro'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_index x JOIN pg_class i ON i.oid=x.indexrelid WHERE i.relname IN ('ew_audit_rateio_liberacao_empresa_idx','ew_audit_reconhecimento_faturamento_empresa_idx') AND x.indisvalid AND x.indisready)<>2 THEN RAISE EXCEPTION 'Índices inválidos'; END IF;
END $$;
