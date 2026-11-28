-- Banco descartável. Grants de escrita existem somente para exercitar os triggers.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA ew_compras_interna;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,arquivada_em timestamptz,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,obra_id uuid NOT NULL,quantidade_delta numeric);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,obra_id uuid NOT NULL,status text NOT NULL,valor_total numeric,cancelado_em timestamptz,cancelado_por uuid,FOREIGN KEY(empresa_id,obra_id) REFERENCES public.obras(empresa_id,id));
\ir ../database/test_support/20261128_proposta_homologacao_guardas_estoque_financeiro.sql
INSERT INTO public.obras VALUES
 ('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001',NULL),
 ('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000001',NULL),
 ('00000000-0000-0000-0000-000000000201','00000000-0000-0000-0000-000000000002',NULL);
INSERT INTO public.ew_obra_faturamentos VALUES
 ('00000000-0000-0000-0000-000000000111','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','emitido',103.50,NULL,NULL),
 ('00000000-0000-0000-0000-000000000112','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000102','emitido',50,NULL,NULL);
UPDATE public.obras SET arquivada_em=now() WHERE id='00000000-0000-0000-0000-000000000102';
GRANT SELECT,INSERT,UPDATE ON public.ew_obra_faturamentos TO authenticated;
GRANT INSERT ON public.ew_estoque_obras_movimentos TO authenticated;
SET LOCAL ROLE authenticated;
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';a uuid:='00000000-0000-0000-0000-000000000101';b uuid:='00000000-0000-0000-0000-000000000102';c uuid:='00000000-0000-0000-0000-000000000201';f uuid:='00000000-0000-0000-0000-000000000111';negado boolean;
BEGIN
 INSERT INTO public.ew_estoque_obras_movimentos(empresa_id,obra_id,quantidade_delta) VALUES(e,a,2);
 negado:=false;BEGIN INSERT INTO public.ew_estoque_obras_movimentos(empresa_id,obra_id,quantidade_delta) VALUES(e,b,2);EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Obra inexistente, arquivada ou de outra empresa%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Movimento em obra arquivada';END IF;
 negado:=false;BEGIN INSERT INTO public.ew_estoque_obras_movimentos(empresa_id,obra_id,quantidade_delta) VALUES(e,c,2);EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Obra inexistente, arquivada ou de outra empresa%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Movimento entre empresas';END IF;
 negado:=false;BEGIN INSERT INTO public.ew_obra_faturamentos VALUES(gen_random_uuid(),e,b,'emitido',100,NULL,NULL);EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Obra excluída ou indisponível%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Faturamento em obra arquivada';END IF;
 negado:=false;BEGIN UPDATE public.ew_obra_faturamentos SET status='cancelado' WHERE id=f;EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'PERMISSAO_NEGADA:%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Cancelamento direto aceito';END IF;
 negado:=false;BEGIN INSERT INTO public.ew_obra_faturamentos VALUES(gen_random_uuid(),e,a,'cancelado',100,now(),gen_random_uuid());EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'PERMISSAO_NEGADA:%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Inserção direta cancelada aceita';END IF;
END;$test$;
RESET ROLE;
-- Simula somente a escrita interna autorizada, não testa a RPC de cancelamento.
UPDATE public.ew_obra_faturamentos SET status='cancelado',cancelado_em=now(),cancelado_por=gen_random_uuid() WHERE id='00000000-0000-0000-0000-000000000112';
SET LOCAL ROLE authenticated;
DO $test$
DECLARE negado boolean:=false;
BEGIN
 BEGIN UPDATE public.ew_obra_faturamentos SET valor_total=1 WHERE id='00000000-0000-0000-0000-000000000112';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Obra excluída ou indisponível%' AND SQLERRM NOT LIKE 'Documento cancelado:%' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Histórico cancelado alterado';END IF;
END;$test$;
RESET ROLE;
DO $$BEGIN
 IF (SELECT count(*) FROM public.ew_estoque_obras_movimentos)<>1 OR (SELECT sum(valor_total) FROM public.ew_obra_faturamentos WHERE status='emitido')<>103.50 OR (SELECT sum(valor_total) FROM public.ew_obra_faturamentos WHERE status='cancelado')<>50 THEN RAISE EXCEPTION 'Conciliação incorreta';END IF;
END$$;
ROLLBACK;
SELECT 'PASS: guardas de estoque e faturamento, isolamento e histórico' resultado;
