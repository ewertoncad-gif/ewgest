-- Banco descartável exclusivo dos testes. Não executar em produção.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_permissao(text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF current_setting('test.perm',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sem permissão'; END IF; END $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida'; END IF; END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql AS $$ SELECT $1='00000000-0000-0000-0000-000000000002'::uuid AND current_setting('test.perm',true)='yes' $$;
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid,arquivada_em timestamptz);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,codigo text,quantidade integer,largura_mm numeric,altura_mm numeric);
CREATE TABLE public.ew_obra_orcamento(empresa_id uuid,obra_id uuid,fabricacao numeric,instalacao numeric);
CREATE TABLE public.ew_precificacao_revisoes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,estado text,versao int,fabricacao_distribuida_centavos bigint,instalacao_distribuida_centavos bigint);
CREATE TABLE public.ew_precificacao_revisoes_itens(revisao_id uuid,empresa_id uuid,obra_id uuid,esquadria_id uuid,quantidade integer,largura_mm numeric,altura_mm numeric,area_m2 numeric(20,6),fabricacao_centavos bigint,instalacao_centavos bigint);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,categoria text,data_faturamento date,numero_documento text,observacoes text,valor_total numeric(14,2) CHECK(valor_total>0),criado_por uuid,operacao_id uuid,status text DEFAULT 'emitido',cancelado_por uuid,cancelado_em timestamptz,UNIQUE(empresa_id,operacao_id));
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,empresa_id uuid,esquadria_id uuid,quantidade numeric(14,6) CHECK(quantidade>0),valor_unitario numeric(14,4) CHECK(valor_unitario>0),valor_total numeric(14,2) CHECK(valor_total>0),area_m2 numeric(18,6),preco_m2 numeric(16,4));
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,cancelado_em timestamptz);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,esquadria_id uuid,natureza text,tipo_saida text,quantidade numeric,composicao_revisao_id uuid,equivalente_expedido numeric);
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid,folhas_por_unidade int);
CREATE TABLE public.saidas_producao(id uuid PRIMARY KEY,esquadria_id uuid,tipo text,quantidade integer,composicao_revisao_id uuid,componente_id text,equivalente_expedido numeric,cancelado_em timestamptz,cancelado_por uuid);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,operacao_id uuid,observacao text,usuario_id uuid,local_estoque text,estorno_de_id uuid);
CREATE TABLE public.ew_romaneios_materiais_saidas(id uuid PRIMARY KEY,romaneio_id uuid,movimento_id uuid,estorno_movimento_id uuid);
ALTER TABLE public.romaneios ADD COLUMN numero text, ADD COLUMN cancelado_por uuid, ADD COLUMN motivo_cancelamento text;
ALTER TABLE public.romaneios_itens ADD COLUMN saida_producao_id uuid, ADD COLUMN componente_id text;
\ir ../database/proposals/20261128_faturamento_flexivel_v462937.sql
\ir ../database/test_support/20261128_proposta_guard_romaneio_lastro_alternativo.sql
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
-- Duas obras independentes, cada uma com uma esquadria de 1,38 m² e dois romaneios de duas folhas.
DO $$
DECLARE n int; e uuid:='00000000-0000-0000-0000-000000000002';o uuid;a uuid;r uuid;s uuid;i int;
BEGIN
 FOR n IN 1..2 LOOP
  o:=('00000000-0000-0000-0000-00000000001'||n)::uuid;
  a:=('00000000-0000-0000-0000-00000000002'||n)::uuid;
  INSERT INTO public.obras(id,empresa_id) VALUES(o,e);
  INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1,1200,1150);
  INSERT INTO public.ew_obra_orcamento VALUES(e,o,138,138);
  INSERT INTO public.esquadrias_saida_config VALUES(a,2);
  FOR i IN 1..2 LOOP
   r:=('00000000-0000-0000-0000-0000000003'||n||i)::uuid;
   s:=gen_random_uuid();
   INSERT INTO public.romaneios(id,empresa_id,obra_id,status,numero) VALUES(r,e,o,'emitido','RM00'||i);
   INSERT INTO public.saidas_producao(id,esquadria_id,tipo,quantidade) VALUES(s,a,'folha',2);
   INSERT INTO public.romaneios_itens(romaneio_id,esquadria_id,natureza,tipo_saida,quantidade,saida_producao_id) VALUES(r,a,'esquadria','folha',2,s);
  END LOOP;
 END LOOP;
END $$;
CREATE FUNCTION public.test_fatura_corrida(n int) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.ew_registrar_faturamento_financeiro('00000000-0000-0000-0000-000000000002',
 ('00000000-0000-0000-0000-00000000001'||n)::uuid,'fabricacao','2026-11-28','CORRIDA','',
 jsonb_build_array(jsonb_build_object('esquadria_id','00000000-0000-0000-0000-00000000002'||n,'quantidade',0.75,'valor_unitario',138,'area_m2',1.035,'preco_m2',100)),gen_random_uuid(),false)
$$;
