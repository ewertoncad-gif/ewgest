\set ON_ERROR_STOP on
\ir test-auditoria-detalhes-postgres.sql
\ir ../database/proposals/20261128_auditoria_historico_v462982.sql
CREATE TABLE public.ew_compras_solicitacoes(id uuid,empresa_id uuid);
CREATE TABLE public.ew_compras_cotacoes(id uuid,empresa_id uuid,solicitacao_id uuid);
CREATE TABLE public.ew_compras_pedidos(id uuid,empresa_id uuid,solicitacao_id uuid,cotacao_id uuid,numero bigint,status text,cancelado_em timestamptz);
CREATE TABLE public.ew_compras_recebimentos(id uuid,empresa_id uuid,pedido_id uuid,galpao text,estornado_em timestamptz);
CREATE TABLE public.ew_insumos_movimentos(id uuid,empresa_id uuid,obra_id uuid,insumo_id uuid,local_estoque text,quantidade_delta numeric);
ALTER TABLE public.esquadrias ADD COLUMN quantidade int DEFAULT 1, ADD COLUMN qtd_liberada int DEFAULT 0, ADD COLUMN qtd_fabricada int DEFAULT 0;
\ir ../database/proposals/20261128_auditoria_compras_v462983.sql
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; s uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); p uuid:=gen_random_uuid();
BEGIN
 INSERT INTO public.ew_compras_solicitacoes VALUES(s,e2);
 INSERT INTO public.ew_compras_cotacoes VALUES(c,e2,s),(gen_random_uuid(),e,s);
 INSERT INTO public.ew_compras_pedidos VALUES(p,e,s,c,1,'CANCELADO',now());
 INSERT INTO public.ew_compras_recebimentos VALUES(gen_random_uuid(),e,p,'A',null),(gen_random_uuid(),e,p,'A',now());
 INSERT INTO public.ew_insumos_movimentos VALUES(gen_random_uuid(),e,gen_random_uuid(),gen_random_uuid(),'A',-1),(gen_random_uuid(),e2,gen_random_uuid(),gen_random_uuid(),'B',-1);
 UPDATE public.esquadrias SET qtd_liberada=2 WHERE id=(SELECT id FROM public.esquadrias WHERE empresa_id=e LIMIT 1);
END $$;
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; r jsonb; x jsonb; d jsonb; n integer:=0; negado boolean;
BEGIN
 r:=public.ew_auditoria_integrada(e);
 IF (r->>'total_previsto')::int<>26 OR jsonb_array_length(r->'verificacoes')<>26 THEN RAISE EXCEPTION 'Cobertura inválida'; END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'verificacoes') LOOP
  IF x->>'chave' IN ('pedido_solicitacao','pedido_cotacao','recebimento_pedido','cotacao_solicitacao','insumo_saldo_negativo','quantidades_limites') THEN
   n:=n+1; d:=public.ew_auditoria_detalhar(e,x->>'chave');
   IF (x->>'divergencias')::int<>1 OR jsonb_array_length(d->'itens')<>1 THEN RAISE EXCEPTION 'Divergência não identificada: %',x; END IF;
  END IF;
 END LOOP;
 IF n<>6 THEN RAISE EXCEPTION 'Regras ausentes'; END IF;
 PERFORM public.ew_auditoria_registrar(e,gen_random_uuid());
 r:=public.ew_auditoria_historico(e);
 IF jsonb_array_length(r->'historico'->0->'verificacoes')<>26 THEN RAISE EXCEPTION 'Histórico não ampliado'; END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 r:=public.ew_auditoria_historico(e);
 IF jsonb_array_length(r->'historico'->0->'verificacoes')<>1 THEN RAISE EXCEPTION 'Histórico sem filtro'; END IF;
 negado:=false; BEGIN PERFORM public.ew_auditoria_detalhar(e,'pedido_solicitacao'); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Compras sem flag'; END IF;
END $$;
RESET ROLE;
