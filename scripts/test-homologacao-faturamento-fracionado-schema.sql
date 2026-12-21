-- Fixture mínima de PostgreSQL descartável. Não usar em Supabase.
\set ON_ERROR_STOP on
BEGIN;
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,obra_id uuid NOT NULL,categoria text NOT NULL,status text NOT NULL DEFAULT 'emitido',valor_total numeric(14,2) NOT NULL CHECK(valor_total>0),criado_em timestamptz NOT NULL DEFAULT now(),FOREIGN KEY(empresa_id,obra_id) REFERENCES public.obras(empresa_id,id));
CREATE TABLE public.ew_obra_faturamentos_itens(id uuid PRIMARY KEY,faturamento_id uuid NOT NULL REFERENCES public.ew_obra_faturamentos(id),empresa_id uuid NOT NULL,esquadria_id uuid NOT NULL REFERENCES public.esquadrias(id),quantidade integer NOT NULL CHECK(quantidade>0),valor_unitario numeric(14,4) NOT NULL CHECK(valor_unitario>0),valor_total numeric(14,2) NOT NULL CHECK(valor_total>0),area_m2 numeric(18,6),preco_m2 numeric(16,4));
ALTER TABLE public.ew_obra_faturamentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_obra_faturamentos_itens ENABLE ROW LEVEL SECURITY;
\ir ../database/test_support/20261128_proposta_homologacao_faturamento_fracionado.sql
DO $test$
DECLARE e uuid:=gen_random_uuid(); e2 uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); f uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); n numeric; rejected boolean;
BEGIN
 INSERT INTO public.obras VALUES(o,e);
 INSERT INTO public.esquadrias VALUES(a,e),(b,e2);
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,valor_total,data_faturamento,numero_documento,criado_por,operacao_id) VALUES(f,e,o,'fabricacao',103.50,current_date,'001',u,op);
 INSERT INTO public.ew_obra_faturamentos_itens VALUES(gen_random_uuid(),f,e,a,0.750000,138,103.50,1.035000,100);
 SELECT quantidade INTO n FROM public.ew_obra_faturamentos_itens WHERE faturamento_id=f;
 IF n IS DISTINCT FROM 0.750000 OR (SELECT sum(valor_total) FROM public.ew_obra_faturamentos_itens WHERE faturamento_id=f) IS DISTINCT FROM 103.50 THEN RAISE EXCEPTION 'Perda de precisão';END IF;
 rejected:=false;
 BEGIN INSERT INTO public.ew_obra_faturamentos_itens VALUES(gen_random_uuid(),f,e,b,0.25,138,34.50,0.345,100); EXCEPTION WHEN foreign_key_violation THEN rejected:=true;END;
 IF NOT rejected THEN RAISE EXCEPTION 'Esquadria de outra empresa aceita';END IF;
 rejected:=false;
 BEGIN INSERT INTO public.ew_obra_faturamentos_itens VALUES(gen_random_uuid(),f,e2,b,0.25,138,34.50,0.345,100); EXCEPTION WHEN foreign_key_violation THEN rejected:=true;END;
 IF NOT rejected THEN RAISE EXCEPTION 'Vínculo de fatura de outra empresa aceito';END IF;
 rejected:=false;
 BEGIN INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,valor_total,data_faturamento,numero_documento,criado_por,operacao_id) VALUES(gen_random_uuid(),e,o,'fabricacao',103.50,current_date,' 001 ',u,gen_random_uuid()); EXCEPTION WHEN unique_violation THEN rejected:=true;END;
 IF NOT rejected THEN RAISE EXCEPTION 'Documento duplicado aceito';END IF;
 rejected:=false;
 BEGIN INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,valor_total,data_faturamento,numero_documento,criado_por,operacao_id) VALUES(gen_random_uuid(),e,o,'fabricacao',103.50,current_date,'002',u,op); EXCEPTION WHEN unique_violation THEN rejected:=true;END;
 IF NOT rejected THEN RAISE EXCEPTION 'Operação duplicada aceita';END IF;
 -- Apenas estado sintético de cancelamento para testar a restrição do documento;
 -- não é execução da RPC nem estorno operacional.
 UPDATE public.ew_obra_faturamentos SET status='cancelado',cancelado_por=u,cancelado_em=now() WHERE id=f;
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,valor_total,data_faturamento,numero_documento,criado_por,operacao_id) VALUES(gen_random_uuid(),e,o,'fabricacao',69,current_date,'001',u,gen_random_uuid());
 IF (SELECT count(*) FROM public.ew_obra_faturamentos WHERE status='cancelado')<>1 THEN RAISE EXCEPTION 'Histórico perdido';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: precisão, vínculos entre empresas, duplicidade e histórico estrutural' AS resultado;
