\set ON_ERROR_STOP on
CREATE SCHEMA ew_financeiro_interna;
CREATE TABLE ew_financeiro_interna.apropriacoes_obra(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, obra_id uuid, titulo_id uuid);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, UNIQUE(empresa_id,id));
CREATE TABLE ew_financeiro_interna.titulos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, UNIQUE(empresa_id,id));
CREATE TABLE ew_financeiro_interna.manutencao_conciliacoes(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, titulo_id uuid);
CREATE TABLE ew_financeiro_interna.previsoes_conclusao_obra(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, obra_id uuid);
CREATE TABLE public.ew_obra_faturamentos_itens(id uuid PRIMARY KEY,empresa_id uuid NOT NULL, esquadria_id uuid);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
BEGIN;
\ir ../database/proposals/20261128_integridade_financeira_v462986.sql
COMMIT;
DO $$
DECLARE a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; x uuid:='00000000-0000-0000-0000-000000000011'; y uuid:='00000000-0000-0000-0000-000000000022'; r record; negado boolean; novo uuid;
BEGIN
 INSERT INTO ew_financeiro_interna.apropriacoes_obra(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.obras(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO ew_financeiro_interna.titulos(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO ew_financeiro_interna.manutencao_conciliacoes(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO ew_financeiro_interna.previsoes_conclusao_obra(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.ew_obra_faturamentos_itens(id,empresa_id) VALUES(x,a),(y,b);
 INSERT INTO public.esquadrias(id,empresa_id) VALUES(x,a),(y,b);
 FOR r IN SELECT * FROM (VALUES
 ('ew_financeiro_interna','apropriacoes_obra','obra_id','ew_fk_aprop_obra_empresa'),
 ('ew_financeiro_interna','apropriacoes_obra','titulo_id','ew_fk_aprop_titulo_empresa'),
 ('ew_financeiro_interna','manutencao_conciliacoes','titulo_id','ew_fk_manut_titulo_empresa'),
 ('ew_financeiro_interna','previsoes_conclusao_obra','obra_id','ew_fk_previsao_obra_empresa'),
 ('public','ew_obra_faturamentos_itens','esquadria_id','ew_fk_fatura_esq_empresa')
 ) AS v(esquema,tabela,coluna,restricao) LOOP
  novo:=gen_random_uuid();
  EXECUTE format('INSERT INTO %I.%I(id,empresa_id,%I) VALUES($1,$2,$3)',r.esquema,r.tabela,r.coluna) USING novo,a,x;
  negado:=false; BEGIN EXECUTE format('UPDATE %I.%I SET %I=$1 WHERE id=$2',r.esquema,r.tabela,r.coluna) USING y,novo; EXCEPTION WHEN foreign_key_violation THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Vínculo entre empresas permitido: %',r.restricao; END IF;
  negado:=false; BEGIN EXECUTE format('INSERT INTO %I.%I(id,empresa_id,%I) VALUES($1,$2,$3)',r.esquema,r.tabela,r.coluna) USING gen_random_uuid(),a,y; EXCEPTION WHEN foreign_key_violation THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Inserção entre empresas permitida: %',r.restricao; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname=r.restricao AND contype='f' AND convalidated) THEN RAISE EXCEPTION 'Restrição não validada: %',r.restricao; END IF;
 END LOOP;
END $$;
