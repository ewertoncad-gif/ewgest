\set ON_ERROR_STOP on
\ir test-central-auditoria-postgres.sql
ALTER TABLE public.esquadrias ADD COLUMN codigo text DEFAULT 'TESTE';
ALTER TABLE public.ew_estornos_parcelas ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE public.ew_liberacoes_lotes ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE public.romaneios ADD COLUMN numero text DEFAULT '001';
ALTER TABLE public.romaneios_itens ADD COLUMN id uuid DEFAULT gen_random_uuid(), ADD COLUMN codigo text DEFAULT 'ITEM';
ALTER TABLE ew_financeiro_interna.horas_industriais ADD COLUMN operacao_id uuid DEFAULT gen_random_uuid();
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD COLUMN numero bigint DEFAULT 1;
ALTER TABLE ew_financeiro_interna.baixas ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE public.ew_obra_faturamentos_itens ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE ew_financeiro_interna.previsoes_conclusao_obra ADD COLUMN id uuid DEFAULT gen_random_uuid();
\ir ../database/proposals/20261128_auditoria_detalhes_v462980.sql
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; r jsonb; x jsonb; d jsonb; negado boolean;
BEGIN
 r:=public.ew_auditoria_integrada(e);
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
   d:=public.ew_auditoria_detalhar(e,x->>'chave');
   IF jsonb_array_length(d->'itens')<>(x->>'divergencias')::int OR (d->>'limitado')::boolean OR d->>'empresa_id'<>e::text THEN RAISE EXCEPTION 'Detalhe divergente: %',d; END IF;
 END LOOP;
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e2,'esquadrias_obra'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Empresa alheia'; END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e,'baixa_excedente'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Financeiro sem flag'; END IF;
 PERFORM set_config('test.session','expired',false);
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e,'esquadrias_obra'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida'; END IF;
END $$;
RESET ROLE;
INSERT INTO public.esquadrias(id,empresa_id,obra_id) SELECT gen_random_uuid(),'00000000-0000-0000-0000-000000000001',gen_random_uuid() FROM generate_series(1,60);
SET ROLE authenticated;
SET test.session='ok';
SET test.flags='all';
DO $$ DECLARE d jsonb; BEGIN
 d:=public.ew_auditoria_detalhar('00000000-0000-0000-0000-000000000001','esquadrias_obra');
 IF jsonb_array_length(d->'itens')<>50 OR (d->>'limitado')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Limite incorreto'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF has_function_privilege('anon','public.ew_auditoria_detalhar(uuid,text)','EXECUTE') OR has_function_privilege('anon','ew_auditoria_interna.detalhar(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Acesso anônimo indevido'; END IF;
END $$;
