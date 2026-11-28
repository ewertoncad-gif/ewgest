\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA ew_financeiro_interna;
CREATE SCHEMA ew_compras_interna;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL OR current_setting('test.session',true) IS DISTINCT FROM 'ok' THEN RAISE EXCEPTION 'Sessão inválida' USING ERRCODE='42501'; END IF; END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND coalesce(current_setting('test.flags',true),'') IN ('all',$2) OR ($1='00000000-0000-0000-0000-000000000001'::uuid AND $2=ANY(string_to_array(current_setting('test.flags',true),','))) $$;
CREATE TABLE public.obras(id uuid,empresa_id uuid);
CREATE TABLE public.esquadrias(id uuid,empresa_id uuid,obra_id uuid);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid,empresa_id uuid,obra_id uuid,local_estoque text,variacao_id uuid,comprimento_mm int,unidade text,quantidade_delta numeric);
CREATE TABLE public.ew_estornos_parcelas(empresa_id uuid,movimento_original_id uuid,movimento_estorno_id uuid);
CREATE TABLE public.ew_liberacoes_lotes(empresa_id uuid,obra_id uuid);
CREATE TABLE public.romaneios(id uuid,empresa_id uuid,obra_id uuid);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,esquadria_id uuid);
CREATE TABLE ew_financeiro_interna.horas_industriais(empresa_id uuid,galpao_id uuid,data_trabalho date,estornado_em timestamptz);
CREATE TABLE ew_financeiro_interna.ferramentas_custodia(empresa_id uuid,item_id uuid,entrega_id uuid,devolucao_id uuid,cancelada boolean);
CREATE TABLE ew_financeiro_interna.ferramentas(empresa_id uuid,id uuid);
CREATE TABLE ew_financeiro_interna.ferramentas_entregas(empresa_id uuid,id uuid,funcionario_id uuid);
CREATE TABLE ew_financeiro_interna.ferramentas_devolucoes(empresa_id uuid,id uuid,entrega_id uuid);
CREATE TABLE ew_financeiro_interna.funcionarios_industriais(empresa_id uuid,id uuid);
CREATE TABLE ew_financeiro_interna.baixas(empresa_id uuid,titulo_id uuid,valor_centavos bigint,estornado_em timestamptz);
CREATE TABLE ew_financeiro_interna.titulos(empresa_id uuid,id uuid,valor_centavos bigint,cancelado_em timestamptz);
CREATE TABLE ew_financeiro_interna.apropriacoes_obra(empresa_id uuid,obra_id uuid,titulo_id uuid,estornado_em timestamptz);
CREATE TABLE ew_financeiro_interna.manutencao_conciliacoes(empresa_id uuid,titulo_id uuid,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_transferencias_integradas(empresa_id uuid,operacao_custo uuid,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,operacao_id uuid,estornado_em timestamptz);
CREATE TABLE public.ew_obra_faturamentos(id uuid,empresa_id uuid,obra_id uuid);
CREATE TABLE public.ew_obra_faturamentos_itens(empresa_id uuid,faturamento_id uuid,esquadria_id uuid);
CREATE TABLE ew_financeiro_interna.previsoes_conclusao_obra(empresa_id uuid,obra_id uuid);
\ir ../database/proposals/20261128_central_auditoria_v462978.sql
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; o uuid:=gen_random_uuid(); o2 uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); r uuid:=gen_random_uuid();
BEGIN
 INSERT INTO public.obras VALUES(o,e),(o2,e2);
 INSERT INTO public.esquadrias VALUES(s,e,o),(gen_random_uuid(),e,o2),(gen_random_uuid(),e2,gen_random_uuid());
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(gen_random_uuid(),e,o,'A',v,6000,'BT',-2),(gen_random_uuid(),e,o,'B',v,6000,'BT',3),(gen_random_uuid(),e2,o2,'C',v,6000,'BT',-7);
 INSERT INTO public.romaneios VALUES(r,e,o);
 INSERT INTO public.romaneios_itens VALUES(r,s);
 INSERT INTO ew_financeiro_interna.titulos VALUES(e,t,100,null);
 INSERT INTO ew_financeiro_interna.baixas VALUES(e,t,120,null),(e,gen_random_uuid(),50,now()),(e2,gen_random_uuid(),90,null);
 INSERT INTO ew_financeiro_interna.horas_industriais VALUES(e,v,current_date,null),(e,v,current_date,null),(e,v,current_date,now());
END $$;
DO $$ BEGIN
 IF has_function_privilege('anon','public.ew_auditoria_integrada(uuid)','EXECUTE') OR has_function_privilege('anon','ew_auditoria_interna.conferir(uuid)','EXECUTE') OR has_table_privilege('authenticated','ew_financeiro_interna.baixas','SELECT') THEN RAISE EXCEPTION 'Acesso direto indevido'; END IF;
END $$;
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; r jsonb; x jsonb; n int; negado boolean;
BEGIN
 r:=public.ew_auditoria_integrada(e);
 IF jsonb_array_length(r->'verificacoes')<>20 OR (r->>'total_previsto')::int<>20 OR r->>'empresa_id'<>e::text THEN RAISE EXCEPTION 'Cobertura inválida: %',r; END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
  IF x->>'chave' IN ('esquadrias_obra','saldo_negativo','horas_duplicadas','baixa_excedente') THEN
    IF (x->>'divergencias')::int<>1 THEN RAISE EXCEPTION 'Não detectou divergência: %',x; END IF;
  ELSIF (x->>'divergencias')::int<>0 THEN RAISE EXCEPTION 'Falso positivo: %',x; END IF;
  IF x->>'chave'='esquadrias_obra' AND (x->>'registros')::int<>2 THEN RAISE EXCEPTION 'Empresa alheia contabilizada'; END IF;
  IF x->>'chave'='previsao_obra' AND (x->>'registros')::int<>0 THEN RAISE EXCEPTION 'Cobertura vazia incorreta'; END IF;
 END LOOP;
 negado:=false;BEGIN PERFORM public.ew_auditoria_integrada(e2);EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Outra empresa liberada';END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 r:=public.ew_auditoria_integrada(e);
 IF jsonb_array_length(r->'verificacoes')<>1 OR r->'verificacoes'->0->>'chave'<>'esquadrias_obra' THEN RAISE EXCEPTION 'Flag setorial ignorada: %',r; END IF;
 PERFORM set_config('test.flags','obras.consultar',false);
 negado:=false;BEGIN PERFORM public.ew_auditoria_integrada(e);EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Auditoria sem flag liberada';END IF;
 PERFORM set_config('test.flags','all',false);PERFORM set_config('test.session','expired',false);
 negado:=false;BEGIN PERFORM public.ew_auditoria_integrada(e);EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Sessão substituída liberada';END IF;
END $$;
RESET ROLE;
