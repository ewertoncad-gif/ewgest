\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL OR current_setting('test.session',true) IS DISTINCT FROM 'ok' THEN RAISE EXCEPTION 'Sessão inválida' USING ERRCODE='42501'; END IF; END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND $2=ANY(string_to_array(coalesce(current_setting('test.flags',true),''),',')) $$;
CREATE TABLE public.empresas(id uuid,nome text);
CREATE TABLE public.usuarios_empresas(empresa_id uuid,usuario_id uuid,perfil text);
CREATE TABLE public.usuarios_login(empresa_id uuid,usuario_id uuid,perfil text,ativo boolean,excluido_em timestamptz);
CREATE TABLE public.romaneios_motoristas(id uuid DEFAULT gen_random_uuid(),empresa_id uuid,nome text,UNIQUE(empresa_id,nome));
CREATE TABLE public.romaneios_veiculos(id uuid DEFAULT gen_random_uuid(),empresa_id uuid,placa text,UNIQUE(empresa_id,placa));
CREATE TABLE public.obras(id uuid,empresa_id uuid,nome text,codigo text,arquivada_em timestamptz);
CREATE TABLE public.esquadrias(id uuid,obra_id uuid,qtd_liberada int,qtd_fabricada int);
CREATE TABLE public.liberacoes_corte(id uuid,esquadria_id uuid,cancelado_em timestamptz);
CREATE TABLE public.ew_liberacoes_lotes(obra_id uuid,cancelado_em timestamptz);
CREATE TABLE public.ew_planos_liberados(obra_id uuid,liberacao_id uuid);
CREATE TABLE public.romaneios(obra_id uuid,status text);
CREATE TABLE public.saidas_producao(esquadria_id uuid,cancelado_em timestamptz);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid,obra_id uuid,origem text,estorno_de_id uuid,variacao_id uuid,comprimento_mm int,unidade text,local_estoque text,quantidade_delta numeric);
CREATE TABLE public.ew_insumos_movimentos(empresa_id uuid,obra_id uuid,insumo_id uuid,local_estoque text,quantidade_delta numeric);
CREATE TABLE public.classificacoes_tipologias_auditoria(id uuid,esquadria_referencia_id uuid,obra_id uuid);
CREATE TABLE public.esquadrias_descricoes_revisoes(id uuid,esquadria_referencia_id uuid,obra_id uuid);
CREATE TABLE public.ew_compras_solicitacoes(empresa_id uuid,obra_id uuid,status text);
CREATE TABLE public.ew_compras_pedidos(id uuid,empresa_id uuid,obra_id uuid,status text);
CREATE TABLE public.ew_compras_recebimentos(pedido_id uuid,empresa_id uuid,estornado_em timestamptz);
CREATE TABLE public.ew_obra_despesas(empresa_id uuid,obra_id uuid,status text);
CREATE TABLE public.ew_obra_faturamentos(empresa_id uuid,obra_id uuid,status text);
CREATE FUNCTION public.ew_transferencias_nfe_conciliadas(uuid) RETURNS int LANGUAGE sql AS $$ SELECT 0 $$;
CREATE FUNCTION public.ew_transferencias_internas_conciliadas(uuid) RETURNS int LANGUAGE sql AS $$ SELECT 0 $$;
\ir ../database/proposals/20261128_permissoes_rpcs_v462979.sql
INSERT INTO public.empresas VALUES('00000000-0000-0000-0000-000000000001','GVG ESQUADRIAS'),('00000000-0000-0000-0000-000000000002','Outra');
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000099','gerenciador');
INSERT INTO public.usuarios_login VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000099','gerenciador',true,null);
INSERT INTO public.obras VALUES('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001','Obra A','A',null),('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000002','Obra B','B',null);
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='';
DO $$
DECLARE o uuid:='00000000-0000-0000-0000-000000000011'; b uuid:='00000000-0000-0000-0000-000000000022'; f text; negado boolean; r jsonb; msg1 text; msg2 text;
BEGIN
 negado:=false; BEGIN PERFORM public.cadastrar_transporte_romaneio('motorista','Motorista Teste'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Cadastro sem flag'; END IF;
 negado:=false; BEGIN PERFORM public.ew_inspecionar_reversao_obra(o); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Inspeção sem flag'; END IF;
 PERFORM set_config('test.flags','romaneios.emitir',false);
 r:=public.cadastrar_transporte_romaneio('motorista','Motorista Teste'); IF r->>'valor'<>'MOTORISTA TESTE' OR r->>'id' IS NULL THEN RAISE EXCEPTION 'Cadastro falhou'; END IF;
 r:=public.cadastrar_transporte_romaneio('veiculo','ABC1D23'); IF r->>'id' IS NULL THEN RAISE EXCEPTION 'Cadastro veículo falhou'; END IF;
 FOREACH f IN ARRAY ARRAY['obras.estornar','estoque.estornar','liberacoes.cancelar'] LOOP
  PERFORM set_config('test.flags',f,false);
  r:=public.ew_inspecionar_reversao_obra(o); IF r->>'obra_id'<>o::text OR (r->>'permitido')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Inspeção válida bloqueada: %',f; END IF;
 END LOOP;
 BEGIN PERFORM public.ew_inspecionar_reversao_obra(b); EXCEPTION WHEN insufficient_privilege THEN msg1:=SQLERRM; END;
 BEGIN PERFORM public.ew_inspecionar_reversao_obra(gen_random_uuid()); EXCEPTION WHEN insufficient_privilege THEN msg2:=SQLERRM; END;
 IF msg1 IS NULL OR msg2 IS NULL OR msg1<>msg2 THEN RAISE EXCEPTION 'Enumeração de obras'; END IF;
 PERFORM set_config('test.session','expired',false);
 negado:=false; BEGIN PERFORM public.ew_inspecionar_reversao_obra(o); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida liberada'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.romaneios_motoristas)<>1 OR (SELECT count(*) FROM public.romaneios_veiculos)<>1 THEN RAISE EXCEPTION 'Alterações indevidas'; END IF;
 IF has_function_privilege('anon','public.cadastrar_transporte_romaneio(text,text)','EXECUTE') OR has_function_privilege('anon','public.ew_inspecionar_reversao_obra(uuid)','EXECUTE') THEN RAISE EXCEPTION 'RPC anônimo'; END IF;
END $$;
