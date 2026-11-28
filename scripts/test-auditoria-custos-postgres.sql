\set ON_ERROR_STOP on
\ir test-auditoria-pendencias-postgres.sql
ALTER TABLE public.ew_compras_cotacoes ADD COLUMN fornecedor_id uuid;
ALTER TABLE public.ew_compras_pedidos ADD COLUMN fornecedor_id uuid, ADD COLUMN local_empresa_id uuid;
ALTER TABLE public.ew_compras_solicitacoes ADD COLUMN agrupada_em uuid, ADD COLUMN local_empresa_id uuid, ADD COLUMN obra_id uuid;
ALTER TABLE ew_compras_interna.custo_transferencias_integradas ADD COLUMN fluxo text, ADD COLUMN transferencia_id uuid, ADD COLUMN quantidade numeric;
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,quantidade numeric,custo_centavos bigint,cancelado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_saldos_fragmentos(empresa_id uuid,lote_id uuid,quantidade numeric,custo_centavos bigint);
CREATE TABLE ew_compras_interna.transferencias_fisicas_custo(empresa_id uuid,fluxo text,transferencia_id uuid,estado text,quantidade numeric);
BEGIN;
\ir ../database/proposals/20261128_auditoria_custos_v462992.sql
COMMIT;
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; l uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
BEGIN
 INSERT INTO ew_compras_interna.custo_lotes VALUES(e,l,3,100,null),(e,m,3,100,null),(e,gen_random_uuid(),3,100,now()),(b,gen_random_uuid(),3,100,null);
 INSERT INTO ew_compras_interna.custo_saldos_fragmentos VALUES(e,l,1,33),(e,l,2,67),(e,m,1,33),(b,m,2,67);
 INSERT INTO ew_compras_interna.custo_transferencias_integradas(empresa_id,operacao_custo,estornado_em,fluxo,transferencia_id,quantidade) VALUES(e,gen_random_uuid(),null,'OBRAS',t,2),(e,gen_random_uuid(),null,'OBRAS',u,3),(e,gen_random_uuid(),now(),'OBRAS',gen_random_uuid(),1);
 INSERT INTO ew_compras_interna.transferencias_fisicas_custo VALUES(e,'OBRAS',t,'ATIVA',2),(e,'OBRAS',u,'ESTORNADA',3),(b,'OBRAS',u,'ATIVA',3);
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
 IF (r->>'total_previsto')::int<>36 OR jsonb_array_length(r->'verificacoes')<>36 THEN RAISE EXCEPTION 'Cobertura incorreta';END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
  IF x->>'chave' IN ('lote_conservacao_quantidade','lote_conservacao_centavos','transferencia_quantidade_fisica') THEN
   d:=public.ew_auditoria_detalhar(e,x->>'chave');n:=n+1;
   IF (x->>'registros')::int<>2 OR (x->>'divergencias')::int<>1 OR jsonb_array_length(d->'itens')<>1 THEN RAISE EXCEPTION 'Conciliação incorreta: %',x;END IF;
  END IF;
 END LOOP;
 IF n<>3 THEN RAISE EXCEPTION 'Regra ausente';END IF;
 a:=gen_random_uuid();PERFORM public.ew_auditoria_registrar(e,a);
 r:=public.ew_auditoria_tratamentos(e,a,'lote_conservacao_centavos');IF r->>'setor'<>'financeiro' THEN RAISE EXCEPTION 'Setor incorreto';END IF;
 r:=public.ew_auditoria_pendencias(e);IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'pendencias') AS z(item) WHERE z.item->>'chave'='lote_conservacao_centavos') THEN RAISE EXCEPTION 'Nova regra ausente do painel';END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 negado:=false;BEGIN PERFORM public.ew_auditoria_detalhar(e,'lote_conservacao_centavos');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Financeiro sem flag';END IF;
END $$;
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM pg_index x JOIN pg_class i ON i.oid=x.indexrelid WHERE i.relname IN ('ew_audit_cot_forn_empresa_idx','ew_audit_ped_cot_empresa_idx','ew_audit_ped_forn_empresa_idx','ew_audit_ped_local_empresa_idx','ew_audit_ped_solic_empresa_idx','ew_audit_solic_grupo_empresa_idx','ew_audit_solic_local_empresa_idx','ew_audit_solic_obra_empresa_idx') AND x.indisvalid AND x.indisready)<>8 THEN RAISE EXCEPTION 'Índices inválidos';END IF;END $$;
