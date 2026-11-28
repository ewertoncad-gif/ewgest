\set ON_ERROR_STOP on
CREATE TABLE public.ew_compras_solicitacoes(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, obra_id uuid, local_empresa_id uuid, agrupada_em uuid);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_locais_empresa(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
CREATE TABLE public.ew_compras_cotacoes(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, solicitacao_id uuid, fornecedor_id uuid);
CREATE TABLE public.ew_fornecedores(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
CREATE TABLE public.ew_compras_pedidos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, solicitacao_id uuid, cotacao_id uuid, fornecedor_id uuid, obra_id uuid, local_empresa_id uuid);
CREATE TABLE public.ew_compras_recebimentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, pedido_id uuid);
BEGIN;
\ir ../database/proposals/20261128_integridade_compras_v462984.sql
COMMIT;
DO $$
DECLARE a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; x uuid:='00000000-0000-0000-0000-000000000011'; y uuid:='00000000-0000-0000-0000-000000000022'; r record; negado boolean; novo uuid;
BEGIN
 INSERT INTO public.ew_compras_solicitacoes(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.obras(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_compras_locais_empresa(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_compras_cotacoes(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_fornecedores(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_compras_pedidos(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_compras_recebimentos(id,empresa_id) VALUES(x,a),(y,b);
 FOR r IN SELECT * FROM (VALUES
 ('ew_compras_solicitacoes','obra_id','ew_fk_solic_obra_empresa'),
 ('ew_compras_solicitacoes','local_empresa_id','ew_fk_solic_local_empresa'),
 ('ew_compras_solicitacoes','agrupada_em','ew_fk_solic_grupo_empresa'),
 ('ew_compras_cotacoes','solicitacao_id','ew_fk_cot_solic_empresa'),
 ('ew_compras_cotacoes','fornecedor_id','ew_fk_cot_forn_empresa'),
 ('ew_compras_pedidos','solicitacao_id','ew_fk_ped_solic_empresa'),
 ('ew_compras_pedidos','cotacao_id','ew_fk_ped_cot_empresa'),
 ('ew_compras_pedidos','fornecedor_id','ew_fk_ped_forn_empresa'),
 ('ew_compras_pedidos','obra_id','ew_fk_ped_obra_empresa'),
 ('ew_compras_pedidos','local_empresa_id','ew_fk_ped_local_empresa'),
 ('ew_compras_recebimentos','pedido_id','ew_fk_receb_ped_empresa')
 ) AS v(tabela,coluna,restricao) LOOP
  novo:=gen_random_uuid();
  EXECUTE format('INSERT INTO public.%I(id,empresa_id,%I) VALUES($1,$2,$3)',r.tabela,r.coluna) USING novo,a,x;
  negado:=false; BEGIN EXECUTE format('UPDATE public.%I SET %I=$1 WHERE id=$2',r.tabela,r.coluna) USING y,novo; EXCEPTION WHEN foreign_key_violation THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Vínculo entre empresas permitido: %',r.restricao; END IF;
  negado:=false; BEGIN EXECUTE format('INSERT INTO public.%I(id,empresa_id,%I) VALUES($1,$2,$3)',r.tabela,r.coluna) USING gen_random_uuid(),a,y; EXCEPTION WHEN foreign_key_violation THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Inserção entre empresas permitida: %',r.restricao; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname=r.restricao AND contype='f' AND convalidated) THEN RAISE EXCEPTION 'Restrição não validada: %',r.restricao; END IF;
 END LOOP;
END $$;
