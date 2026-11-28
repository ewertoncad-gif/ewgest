\set ON_ERROR_STOP on
\ir test-auditoria-conciliacao-postgres.sql
\ir ../database/proposals/20261128_auditoria_tratamento_v462989.sql
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; a uuid; op uuid:=gen_random_uuid(); r jsonb; negado boolean;
BEGIN
 r:=public.ew_auditoria_historico(e); a:=(r->'historico'->0->>'operacao_id')::uuid;
 r:=public.ew_auditoria_tratamentos(e,a,'rateio_liberacao');
 IF r->>'setor'<>'financeiro' OR (r->>'pode_registrar')::boolean IS DISTINCT FROM true OR jsonb_array_length(r->'eventos')<>0 THEN RAISE EXCEPTION 'Tratamento inicial inválido'; END IF;
 PERFORM public.ew_auditoria_tratar(e,a,'rateio_liberacao',op,'EM_ANALISE','Conferir liberação');
 PERFORM public.ew_auditoria_tratar(e,a,'rateio_liberacao',op,'EM_ANALISE','Conferir liberação');
 PERFORM public.ew_auditoria_tratar(e,a,'rateio_liberacao',gen_random_uuid(),'CORRECAO_INFORMADA','Correção comunicada');
 r:=public.ew_auditoria_tratamentos(e,a,'rateio_liberacao');
 IF jsonb_array_length(r->'eventos')<>2 OR r->'eventos'->0->>'situacao'<>'CORRECAO_INFORMADA' THEN RAISE EXCEPTION 'Histórico inválido'; END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratar(e,a,'rateio_liberacao',op,'ENCAMINHADA','Outra nota');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Reuso indevido';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratamentos(e2,a,'rateio_liberacao');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Outra empresa';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratamentos(e,a,'previsao_obra');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Regra sem divergência';END IF;
 PERFORM set_config('test.flags','auditoria.consultar,financeiro.consultar,relatorios.financeiros,obras.consultar,liberacoes.consultar',false);
 r:=public.ew_auditoria_tratamentos(e,a,'rateio_liberacao'); IF (r->>'pode_registrar')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'Gestão indevida';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratar(e,a,'rateio_liberacao',gen_random_uuid(),'EM_ANALISE','Sem gestão');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Escrita indevida';END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar,usuarios.gerenciar',false);
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratamentos(e,a,'rateio_liberacao');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Flag setorial ignorada';END IF;
 PERFORM set_config('test.flags','all',false);PERFORM set_config('test.session','expired',false);
 negado:=false;BEGIN PERFORM public.ew_auditoria_tratamentos(e,a,'rateio_liberacao');EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida';END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM ew_auditoria_interna.tratamentos)<>2 OR has_table_privilege('authenticated','ew_auditoria_interna.tratamentos','SELECT') OR has_table_privilege('authenticated','ew_auditoria_interna.tratamentos','INSERT') OR has_function_privilege('anon','public.ew_auditoria_tratar(uuid,uuid,text,uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Acesso direto ou duplicidade';END IF;
END $$;
