\set ON_ERROR_STOP on
-- EXCLUSIVO CI: fontes físicas e autorização simuladas; funções de custo capturadas do catálogo 46.29.92 e demais funções das migrações versionadas.
-- Banco descartável exclusivo dos testes. Não executar em produção.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_permissao(text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF current_setting('test.perm',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sem permissão'; END IF; END $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida'; END IF; END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND current_setting('test.perm',true)='yes' $$;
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
CREATE SCHEMA ew_compras_interna;
CREATE SCHEMA ew_financeiro_interna;
ALTER TABLE public.obras ADD COLUMN nome text, ADD COLUMN codigo text;
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN criado_em timestamptz DEFAULT clock_timestamp();
ALTER TABLE public.romaneios ADD COLUMN data_saida date,ADD COLUMN criado_em timestamptz;
ALTER TABLE public.romaneios_itens ADD COLUMN fabrica text,ADD COLUMN area_m2 numeric;
CREATE TABLE public.liberacoes_corte(id uuid PRIMARY KEY,esquadria_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_liberacoes_lotes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,origem text,quantidade_delta numeric,liberacao_id uuid,lote_id uuid,local_estoque text,estorno_de_id uuid,criado_em timestamptz);
CREATE TABLE public.ew_estornos_parcelas(empresa_id uuid,movimento_original_id uuid,movimento_estorno_id uuid,quantidade numeric);
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,quantidade numeric,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,lote_id uuid,operacao_id uuid,quantidade numeric,destino_tipo text,destino_id uuid,destino_galpao text,custo_centavos bigint,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text,cancelado_em timestamptz);
CREATE TABLE ew_financeiro_interna.titulos(empresa_id uuid,tipo text,origem_tipo text,cancelado_em timestamptz,competencia date,categoria text,centro_custo text,valor_centavos bigint);
CREATE TABLE public.ew_compras_locais_empresa(empresa_id uuid,id uuid,excluido_em timestamptz,ativo boolean);
CREATE TABLE public.ew_fornecedores(id uuid PRIMARY KEY,empresa_id uuid,nome text,ativo boolean);
CREATE TABLE public.ew_acessorios(id uuid PRIMARY KEY,empresa_id uuid,unidade_item text,codigo text,descricao text);
CREATE TABLE public.ew_perfis(id uuid PRIMARY KEY,empresa_id uuid,codigo text,descricao text,peso_kg_m numeric);
CREATE TABLE public.ew_materiais_variacoes(id uuid PRIMARY KEY,empresa_id uuid,ativo boolean,tipo text,acessorio_id uuid,perfil_id uuid,cor text,acabamento text);
CREATE TABLE public.ew_locais_fisicos(empresa_id uuid,nome text,ativo boolean,id uuid DEFAULT gen_random_uuid(),UNIQUE(empresa_id,id));
CREATE TABLE public.ew_estoques_locais(empresa_id uuid,obra_id uuid,criado_por uuid,excluido_em timestamptz,UNIQUE(empresa_id,obra_id));
ALTER TABLE public.ew_estoque_obras_movimentos ALTER COLUMN id SET DEFAULT gen_random_uuid(), ALTER COLUMN criado_em SET DEFAULT clock_timestamp(), ADD COLUMN variacao_id uuid,ADD COLUMN comprimento_mm integer,ADD COLUMN unidade text,ADD COLUMN operacao_id uuid,ADD COLUMN observacao text,ADD COLUMN usuario_id uuid;
CREATE TABLE public.ew_compras_solicitacoes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,obra_id uuid,local_empresa_id uuid,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,observacoes text,criado_por uuid,status text NOT NULL DEFAULT 'ABERTA',agrupada_em uuid,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_cotacoes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,solicitacao_id uuid NOT NULL,fornecedor_id uuid NOT NULL,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,total_centavos bigint NOT NULL,criado_por uuid,status text NOT NULL DEFAULT 'ABERTA',UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_pedidos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,solicitacao_id uuid,cotacao_id uuid,fornecedor_id uuid,obra_id uuid,local_empresa_id uuid,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,total_centavos bigint NOT NULL,criado_por uuid,numero bigint GENERATED ALWAYS AS IDENTITY,status text NOT NULL DEFAULT 'ABERTO',UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_recebimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,pedido_id uuid NOT NULL,galpao text,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,criado_por uuid,estornado_em timestamptz,estornado_por uuid,estorno_motivo text,estorno_operacao_id uuid UNIQUE,estorno_detalhes jsonb,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_estoque_empresa(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,local_empresa_id uuid,recebimento_id uuid,chave text,variacao_id uuid,galpao text,unidade text,comprimento_mm integer,quantidade_delta numeric,origem text DEFAULT 'RECEBIMENTO_PEDIDO',estorno_de_id uuid,criado_em timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ew_compras_recebimentos_movimentos(empresa_id uuid,recebimento_id uuid,chave text,movimento_obra_id uuid,movimento_empresa_id uuid,PRIMARY KEY(empresa_id,recebimento_id,chave));
CREATE TABLE public.ew_nfe_recebimentos(empresa_id uuid,obra_id uuid,despesa_item_id uuid,estornado_em timestamptz,variacao_id uuid,comprimento_mm integer,unidade text);
CREATE TABLE public.ew_obra_despesas_itens(id uuid,despesa_id uuid);
CREATE TABLE public.ew_obra_despesas(id uuid,fornecedor text,status text);
CREATE OR REPLACE FUNCTION public.ew_compras_criar_cotacao(p_solicitacao_id uuid, p_fornecedor_id uuid, p_precos jsonb, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_s public.ew_compras_solicitacoes%rowtype;v_prev public.ew_compras_cotacoes%rowtype;
 v_i jsonb;v_price jsonb;v_old_prices jsonb;v_new_prices jsonb;
 v_id uuid;v_value bigint;v_total bigint:=0;v_items jsonb:='[]'::jsonb;
begin
 perform public.ew_exigir_sessao_atual();
 if p_operacao_id is null then raise exception 'Operação inválida.';end if;
 select * into v_s from public.ew_compras_solicitacoes where id=p_solicitacao_id;
 if not found then raise exception 'Solicitação não encontrada.';end if;
 if not (public.ew_pode(v_s.empresa_id,'compras.cotar') AND public.ew_pode(v_s.empresa_id,'compras.consultar_valores')) then raise exception 'Sem permissão para cotar.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   'COMPRAS_COTACAO|'||p_operacao_id::text,38640));
 select * into v_prev from public.ew_compras_cotacoes where operacao_id=p_operacao_id;
 if found then
  select jsonb_agg(jsonb_build_object('chave',x.value->>'chave',
    'preco_unitario_centavos',(x.value->>'preco_unitario_centavos')::bigint)
    order by x.value->>'chave') into v_old_prices
  from jsonb_array_elements(v_prev.itens) x;
  select jsonb_agg(jsonb_build_object('chave',x.value->>'chave',
    'preco_unitario_centavos',(x.value->>'preco_unitario_centavos')::bigint)
    order by x.value->>'chave') into v_new_prices
  from jsonb_array_elements(p_precos) x;
  if v_prev.empresa_id<>v_s.empresa_id OR v_prev.solicitacao_id<>v_s.id
    OR v_prev.fornecedor_id<>p_fornecedor_id OR v_old_prices IS DISTINCT FROM v_new_prices
  then raise exception 'Identificador de cotação usado anteriormente para outros dados.';end if;
  return jsonb_build_object('id',v_prev.id,'total_centavos',v_prev.total_centavos,'repetida',true);
 end if;
 if v_s.status<>'ABERTA' then raise exception 'Solicitação indisponível.';end if;
 if not exists(select 1 from public.ew_fornecedores
 where id=p_fornecedor_id and empresa_id=v_s.empresa_id and ativo) then raise exception 'Fornecedor inválido.';end if;
 if jsonb_typeof(p_precos) is distinct from 'array' or jsonb_array_length(p_precos)<>jsonb_array_length(v_s.itens)
 then raise exception 'Cotação deve ter preço para cada item.';end if;
 for v_i in select value from jsonb_array_elements(v_s.itens) loop
  select value into v_price from jsonb_array_elements(p_precos) where value->>'chave'=v_i->>'chave';
  if not found then raise exception 'Falta preço de item da solicitação.';end if;
  v_value:=(v_price->>'preco_unitario_centavos')::bigint;
  if v_value is null or v_value<0 or v_value>100000000000 then raise exception 'Preço inválido.';end if;
  v_total:=v_total+round((v_i->>'quantidade')::numeric*v_value)::bigint;
  v_items:=v_items||jsonb_build_array(v_i||jsonb_build_object('preco_unitario_centavos',v_value));
 end loop;
 insert into public.ew_compras_cotacoes(empresa_id,solicitacao_id,fornecedor_id,operacao_id,itens,total_centavos,criado_por)
 values(v_s.empresa_id,v_s.id,p_fornecedor_id,p_operacao_id,v_items,v_total,auth.uid()) returning id into v_id;
 return jsonb_build_object('id',v_id,'total_centavos',v_total);
end;$function$;
CREATE OR REPLACE FUNCTION public.ew_compras_criar_pedido(p_cotacao_id uuid, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_q public.ew_compras_cotacoes%rowtype;v_s public.ew_compras_solicitacoes%rowtype;
 v_prev public.ew_compras_pedidos%rowtype;v_id uuid;v_numero bigint;
begin
 perform public.ew_exigir_sessao_atual();
 if p_operacao_id is null then raise exception 'Operação inválida.';end if;
 select * into v_q from public.ew_compras_cotacoes where id=p_cotacao_id;
 if not found then raise exception 'Cotação não encontrada.';end if;
 select * into v_s from public.ew_compras_solicitacoes where id=v_q.solicitacao_id for update;
 if not found then raise exception 'Solicitação da cotação não encontrada.';end if;
 if not(public.ew_pode(v_s.empresa_id,'compras.pedir') AND public.ew_pode(v_s.empresa_id,'compras.aprovar_pedido') AND public.ew_pode(v_s.empresa_id,'compras.consultar_valores')) then raise exception 'Sem permissão para aprovar pedidos.';end if;
 select * into v_q from public.ew_compras_cotacoes where id=p_cotacao_id and solicitacao_id=v_s.id for update;
 if not found or v_q.status<>'ABERTA' then raise exception 'Cotação cancelada ou indisponível.';end if;
 if not exists(select 1 from public.ew_fornecedores f where f.id=v_q.fornecedor_id and f.empresa_id=v_s.empresa_id and f.ativo) then raise exception 'Fornecedor inativo.';end if;
 select * into v_prev from public.ew_compras_pedidos where operacao_id=p_operacao_id;
 if found then
  if v_prev.empresa_id<>v_s.empresa_id OR v_prev.cotacao_id<>v_q.id
  then raise exception 'Identificador de pedido usado anteriormente para outra cotação.';end if;
  return jsonb_build_object('id',v_prev.id,'numero',v_prev.numero,'repetida',true);
 end if;
 if v_s.status<>'ABERTA' then raise exception 'Solicitação já convertida ou cancelada.';end if;
 insert into public.ew_compras_pedidos(empresa_id,solicitacao_id,cotacao_id,fornecedor_id,
  obra_id,local_empresa_id,operacao_id,itens,total_centavos,criado_por)
 values(v_q.empresa_id,v_s.id,v_q.id,v_q.fornecedor_id,v_s.obra_id,v_s.local_empresa_id,
  p_operacao_id,v_q.itens,v_q.total_centavos,auth.uid()) returning id,numero into v_id,v_numero;
 update public.ew_compras_solicitacoes set status='PEDIDO_GERADO' where id=v_s.id;
 return jsonb_build_object('id',v_id,'numero',v_numero,'repetida',false);
end;$function$;
CREATE OR REPLACE FUNCTION public.ew_compras_criar_solicitacao(p_empresa_id uuid, p_obra_id uuid, p_local_empresa_id uuid, p_itens jsonb, p_observacoes text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_item jsonb;v_id uuid;v_prev public.ew_compras_solicitacoes%rowtype;v_var public.ew_materiais_variacoes%rowtype;
 v_q numeric;v_unit text;v_length integer;v_key text;v_seen text[]:=array[]::text[];v_clean jsonb:='[]'::jsonb;
begin
 perform public.ew_exigir_sessao_atual();
 if not public.ew_pode(p_empresa_id,'compras.solicitar') then raise exception 'Sem permissão para solicitar.';end if;
 if p_operacao_id is null then raise exception 'Identificador da operação obrigatório.';end if;
 -- Isolar a tentativa idempotente por operação e por empresa.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   'COMPRAS_SOLIC|'||p_operacao_id::text,38640));
 select * into v_prev from public.ew_compras_solicitacoes where operacao_id=p_operacao_id;
 if found then
  if v_prev.empresa_id<>p_empresa_id OR
     v_prev.obra_id IS DISTINCT FROM p_obra_id OR
     v_prev.local_empresa_id IS DISTINCT FROM p_local_empresa_id OR
     v_prev.itens IS DISTINCT FROM p_itens OR
     v_prev.observacoes IS DISTINCT FROM left(coalesce(p_observacoes,''),600)
  then raise exception 'Identificador de solicitação usado anteriormente para outros dados.';end if;
  return jsonb_build_object('id',v_prev.id,'repetida',true);
 end if;
 if (p_obra_id is null)=(p_local_empresa_id is null) then raise exception 'Escolha obra ou local da empresa.';end if;
 if p_obra_id is not null and not exists(
  select 1 from public.obras where id=p_obra_id and empresa_id=p_empresa_id and arquivada_em is null)
 then raise exception 'Obra inexistente ou arquivada.';end if;
 if p_local_empresa_id is not null and not exists(
  select 1 from public.ew_compras_locais_empresa where id=p_local_empresa_id and empresa_id=p_empresa_id and ativo)
 then raise exception 'Local de estoque inválido.';end if;
 if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens)<1 or jsonb_array_length(p_itens)>200
 then raise exception 'Informe de 1 a 200 itens.';end if;
 for v_item in select value from jsonb_array_elements(p_itens) loop
  v_key:=btrim(v_item->>'chave');
  if length(v_key)<1 or length(v_key)>30 or v_key=any(v_seen)
  then raise exception 'Identificador de linha repetido ou inválido.';end if;
  v_seen:=array_append(v_seen,v_key);
  select * into v_var from public.ew_materiais_variacoes
  where id=(v_item->>'variacao_id')::uuid and empresa_id=p_empresa_id and ativo;
  if not found then raise exception 'Material fora do catálogo da empresa.';end if;
  v_q:=(v_item->>'quantidade')::numeric;v_unit:=upper(btrim(v_item->>'unidade'));
  v_length:=nullif(v_item->>'comprimento_mm','')::integer;
  if v_q is null or v_q<=0 or v_q>1000000 or
    v_unit not in ('BARRA','PC','PR','CJ','UN','MT','KG') or
    (v_var.tipo='perfil' and (v_unit<>'BARRA' or v_length not between 100 and 20000)) or
    (v_var.tipo<>'perfil' and (v_unit='BARRA' or v_length is not null)) or
    (v_var.tipo='acessorio' and v_unit<>coalesce((select upper(btrim(a.unidade_item))
      from public.ew_acessorios a where a.id=v_var.acessorio_id and a.empresa_id=p_empresa_id),'')) or
    (v_unit in ('BARRA','MT','PC','PR','CJ','UN') and v_q<>trunc(v_q)) or v_q<>round(v_q,3)
  then raise exception 'Quantidade, unidade ou barra inválida.';end if;
  v_clean:=v_clean||jsonb_build_array(jsonb_build_object('chave',v_key,
   'variacao_id',v_var.id,'quantidade',v_q,'unidade',v_unit,'comprimento_mm',v_length));
 end loop;
 insert into public.ew_compras_solicitacoes
  (empresa_id,obra_id,local_empresa_id,operacao_id,itens,observacoes,criado_por)
 values(p_empresa_id,p_obra_id,p_local_empresa_id,p_operacao_id,v_clean,left(coalesce(p_observacoes,''),600),auth.uid())
 returning id into v_id;
 return jsonb_build_object('id',v_id,'repetida',false);
end;$function$;
CREATE OR REPLACE FUNCTION public.ew_compras_estornar_recebimento(p_recebimento_id uuid, p_motivo text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();
 v_rec public.ew_compras_recebimentos%rowtype;
 v_ped public.ew_compras_pedidos%rowtype;
 v_vinc record;
 v_mov_obra public.ew_estoque_obras_movimentos%rowtype;
 v_mov_emp public.ew_compras_estoque_empresa%rowtype;
 v_original_id uuid;
 v_q numeric;v_saldo numeric;
 v_n integer:=0;v_motivo text:=btrim(coalesce(p_motivo,''));
 v_detalhes jsonb:='[]'::jsonb;v_ja numeric;v_item jsonb;
 v_nenhum boolean:=true;v_completo boolean:=true;v_estado text;
 v_op_uuid uuid;
begin
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_recebimento_id is null or p_operacao_id is null then
  raise exception 'Sessão, recebimento ou operação inválida.';
 end if;
 if char_length(v_motivo) not between 5 and 400 then
  raise exception 'Informe motivo entre 5 e 400 caracteres.';
 end if;
 -- Leitura preliminar sem lock apenas para descobrir o pedido.
 -- Todas as operações que mexem no pedido/nota/recebimento obtêm locks na
 -- ordem PEDIDO → RECEBIMENTO, evitando inversão com a conciliação fiscal.
 select * into v_rec from public.ew_compras_recebimentos r
 where r.id=p_recebimento_id;
 if not found then raise exception 'Recebimento não encontrado.';end if;
 if not (public.ew_pode(v_rec.empresa_id,'estoque.estornar')
         and public.ew_pode(v_rec.empresa_id,'compras.receber')) then
  raise exception 'Sem permissão para estornar pedido recebido.';
 end if;
 select * into v_ped from public.ew_compras_pedidos
 where id=v_rec.pedido_id for update;
 if not found or v_ped.empresa_id<>v_rec.empresa_id or v_ped.status='CANCELADO'
 then raise exception 'Pedido do recebimento está indisponível.';end if;
 -- Releitura obrigatória COM lock: a consulta preliminar pode estar obsoleta
 -- caso outro estorno/recebimento tenha confirmado sua transação.
 select * into v_rec from public.ew_compras_recebimentos r
 where r.id=p_recebimento_id for update;
 if not found or v_rec.pedido_id<>v_ped.id or v_rec.empresa_id<>v_ped.empresa_id
 then raise exception 'Vínculo do recebimento com o pedido mudou.';end if;
 if v_rec.estornado_em is not null then
  if v_rec.estorno_operacao_id=p_operacao_id then
   return jsonb_build_object('id',v_rec.id,'repetida',true,'ja_estornado',true);
  end if;
  raise exception 'Recebimento já estornado anteriormente.';
 end if;
 if exists(select 1 from public.ew_compras_recebimentos r
   where r.estorno_operacao_id=p_operacao_id and r.id<>v_rec.id)
 then raise exception 'Identificador de estorno já utilizado.';end if;

 select count(*) into v_n from public.ew_compras_recebimentos_movimentos
 where recebimento_id=v_rec.id and empresa_id=v_rec.empresa_id;
 if v_n<>jsonb_array_length(v_rec.itens)
 then raise exception 'Vínculo físico incompleto. Nada foi estornado.';end if;
 v_n:=0;

 -- Ordem determinística para evitar inversões na aquisição de locks.
 for v_vinc in select * from public.ew_compras_recebimentos_movimentos
   where recebimento_id=v_rec.id and empresa_id=v_rec.empresa_id
   order by (select item->>'variacao_id' from jsonb_array_elements(v_ped.itens) item
      where item->>'chave'=ew_compras_recebimentos_movimentos.chave),
    (select coalesce(item->>'comprimento_mm','-') from jsonb_array_elements(v_ped.itens) item
      where item->>'chave'=ew_compras_recebimentos_movimentos.chave),
    (select item->>'unidade' from jsonb_array_elements(v_ped.itens) item
      where item->>'chave'=ew_compras_recebimentos_movimentos.chave), chave
 loop
  select (item->>'quantidade')::numeric into v_q
  from jsonb_array_elements(v_rec.itens) item
  where item->>'chave'=v_vinc.chave;
  if v_q is null or v_q<=0 then raise exception 'Linha de recebimento inconsistente.';end if;
  if v_ped.obra_id is not null then
   if v_vinc.movimento_empresa_id is not null or v_vinc.movimento_obra_id is null
   then raise exception 'Vínculo de obra inválido.';end if;
   select * into v_mov_obra from public.ew_estoque_obras_movimentos
   where id=v_vinc.movimento_obra_id for update;
   if not found or v_mov_obra.empresa_id<>v_rec.empresa_id or
      v_mov_obra.obra_id<>v_ped.obra_id or v_mov_obra.origem<>'COMPRA' or
      v_mov_obra.quantidade_delta<>v_q or v_mov_obra.local_estoque<>v_rec.galpao
   then raise exception 'Movimentação de entrada da obra inconsistente.';end if;
   if exists(select 1 from public.ew_estoque_obras_movimentos m
    where m.estorno_de_id=v_mov_obra.id)
   then raise exception 'Entrada já possui estorno no estoque.';end if;

   perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_mov_obra.obra_id::text||'|'||v_mov_obra.variacao_id::text||'|'||
    coalesce(v_mov_obra.comprimento_mm::text,'-')||'|'||v_mov_obra.unidade,34777));

   -- Bloqueio conservador: mesmo com saldo suficiente, não estornar
   -- se houve QUALQUER saída posterior do mesmo item no mesmo galpão.
   -- Transferências e consumo podem depender desta entrada.
   if exists(select 1 from public.ew_estoque_obras_movimentos m
     where m.empresa_id=v_rec.empresa_id and m.obra_id=v_mov_obra.obra_id
       and m.variacao_id=v_mov_obra.variacao_id
       and m.comprimento_mm is not distinct from v_mov_obra.comprimento_mm
       and m.unidade=v_mov_obra.unidade and m.local_estoque=v_mov_obra.local_estoque
       and m.quantidade_delta<0 and m.origem<>'ESTORNO' and m.criado_em>=v_mov_obra.criado_em
       and not exists(select 1 from public.ew_estoque_obras_movimentos rev where rev.estorno_de_id=m.id))
   then raise exception 'Existe saída/transferência posterior neste galpão. Desfaça dependências antes do estorno.';end if;

   select coalesce(sum(m.quantidade_delta),0) into v_saldo
   from public.ew_estoque_obras_movimentos m
   where m.empresa_id=v_rec.empresa_id and m.obra_id=v_mov_obra.obra_id
     and m.variacao_id=v_mov_obra.variacao_id
     and m.comprimento_mm is not distinct from v_mov_obra.comprimento_mm
     and m.unidade=v_mov_obra.unidade and m.local_estoque=v_mov_obra.local_estoque;
   if v_saldo<v_q then raise exception 'Saldo físico insuficiente para estorno: %.',v_saldo;end if;
   insert into public.ew_estoque_obras_movimentos(
    empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
    origem,operacao_id,observacao,usuario_id,local_estoque,estorno_de_id)
   values(v_rec.empresa_id,v_ped.obra_id,v_mov_obra.variacao_id,
    v_mov_obra.comprimento_mm,v_mov_obra.unidade,-v_q,
    'ESTORNO',gen_random_uuid(),left('Estorno pedido #'||v_ped.numero||': '||v_motivo,500),
    v_uid,v_mov_obra.local_estoque,v_mov_obra.id) returning id into v_original_id;
  else
   if v_vinc.movimento_obra_id is not null or v_vinc.movimento_empresa_id is null
   then raise exception 'Vínculo de estoque da empresa inválido.';end if;
   select * into v_mov_emp from public.ew_compras_estoque_empresa
   where id=v_vinc.movimento_empresa_id for update;
   if not found or v_mov_emp.empresa_id<>v_rec.empresa_id or
     v_mov_emp.local_empresa_id<>v_ped.local_empresa_id or
     v_mov_emp.origem<>'RECEBIMENTO_PEDIDO' or
     v_mov_emp.recebimento_id<>v_rec.id or v_mov_emp.quantidade_delta<>v_q or
     v_mov_emp.galpao<>v_rec.galpao
   then raise exception 'Movimentação original da empresa inconsistente.';end if;
   if exists(select 1 from public.ew_compras_estoque_empresa m
     where m.estorno_de_id=v_mov_emp.id)
   then raise exception 'Entrada empresarial já foi estornada.';end if;
   perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'COMPRA_EMPRESA|'||v_mov_emp.local_empresa_id::text||'|'||
    v_mov_emp.variacao_id::text||'|'||
    coalesce(v_mov_emp.comprimento_mm::text,'-')||'|'||v_mov_emp.unidade,34777));

   if exists(select 1 from public.ew_compras_estoque_empresa m
     where m.empresa_id=v_rec.empresa_id and m.local_empresa_id=v_mov_emp.local_empresa_id
       and m.variacao_id=v_mov_emp.variacao_id
       and m.comprimento_mm is not distinct from v_mov_emp.comprimento_mm
       and m.unidade=v_mov_emp.unidade and m.galpao=v_mov_emp.galpao
       and m.quantidade_delta<0 and m.origem not in ('ESTORNO_PEDIDO','ESTORNO_TRANSFERENCIA')
       and m.criado_em>=v_mov_emp.criado_em
       and not exists(select 1 from public.ew_compras_estoque_empresa rev where rev.estorno_de_id=m.id))
   then raise exception 'Existe transferência ou saída posterior. Desfaça dependências antes do estorno.';end if;
   select coalesce(sum(m.quantidade_delta),0) into v_saldo
   from public.ew_compras_estoque_empresa m
   where m.empresa_id=v_rec.empresa_id and m.local_empresa_id=v_mov_emp.local_empresa_id
     and m.variacao_id=v_mov_emp.variacao_id
     and m.comprimento_mm is not distinct from v_mov_emp.comprimento_mm
     and m.unidade=v_mov_emp.unidade and m.galpao=v_mov_emp.galpao;
   if v_saldo<v_q then raise exception 'Saldo físico da empresa insuficiente para estorno.';end if;
   insert into public.ew_compras_estoque_empresa(
    empresa_id,local_empresa_id,variacao_id,galpao,unidade,
    comprimento_mm,quantidade_delta,origem,estorno_de_id)
   values(v_rec.empresa_id,v_ped.local_empresa_id,v_mov_emp.variacao_id,
    v_mov_emp.galpao,v_mov_emp.unidade,v_mov_emp.comprimento_mm,-v_q,
    'ESTORNO_PEDIDO',v_mov_emp.id) returning id into v_original_id;
  end if;
  v_n:=v_n+1;
  v_detalhes:=v_detalhes||jsonb_build_array(jsonb_build_object(
    'chave',v_vinc.chave,'quantidade',v_q,'movimento_estorno_id',v_original_id));
 end loop;

 update public.ew_compras_recebimentos set
  estornado_em=now(),estornado_por=v_uid,estorno_motivo=v_motivo,
  estorno_operacao_id=p_operacao_id,estorno_detalhes=v_detalhes
 where id=v_rec.id;

 -- Reabrir o saldo do pedido, ignorando apenas os recebimentos estornados.
 for v_item in select value from jsonb_array_elements(v_ped.itens) loop
  select coalesce(sum((entry.value->>'quantidade')::numeric),0) into v_ja
  from public.ew_compras_recebimentos r
  cross join lateral jsonb_array_elements(r.itens) entry(value)
  where r.pedido_id=v_ped.id and r.estornado_em is null
     and entry.value->>'chave'=v_item->>'chave';
  if v_ja>0 then v_nenhum:=false;end if;
  if v_ja<(v_item->>'quantidade')::numeric then v_completo:=false;end if;
 end loop;
 v_estado:=case when v_nenhum then 'ABERTO' when v_completo then 'CONCLUIDO' else 'PARCIAL' end;
 update public.ew_compras_pedidos set status=v_estado where id=v_ped.id;
 return jsonb_build_object('id',v_rec.id,'repetida',false,'estornado',true,
  'movimentos_estornados',v_n,'pedido_status',v_estado,'historico_preservado',true);
end;$function$;
CREATE OR REPLACE FUNCTION public.ew_compras_receber_pedido(p_pedido_id uuid, p_galpao text, p_itens jsonb, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_p public.ew_compras_pedidos%rowtype;v_rec public.ew_compras_recebimentos%rowtype;
 v_id uuid;v_i jsonb;v_original jsonb;
 v_chave text;v_seen text[]:=array[]::text[];v_q numeric;v_total numeric;
 v_ja numeric;v_clean jsonb:='[]'::jsonb;v_all boolean:=true;v_movimento uuid;
 v_galpao text:=upper(btrim(coalesce(p_galpao,'')));
begin
 perform public.ew_exigir_sessao_atual();
 if p_operacao_id is null then raise exception 'Operação inválida.';end if;
 -- Bloqueio no pedido ANTES da verificação de duplicidade. Duas sessões usando
 -- o mesmo ID esperam sua vez e a segunda observa a primeira após o COMMIT.
 select * into v_p from public.ew_compras_pedidos where id=p_pedido_id for update;
 if not found then raise exception 'Pedido não encontrado.';end if;
 if not public.ew_pode(v_p.empresa_id,'compras.receber') or not public.ew_pode(v_p.empresa_id,'estoque.receber')
 then raise exception 'Sem permissão para receber pedidos.';end if;
 select * into v_rec from public.ew_compras_recebimentos where operacao_id=p_operacao_id;
 if found then
  if v_rec.empresa_id<>v_p.empresa_id or v_rec.pedido_id<>v_p.id
    or v_rec.galpao<>upper(btrim(coalesce(p_galpao,'')))
    or v_rec.itens IS DISTINCT FROM p_itens
  then raise exception 'Identificador de recebimento reutilizado com outro pedido, galpão ou itens.';end if;
  return jsonb_build_object('id',v_rec.id,'pedido_id',v_p.id,'repetida',true,
    'estornado',v_rec.estornado_em IS NOT NULL);
 end if;
 if v_p.status in ('CANCELADO','CONCLUIDO') then raise exception 'Pedido indisponível.';end if;
 if not public.ew_pode(v_p.empresa_id,'compras.receber') or not public.ew_pode(v_p.empresa_id,'estoque.receber')
 then raise exception 'Sem permissão para receber pedidos.';end if;
 if not exists(select 1 from public.ew_locais_fisicos
 where empresa_id=v_p.empresa_id and nome=v_galpao and ativo)
 then raise exception 'Galpão inválido.';end if;
 if v_p.obra_id is not null and not exists(select 1 from public.obras
 where id=v_p.obra_id and empresa_id=v_p.empresa_id and arquivada_em is null)
 then raise exception 'Obra arquivada ou inexistente.';end if;
 if v_p.local_empresa_id is not null and not exists(select 1 from public.ew_compras_locais_empresa
 where id=v_p.local_empresa_id and empresa_id=v_p.empresa_id and ativo)
 then raise exception 'Local empresarial inativo ou inválido.';end if;
 -- Uma obra verdadeira recebe um cadastro de estoque se ainda não possuía um.
 if v_p.obra_id is not null then
  insert into public.ew_estoques_locais(empresa_id,obra_id,criado_por)
  values(v_p.empresa_id,v_p.obra_id,auth.uid())
  on conflict (empresa_id,obra_id) do nothing;
  if not exists(select 1 from public.ew_estoques_locais
   where empresa_id=v_p.empresa_id and obra_id=v_p.obra_id and excluido_em is null)
  then raise exception 'Estoque da obra encontra-se arquivado.';end if;
 end if;
 if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 200
 then raise exception 'Informe itens recebidos.';end if;
 for v_i in select value from jsonb_array_elements(p_itens) loop
  v_chave:=v_i->>'chave';v_q:=(v_i->>'quantidade')::numeric;
  if v_chave is null or v_chave=any(v_seen) then raise exception 'Item de recebimento duplicado.';end if;
  v_seen:=array_append(v_seen,v_chave);
  select value into v_original from jsonb_array_elements(v_p.itens) where value->>'chave'=v_chave;
  if not found then raise exception 'Item não pertence ao pedido.';end if;
  v_total:=(v_original->>'quantidade')::numeric;
  select coalesce(sum((u.value->>'quantidade')::numeric),0) into v_ja
  from public.ew_compras_recebimentos r
  cross join lateral jsonb_array_elements(r.itens) u(value)
  where r.pedido_id=v_p.id and r.estornado_em is null and u.value->>'chave'=v_chave;
  if v_q is null or v_q<=0 or v_q>v_total-v_ja or v_q>1000000 or
     ((v_original->>'unidade') in ('BARRA','MT','PC','PR','CJ','UN') and v_q<>trunc(v_q)) or v_q<>round(v_q,3)
  then raise exception 'Quantidade inválida. Item %, pendente %.',v_chave,v_total-v_ja;end if;
  v_clean:=v_clean||jsonb_build_array(jsonb_build_object('chave',v_chave,'quantidade',v_q));
 end loop;
 -- Adquirir todos os locks físicos em ordem global antes de inserir movimentos.
 -- A ordem da seleção na interface não deve definir a ordem das travas.
 for v_original in
  select original.value from jsonb_array_elements(v_p.itens) original(value)
  where original.value->>'chave'=any(v_seen)
  order by (original.value->>'variacao_id'),coalesce(original.value->>'comprimento_mm','-'),(original.value->>'unidade')
 loop
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   case when v_p.obra_id is not null then v_p.obra_id::text
    else 'COMPRA_EMPRESA|'||v_p.local_empresa_id::text end||'|'||
   (v_original->>'variacao_id')||'|'||coalesce(v_original->>'comprimento_mm','-')||'|'||
   (v_original->>'unidade'),34777));
 end loop;
 insert into public.ew_compras_recebimentos(empresa_id,pedido_id,galpao,operacao_id,itens,criado_por)
 values(v_p.empresa_id,v_p.id,v_galpao,p_operacao_id,v_clean,auth.uid()) returning id into v_id;
 for v_i in select value from jsonb_array_elements(v_clean) loop
  v_chave:=v_i->>'chave';v_q:=(v_i->>'quantidade')::numeric;
  select value into v_original from jsonb_array_elements(v_p.itens) where value->>'chave'=v_chave;
  if v_p.obra_id is not null then
   -- Lock físico já adquirido antes da criação dos movimentos.
   -- Se este fornecedor e material já deram entrada por NF-e, não repetir
   -- automaticamente a entrada em estoque via pedido.
   if exists(select 1 from public.ew_nfe_recebimentos n
     join public.ew_obra_despesas_itens di on di.id=n.despesa_item_id
     join public.ew_obra_despesas d on d.id=di.despesa_id
     join public.ew_fornecedores f on f.id=v_p.fornecedor_id
     where n.empresa_id=v_p.empresa_id and n.obra_id=v_p.obra_id
       and n.estornado_em is null and d.status='aprovada'
       and lower(btrim(d.fornecedor))=lower(btrim(f.nome))
       and n.variacao_id=(v_original->>'variacao_id')::uuid
       and n.comprimento_mm is not distinct from (v_original->>'comprimento_mm')::integer
       and n.unidade=v_original->>'unidade')
   then raise exception
    'Este material e fornecedor já possuem entrada física por nota na obra. Concilie o recebimento anterior antes de receber por pedido.';
   end if;
   insert into public.ew_estoque_obras_movimentos(
    empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
    origem,operacao_id,observacao,usuario_id,local_estoque)
   values(v_p.empresa_id,v_p.obra_id,(v_original->>'variacao_id')::uuid,
    (v_original->>'comprimento_mm')::integer,v_original->>'unidade',v_q,
    'COMPRA',gen_random_uuid(),'Recebimento físico do pedido #'||v_p.numero||' · comprovante '||v_id,
    auth.uid(),v_galpao)
   returning id into v_movimento;
  else
   insert into public.ew_compras_estoque_empresa(
    empresa_id,local_empresa_id,recebimento_id,chave,variacao_id,galpao,unidade,comprimento_mm,quantidade_delta)
   values(v_p.empresa_id,v_p.local_empresa_id,v_id,v_chave,(v_original->>'variacao_id')::uuid,
     v_galpao,v_original->>'unidade',(v_original->>'comprimento_mm')::integer,v_q)
   returning id into v_movimento;
  end if;
  insert into public.ew_compras_recebimentos_movimentos(
   empresa_id,recebimento_id,chave,movimento_obra_id,movimento_empresa_id)
  values(v_p.empresa_id,v_id,v_chave,
   case when v_p.obra_id is not null then v_movimento else null end,
   case when v_p.local_empresa_id is not null then v_movimento else null end);
 end loop;
 for v_original in select value from jsonb_array_elements(v_p.itens) loop
  select coalesce(sum((u.value->>'quantidade')::numeric),0) into v_ja
  from public.ew_compras_recebimentos r cross join lateral jsonb_array_elements(r.itens) u(value)
  where r.pedido_id=v_p.id and r.estornado_em is null and u.value->>'chave'=v_original->>'chave';
  if v_ja < (v_original->>'quantidade')::numeric then v_all:=false;end if;
 end loop;
 update public.ew_compras_pedidos set status=case when v_all then 'CONCLUIDO' else 'PARCIAL' end where id=v_p.id;
 return jsonb_build_object('id',v_id,'pedido_id',v_p.id,'status',case when v_all then 'CONCLUIDO' else 'PARCIAL' end,'repetida',false);
end;$function$;

CREATE TABLE ew_compras_interna.custo_movimentos_fisicos(empresa_id uuid,id uuid,tipo text,local_id uuid,galpao text,tipo_material text,material_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,estorno_de_id uuid);
CREATE TABLE ew_compras_interna.custo_movimentos_reconhecidos(empresa_id uuid,id uuid,estornado boolean);
CREATE TABLE ew_compras_interna.lotes_aquisicao_evidencias(empresa_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,tipo_material text,material_id uuid,comprimento_mm integer,unidade text,categoria text,quantidade numeric,custo_centavos bigint);
ALTER TABLE ew_compras_interna.custo_eventos ADD COLUMN evento_id uuid DEFAULT gen_random_uuid(),ADD COLUMN parte integer,ADD COLUMN fragmento_origem uuid,ADD COLUMN criado_por uuid,ADD COLUMN estornado_por uuid,ADD COLUMN estorno_operacao uuid,ADD UNIQUE(empresa_id,operacao_id,parte);
CREATE TABLE ew_compras_interna.custo_fragmentos(empresa_id uuid,lote_id uuid,fragmento_id uuid DEFAULT gen_random_uuid(),inicio numeric,fim numeric,tipo text,local_id uuid,galpao text,evento_origem uuid);
CREATE VIEW ew_compras_interna.custo_saldos_fragmentos AS
 SELECT f.empresa_id,
    f.lote_id,
    f.fragmento_id,
    f.inicio,
    f.fim,
    f.tipo,
    f.local_id,
    f.galpao,
    f.evento_origem,
    f.fim - f.inicio AS quantidade,
    (round(l.custo_centavos::numeric * f.fim / l.quantidade) - round(l.custo_centavos::numeric * f.inicio / l.quantidade))::bigint AS custo_centavos
   FROM ew_compras_interna.custo_fragmentos f
     JOIN ew_compras_interna.custo_lotes l USING (empresa_id, lote_id)
  WHERE l.cancelado_em IS NULL AND (f.evento_origem IS NULL OR (EXISTS ( SELECT 1
           FROM ew_compras_interna.custo_eventos e
          WHERE e.empresa_id = f.empresa_id AND e.lote_id = f.lote_id AND e.evento_id = f.evento_origem AND e.estornado_em IS NULL))) AND NOT (EXISTS ( SELECT 1
           FROM ew_compras_interna.custo_eventos e
          WHERE e.empresa_id = f.empresa_id AND e.lote_id = f.lote_id AND e.fragmento_origem = f.fragmento_id AND e.estornado_em IS NULL));
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_estornar_evento(p_empresa uuid, p_lote uuid, p_evento uuid, p_op uuid, p_usuario uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e ew_compras_interna.custo_eventos%ROWTYPE;
BEGIN
 IF p_op IS NULL OR p_usuario IS NULL THEN RAISE EXCEPTION 'Estorno inválido'; END IF;
 PERFORM 1 FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote AND cancelado_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
 IF NOT FOUND THEN RAISE EXCEPTION 'Evento inexistente'; END IF;
 IF e.estornado_em IS NOT NULL THEN IF e.estorno_operacao=p_op THEN RETURN; END IF; RAISE EXCEPTION 'Evento já estornado'; END IF;
 IF EXISTS(SELECT 1 FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_eventos z ON z.empresa_id=f.empresa_id AND z.lote_id=f.lote_id AND z.fragmento_origem=f.fragmento_id AND z.estornado_em IS NULL WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.evento_origem=p_evento) THEN RAISE EXCEPTION 'Estorne primeiro as movimentações dependentes'; END IF;
 UPDATE ew_compras_interna.custo_eventos SET estornado_em=clock_timestamp(),estornado_por=p_usuario,estorno_operacao=p_op WHERE empresa_id=p_empresa AND lote_id=p_lote AND evento_id=p_evento;
END;$function$;
CREATE OR REPLACE FUNCTION ew_compras_interna.custo_mover_fragmento(p_empresa uuid, p_lote uuid, p_fragmento uuid, p_op uuid, p_parte integer, p_qtd numeric, p_tipo text, p_local uuid, p_galpao text, p_usuario uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE l ew_compras_interna.custo_lotes%ROWTYPE; a ew_compras_interna.custo_fragmentos%ROWTYPE; e ew_compras_interna.custo_eventos%ROWTYPE; v uuid; cent bigint;
BEGIN
 IF p_usuario IS NULL OR p_op IS NULL OR p_qtd IS NULL OR p_qtd<=0 OR p_qtd>1000000 OR p_qtd<>round(p_qtd,3) THEN RAISE EXCEPTION 'Operação inválida'; END IF;
 SELECT * INTO l FROM ew_compras_interna.custo_lotes WHERE empresa_id=p_empresa AND lote_id=p_lote FOR UPDATE;
 IF NOT FOUND OR l.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Lote indisponível'; END IF;
 SELECT * INTO e FROM ew_compras_interna.custo_eventos WHERE empresa_id=p_empresa AND operacao_id=p_op AND parte=p_parte;
 IF FOUND THEN
  IF e.estornado_em IS NOT NULL OR (e.lote_id,e.fragmento_origem,e.quantidade,e.destino_tipo,e.destino_id,e.destino_galpao) IS DISTINCT FROM (p_lote,p_fragmento,p_qtd,p_tipo,p_local,p_galpao) THEN RAISE EXCEPTION 'Operação reutilizada'; END IF;
  RETURN e.evento_id;
 END IF;
 SELECT f.* INTO a FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_saldos_fragmentos s USING(empresa_id,lote_id,fragmento_id)
 WHERE f.empresa_id=p_empresa AND f.lote_id=p_lote AND f.fragmento_id=p_fragmento;
 IF NOT FOUND OR a.tipo='PRODUCAO' OR p_qtd>a.fim-a.inicio OR (a.tipo,a.local_id,a.galpao)=(p_tipo,p_local,p_galpao)
 OR (p_tipo='PRODUCAO' AND (a.tipo<>'OBRA' OR a.local_id<>p_local)) THEN RAISE EXCEPTION 'Fragmento indisponível ou destino inválido'; END IF;
 cent:=(round(l.custo_centavos::numeric*(a.inicio+p_qtd)/l.quantidade)-round(l.custo_centavos::numeric*a.inicio/l.quantidade))::bigint;
 INSERT INTO ew_compras_interna.custo_eventos(empresa_id,lote_id,operacao_id,parte,fragmento_origem,quantidade,destino_tipo,destino_id,destino_galpao,custo_centavos,criado_por)
 VALUES(p_empresa,p_lote,p_op,p_parte,p_fragmento,p_qtd,p_tipo,p_local,p_galpao,cent,p_usuario) RETURNING evento_id INTO v;
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio,a.inicio+p_qtd,p_tipo,p_local,p_galpao,v);
 IF a.inicio+p_qtd<a.fim THEN
 INSERT INTO ew_compras_interna.custo_fragmentos(empresa_id,lote_id,inicio,fim,tipo,local_id,galpao,evento_origem)
 VALUES(p_empresa,p_lote,a.inicio+p_qtd,a.fim,a.tipo,a.local_id,a.galpao,v);
 END IF;
 RETURN v;
END;$function$;
ALTER TABLE public.ew_compras_estoque_empresa ADD COLUMN transferencia_id uuid;
CREATE TABLE public.ew_compras_transferencias(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,operacao_id uuid UNIQUE NOT NULL,origem_tipo text,origem_id uuid,destino_tipo text,destino_id uuid,origem_galpao text,destino_galpao text,variacao_id uuid,comprimento_mm integer,unidade text,quantidade numeric,motivo text,movimento_origem_obra_id uuid,movimento_destino_obra_id uuid,movimento_origem_empresa_id uuid,movimento_destino_empresa_id uuid,criado_em timestamptz DEFAULT clock_timestamp(),criado_por uuid,estornado_em timestamptz,estornado_por uuid,estorno_operacao_id uuid UNIQUE,estorno_motivo text);
-- Fronteira de integração de custo simulada: verifica chamadas e rollback,
-- sem afirmar execução do motor de custo. O motor tem teste separado.
CREATE TABLE ew_compras_interna.test_chamadas(empresa_id uuid,fluxo text,transferencia_id uuid,acao text);
CREATE FUNCTION ew_compras_interna.custo_primeira_transferencia(uuid,text,uuid) RETURNS boolean LANGUAGE plpgsql AS $fixture$ BEGIN IF current_setting('test.fail_custo',true)='yes' THEN RAISE EXCEPTION 'Falha simulada de custo';END IF;INSERT INTO ew_compras_interna.test_chamadas VALUES($1,$2,$3,'TRANSFERIR');RETURN false;END $fixture$;
CREATE FUNCTION ew_compras_interna.custo_estornar_se_integrada(uuid,text,uuid,uuid) RETURNS boolean LANGUAGE plpgsql AS $fixture$ BEGIN IF current_setting('test.fail_custo',true)='yes' THEN RAISE EXCEPTION 'Falha simulada de custo';END IF;INSERT INTO ew_compras_interna.test_chamadas VALUES($1,$2,$3,'ESTORNAR');RETURN false;END $fixture$;
CREATE OR REPLACE FUNCTION public.ew_compras_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();v_t public.ew_compras_transferencias%rowtype;
 v_motivo text:=btrim(coalesce(p_motivo,''));
 v_key1 text;v_key2 text;v_saldo numeric;v_destino_criado timestamptz;v_destino uuid;
begin
 perform public.ew_exigir_sessao_atual();
 if p_transferencia_id is null or p_operacao_id is null or v_uid is null
 then raise exception 'Sessão ou operação inválida.';end if;
 if length(v_motivo) not between 5 and 400 then raise exception 'Informe motivo de 5 a 400 caracteres.';end if;
 select * into v_t from public.ew_compras_transferencias where id=p_transferencia_id for update;
 if not found then raise exception 'Transferência inexistente.';end if;
 if not public.ew_pode(v_t.empresa_id,'estoque.estornar') then
  raise exception 'Sem permissão para estornar transferência.';end if;
 if v_t.estornado_em is not null then
  if v_t.estorno_operacao_id=p_operacao_id then
   return jsonb_build_object('id',v_t.id,'ja_estornado',true,'repetida',true);
  end if;
  raise exception 'Transferência já estornada.';end if;
 if exists(select 1 from public.ew_compras_transferencias t where
   t.estorno_operacao_id=p_operacao_id and t.id<>v_t.id)
 then raise exception 'Identificador de estorno já utilizado.';end if;
 v_key1:=case when v_t.origem_tipo='OBRA' then v_t.origem_id::text else
  'COMPRA_EMPRESA|'||v_t.origem_id::text end||'|'||v_t.variacao_id::text||'|'||
  coalesce(v_t.comprimento_mm::text,'-')||'|'||v_t.unidade;
 v_key2:=case when v_t.destino_tipo='OBRA' then v_t.destino_id::text else
  'COMPRA_EMPRESA|'||v_t.destino_id::text end||'|'||v_t.variacao_id::text||'|'||
  coalesce(v_t.comprimento_mm::text,'-')||'|'||v_t.unidade;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(least(v_key1,v_key2),34777));
 if v_key2<>v_key1 then
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(greatest(v_key1,v_key2),34777));
 end if;
 if v_t.destino_tipo='OBRA' then
  select m.criado_em into v_destino_criado from public.ew_estoque_obras_movimentos m
  where m.id=v_t.movimento_destino_obra_id and m.empresa_id=v_t.empresa_id
    and m.obra_id=v_t.destino_id and m.quantidade_delta=v_t.quantidade
    and m.origem='TRANSFERENCIA';
  if not found then raise exception 'Movimento do destino não confere.';end if;
  if exists(select 1 from public.ew_estoque_obras_movimentos m
   where m.empresa_id=v_t.empresa_id and m.obra_id=v_t.destino_id
     and m.variacao_id=v_t.variacao_id
     and m.comprimento_mm is not distinct from v_t.comprimento_mm
     and m.unidade=v_t.unidade and m.local_estoque=v_t.destino_galpao
     and m.quantidade_delta<0 and m.origem<>'ESTORNO' and m.criado_em>=v_destino_criado
       and not exists(select 1 from public.ew_estoque_obras_movimentos rev where rev.estorno_de_id=m.id))
  then raise exception 'Destino possui saídas posteriores. Desfaça dependências antes do estorno.';end if;
  select coalesce(sum(m.quantidade_delta),0) into v_saldo
  from public.ew_estoque_obras_movimentos m
  where m.empresa_id=v_t.empresa_id and m.obra_id=v_t.destino_id
    and m.variacao_id=v_t.variacao_id
    and m.comprimento_mm is not distinct from v_t.comprimento_mm
    and m.unidade=v_t.unidade and m.local_estoque=v_t.destino_galpao;
 else
  select m.criado_em into v_destino_criado from public.ew_compras_estoque_empresa m
  where m.id=v_t.movimento_destino_empresa_id and m.empresa_id=v_t.empresa_id
    and m.local_empresa_id=v_t.destino_id and m.quantidade_delta=v_t.quantidade
    and m.origem='TRANSFERENCIA';
  if not found then raise exception 'Movimento empresarial do destino não confere.';end if;
  if exists(select 1 from public.ew_compras_estoque_empresa m
    where m.empresa_id=v_t.empresa_id and m.local_empresa_id=v_t.destino_id
      and m.variacao_id=v_t.variacao_id
      and m.comprimento_mm is not distinct from v_t.comprimento_mm
      and m.unidade=v_t.unidade and m.galpao=v_t.destino_galpao
      and m.quantidade_delta<0 and m.origem not in ('ESTORNO_PEDIDO','ESTORNO_TRANSFERENCIA')
       and m.criado_em>=v_destino_criado
       and not exists(select 1 from public.ew_compras_estoque_empresa rev where rev.estorno_de_id=m.id))
  then raise exception 'Destino possui saídas posteriores. Desfaça dependências antes do estorno.';end if;
  select coalesce(sum(m.quantidade_delta),0) into v_saldo
  from public.ew_compras_estoque_empresa m
  where m.empresa_id=v_t.empresa_id and m.local_empresa_id=v_t.destino_id
    and m.variacao_id=v_t.variacao_id
    and m.comprimento_mm is not distinct from v_t.comprimento_mm
    and m.unidade=v_t.unidade and m.galpao=v_t.destino_galpao;
 end if;
 if v_saldo<v_t.quantidade then raise exception 'Saldo físico insuficiente no destino.';end if;

 -- A saída original e a entrada de destino são revertidas em uma única transação.
 if v_t.destino_tipo='OBRA' then
  insert into public.ew_estoque_obras_movimentos(
   empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
   origem,operacao_id,observacao,usuario_id,local_estoque,estorno_de_id)
  values(v_t.empresa_id,v_t.destino_id,v_t.variacao_id,v_t.comprimento_mm,v_t.unidade,
   -v_t.quantidade,'ESTORNO',gen_random_uuid(),left('Estorno transferência: '||v_motivo,500),
   v_uid,v_t.destino_galpao,v_t.movimento_destino_obra_id);
 else
  insert into public.ew_compras_estoque_empresa(
   empresa_id,local_empresa_id,variacao_id,comprimento_mm,unidade,galpao,
   quantidade_delta,origem,estorno_de_id,transferencia_id)
  values(v_t.empresa_id,v_t.destino_id,v_t.variacao_id,v_t.comprimento_mm,v_t.unidade,
   v_t.destino_galpao,-v_t.quantidade,'ESTORNO_TRANSFERENCIA',v_t.movimento_destino_empresa_id,
   v_t.operacao_id);
 end if;
 if v_t.origem_tipo='OBRA' then
  insert into public.ew_estoque_obras_movimentos(
   empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
   origem,operacao_id,observacao,usuario_id,local_estoque,estorno_de_id)
  values(v_t.empresa_id,v_t.origem_id,v_t.variacao_id,v_t.comprimento_mm,v_t.unidade,
   v_t.quantidade,'ESTORNO',gen_random_uuid(),left('Estorno transferência: '||v_motivo,500),
   v_uid,v_t.origem_galpao,v_t.movimento_origem_obra_id);
 else
  insert into public.ew_compras_estoque_empresa(
   empresa_id,local_empresa_id,variacao_id,comprimento_mm,unidade,galpao,
   quantidade_delta,origem,estorno_de_id,transferencia_id)
  values(v_t.empresa_id,v_t.origem_id,v_t.variacao_id,v_t.comprimento_mm,v_t.unidade,
   v_t.origem_galpao,v_t.quantidade,'ESTORNO_TRANSFERENCIA',v_t.movimento_origem_empresa_id,
   v_t.operacao_id);
 end if;
 update public.ew_compras_transferencias set
  estornado_em=now(),estornado_por=v_uid,estorno_motivo=v_motivo,
  estorno_operacao_id=p_operacao_id where id=v_t.id;
 perform ew_compras_interna.custo_estornar_se_integrada(v_t.empresa_id,'LOCAIS',v_t.id,p_operacao_id);
 return jsonb_build_object('id',v_t.id,'repetida',false,'estornado',true);
end;$function$;
CREATE OR REPLACE FUNCTION public.ew_compras_transferir_locais(p_empresa_id uuid, p_origem_tipo text, p_origem_id uuid, p_destino_tipo text, p_destino_id uuid, p_variacao_id uuid, p_comprimento_mm integer, p_unidade text, p_quantidade numeric, p_origem_galpao text, p_destino_galpao text, p_motivo text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();v_tipo1 text:=upper(btrim(coalesce(p_origem_tipo,'')));
 v_tipo2 text:=upper(btrim(coalesce(p_destino_tipo,'')));
 v_galpao1 text:=upper(btrim(coalesce(p_origem_galpao,'')));
 v_galpao2 text:=upper(btrim(coalesce(p_destino_galpao,'')));
 v_un text:=upper(btrim(coalesce(p_unidade,'')));
 v_motivo text:=btrim(coalesce(p_motivo,''));
 v_var public.ew_materiais_variacoes%rowtype;
 v_unidade_cadastro text;v_key1 text;v_key2 text;v_saldo numeric;
 v_trans public.ew_compras_transferencias%rowtype;
 v_origem_mov uuid;v_destino_mov uuid;v_novo_id uuid;
begin
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_empresa_id is null or p_operacao_id is null then
  raise exception 'Sessão ou operação inválida.';end if;
 if not public.ew_pode(p_empresa_id,'estoque.transferir_obras') then
  raise exception 'Sem permissão para transferência entre locais.';end if;
 if v_tipo1 not in ('OBRA','EMPRESA') or v_tipo2 not in ('OBRA','EMPRESA') or
    p_origem_id is null or p_destino_id is null or
    (v_tipo1=v_tipo2 and p_origem_id=p_destino_id and v_galpao1=v_galpao2)
 then raise exception 'Informe origem e destino de estoque diferentes.';end if;
 -- Obra -> obra continua no fluxo legado, inclusive romaneio automático.
 if v_tipo1='OBRA' and v_tipo2='OBRA' then
  raise exception 'Para transferir entre duas obras, utilize Transferência entre obras.';
 end if;
 if length(v_motivo) not between 5 and 350 then
  raise exception 'Informe motivo de 5 a 350 caracteres.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('COMPRAS_TRANSF|'||p_operacao_id::text,95823));
 select * into v_trans from public.ew_compras_transferencias where operacao_id=p_operacao_id;
 if found then
  if v_trans.empresa_id<>p_empresa_id or v_trans.origem_tipo<>v_tipo1 or
   v_trans.origem_id<>p_origem_id or v_trans.destino_tipo<>v_tipo2 or
   v_trans.destino_id<>p_destino_id or v_trans.variacao_id<>p_variacao_id or
   v_trans.comprimento_mm is distinct from p_comprimento_mm or v_trans.unidade<>v_un or
   v_trans.quantidade<>p_quantidade or v_trans.origem_galpao<>v_galpao1 or
   v_trans.destino_galpao<>v_galpao2 or v_trans.estornado_em is not null
  then raise exception 'Identificador de transferência já utilizado para outra operação.';end if;
  return jsonb_build_object('id',v_trans.id,'repetida',true);
 end if;
 if not exists(select 1 from public.ew_locais_fisicos
   where empresa_id=p_empresa_id and nome=v_galpao1 and ativo) or
    not exists(select 1 from public.ew_locais_fisicos
   where empresa_id=p_empresa_id and nome=v_galpao2 and ativo)
 then raise exception 'Galpão físico de origem/destino inválido.';end if;
 if (v_tipo1='OBRA' and not exists(select 1 from public.obras o
   join public.ew_estoques_locais l on l.obra_id=o.id and l.empresa_id=o.empresa_id
    where o.id=p_origem_id and o.empresa_id=p_empresa_id
     and o.arquivada_em is null and l.excluido_em is null))
 or (v_tipo2='OBRA' and not exists(select 1 from public.obras o
   join public.ew_estoques_locais l on l.obra_id=o.id and l.empresa_id=o.empresa_id
    where o.id=p_destino_id and o.empresa_id=p_empresa_id
     and o.arquivada_em is null and l.excluido_em is null))
 or (v_tipo1='EMPRESA' and not exists(select 1 from public.ew_compras_locais_empresa
    where id=p_origem_id and empresa_id=p_empresa_id and ativo))
 or (v_tipo2='EMPRESA' and not exists(select 1 from public.ew_compras_locais_empresa
    where id=p_destino_id and empresa_id=p_empresa_id and ativo))
 then raise exception 'Local de estoque inexistente, arquivado ou de outra empresa.';end if;
 select * into v_var from public.ew_materiais_variacoes
 where id=p_variacao_id and empresa_id=p_empresa_id and ativo;
 if not found then raise exception 'Material sem vínculo com esta empresa.';end if;
 if v_var.tipo='acessorio' then
  select upper(btrim(a.unidade_item)) into v_unidade_cadastro from public.ew_acessorios a
  where a.id=v_var.acessorio_id and a.empresa_id=p_empresa_id;
  if v_un<>v_unidade_cadastro then raise exception 'Unidade do acessório não coincide com o cadastro.';end if;
 end if;
 if p_quantidade is null or p_quantidade<=0 or p_quantidade>1000000 or
   p_quantidade<>round(p_quantidade,3) or
   (v_var.tipo='perfil' and (v_un<>'BARRA' or p_comprimento_mm not between 100 and 20000)) or
   (v_var.tipo<>'perfil' and (v_un not in ('PC','PR','CJ','MT','KG','UN') or p_comprimento_mm is not null)) or
   (v_un in ('BARRA','PC','PR','CJ','UN','MT') and p_quantidade<>trunc(p_quantidade))
 then raise exception 'Quantidade, unidade ou comprimento inválido.';end if;

 v_key1:=case when v_tipo1='OBRA' then p_origem_id::text else
  'COMPRA_EMPRESA|'||p_origem_id::text end||'|'||p_variacao_id::text||'|'||
  coalesce(p_comprimento_mm::text,'-')||'|'||v_un;
 v_key2:=case when v_tipo2='OBRA' then p_destino_id::text else
  'COMPRA_EMPRESA|'||p_destino_id::text end||'|'||p_variacao_id::text||'|'||
  coalesce(p_comprimento_mm::text,'-')||'|'||v_un;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(least(v_key1,v_key2),34777));
 if v_key2<>v_key1 then
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(greatest(v_key1,v_key2),34777));
 end if;

 if v_tipo1='OBRA' then
  select coalesce(sum(m.quantidade_delta),0) into v_saldo
  from public.ew_estoque_obras_movimentos m
  where m.empresa_id=p_empresa_id and m.obra_id=p_origem_id
    and m.variacao_id=p_variacao_id and m.comprimento_mm is not distinct from p_comprimento_mm
    and m.unidade=v_un and m.local_estoque=v_galpao1;
 else
  select coalesce(sum(m.quantidade_delta),0) into v_saldo
  from public.ew_compras_estoque_empresa m
  where m.empresa_id=p_empresa_id and m.local_empresa_id=p_origem_id
    and m.variacao_id=p_variacao_id and m.comprimento_mm is not distinct from p_comprimento_mm
    and m.unidade=v_un and m.galpao=v_galpao1;
 end if;
 if v_saldo<p_quantidade then
  raise exception 'Saldo insuficiente na origem: % %. Transferência não realizada.',v_saldo,v_un;
 end if;
 if v_tipo1='OBRA' then
  insert into public.ew_estoque_obras_movimentos(
   empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
   origem,operacao_id,observacao,usuario_id,local_estoque)
  values(p_empresa_id,p_origem_id,p_variacao_id,p_comprimento_mm,v_un,-p_quantidade,
    'TRANSFERENCIA',gen_random_uuid(),left('Transferência local '||p_operacao_id::text||': '||v_motivo,500),v_uid,v_galpao1)
  returning id into v_origem_mov;
 else
  insert into public.ew_compras_estoque_empresa(
   empresa_id,local_empresa_id,variacao_id,comprimento_mm,unidade,galpao,
   quantidade_delta,origem,transferencia_id)
  values(p_empresa_id,p_origem_id,p_variacao_id,p_comprimento_mm,v_un,v_galpao1,
    -p_quantidade,'TRANSFERENCIA',p_operacao_id) returning id into v_origem_mov;
 end if;
 if v_tipo2='OBRA' then
  insert into public.ew_estoque_obras_movimentos(
   empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
   origem,operacao_id,observacao,usuario_id,local_estoque)
  values(p_empresa_id,p_destino_id,p_variacao_id,p_comprimento_mm,v_un,p_quantidade,
    'TRANSFERENCIA',gen_random_uuid(),left('Transferência local '||p_operacao_id::text||': '||v_motivo,500),v_uid,v_galpao2)
  returning id into v_destino_mov;
 else
  insert into public.ew_compras_estoque_empresa(
   empresa_id,local_empresa_id,variacao_id,comprimento_mm,unidade,galpao,
   quantidade_delta,origem,transferencia_id)
  values(p_empresa_id,p_destino_id,p_variacao_id,p_comprimento_mm,v_un,v_galpao2,
    p_quantidade,'TRANSFERENCIA',p_operacao_id) returning id into v_destino_mov;
 end if;
 insert into public.ew_compras_transferencias(
  empresa_id,operacao_id,origem_tipo,origem_id,destino_tipo,destino_id,
  origem_galpao,destino_galpao,variacao_id,comprimento_mm,unidade,quantidade,motivo,
  movimento_origem_obra_id,movimento_destino_obra_id,
  movimento_origem_empresa_id,movimento_destino_empresa_id,criado_por)
 values(p_empresa_id,p_operacao_id,v_tipo1,p_origem_id,v_tipo2,p_destino_id,
  v_galpao1,v_galpao2,p_variacao_id,p_comprimento_mm,v_un,p_quantidade,v_motivo,
  case when v_tipo1='OBRA' then v_origem_mov else null end,
  case when v_tipo2='OBRA' then v_destino_mov else null end,
  case when v_tipo1='EMPRESA' then v_origem_mov else null end,
  case when v_tipo2='EMPRESA' then v_destino_mov else null end,v_uid)
 returning id into v_novo_id;
 perform ew_compras_interna.custo_primeira_transferencia(p_empresa_id,'LOCAIS',v_novo_id);
 return jsonb_build_object('id',v_novo_id,'repetida',false,
   'saldo_origem',v_saldo-p_quantidade,'quantidade',p_quantidade);
end;$function$;
ALTER TABLE public.esquadrias ADD COLUMN qtd_liberada integer DEFAULT 0, ADD COLUMN descricao text DEFAULT 'Janela completa';
ALTER TABLE public.liberacoes_corte ALTER COLUMN id SET DEFAULT gen_random_uuid(), ADD COLUMN quantidade integer, ADD COLUMN data_liberacao date, ADD COLUMN usuario_id uuid, ADD COLUMN tipo_componente text;
CREATE OR REPLACE FUNCTION public.ew_registrar_liberacao_componente(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text, p_componente text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_e public.esquadrias%rowtype;
 v_tipo text:=lower(btrim(coalesce(p_componente,'')));
 v_fabrica text:=upper(btrim(coalesce(p_fabrica,'')));
 v_c integer;v_m integer;v_f integer;v_frame integer;v_folhas integer;
 v_id uuid;
begin
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
 perform public.ew_exigir_sessao_atual();
 if v_uid is null then raise exception 'Entre no sistema para registrar uma liberação.';end if;
 if p_quantidade is null or p_quantidade<1 or p_quantidade>100000
 then raise exception 'Informe quantidade inteira e positiva.';end if;
 if p_data_liberacao is null or p_data_liberacao>current_date or p_data_liberacao<date '2000-01-01'
 then raise exception 'Data de liberação inválida.';end if;
 if v_tipo<>'completo'
 then raise exception 'A liberação deve ser da esquadria completa.';end if;
 if v_fabrica<>'' and v_fabrica not in ('AFOGADOS','IMBIRIBEIRA')
 then raise exception 'Fábrica inválida.';end if;
 select * into v_e from public.esquadrias where id=p_esquadria_id for update;
 if not found then raise exception 'Esquadria não encontrada.';end if;
 if not exists(select 1 from public.usuarios_empresas ue where ue.usuario_id=v_uid
   and ue.empresa_id=v_e.empresa_id and public.ew_pode(v_e.empresa_id,'liberacoes.criar'))
 then raise exception 'Usuário não autorizado para liberar esta esquadria.';end if;
 if v_tipo<>'completo' and
    (v_e.descricao !~* '[0-9]{1,2}[[:space:]-]*FOLHA' or
     v_e.descricao ~* 'MAXIM[[:space:]-]*AR')
 then raise exception 'Esta esquadria deve ser liberada como conjunto completo.';end if;
 select coalesce(sum(quantidade) filter(where tipo_componente='completo'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='marco'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='folhas'),0)::integer
   into v_c,v_m,v_f from public.liberacoes_corte
  where esquadria_id=p_esquadria_id and cancelado_em is null;
 v_frame:=v_c+v_m+(case when v_tipo in ('completo','marco') then p_quantidade else 0 end);
 v_folhas:=v_c+v_f+(case when v_tipo in ('completo','folhas') then p_quantidade else 0 end);
 if v_frame>v_e.quantidade or v_folhas>v_e.quantidade then
   raise exception 'Quantidade excede o saldo desta parte. Marcos disponíveis: %, conjuntos de folhas disponíveis: %.',
   v_e.quantidade-v_c-v_m,v_e.quantidade-v_c-v_f;
 end if;
 insert into public.liberacoes_corte
  (esquadria_id,quantidade,data_liberacao,usuario_id,fabrica,tipo_componente)
 values(p_esquadria_id,p_quantidade,p_data_liberacao,v_uid,
        nullif(v_fabrica,''),v_tipo)
 returning id into v_id;
 -- qtd_liberada permanece inteira: conta unidades com pelo menos uma parte liberada.
 -- Para a AREA liberada usa-se 100% completo, 50% marco e 50% folhas.
 update public.esquadrias set qtd_liberada=greatest(v_frame,v_folhas)
 where id=p_esquadria_id;
 return jsonb_build_object('registro_id',v_id,'quantidade_liberada',p_quantidade,
  'tipo_componente',v_tipo,'fabrica',nullif(v_fabrica,''),
  'marcos_liberados',v_frame,'conjuntos_folhas_liberados',v_folhas,
  'saldo_marcos',v_e.quantidade-v_frame,'saldo_folhas',v_e.quantidade-v_folhas);
end;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_liberacao_corte_fabrica(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select public.ew_registrar_liberacao_componente(
 p_esquadria_id,p_quantidade,p_data_liberacao,p_fabrica,'completo');
$function$;

\ir ../database/proposals/20261128_faturamento_flexivel_v462937.sql
\ir ../database/proposals/20261128_estoque_valorizado_resumo_v462938.sql
ALTER TABLE ew_financeiro_interna.titulos ADD COLUMN id uuid PRIMARY KEY, ADD COLUMN descricao text, ADD COLUMN galpao_id uuid, ADD UNIQUE(empresa_id,id);
CREATE FUNCTION ew_financeiro_interna.exigir(p_empresa uuid) RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN PERFORM public.ew_exigir_sessao_atual(); IF NOT public.ew_pode(p_empresa,'financeiro.consultar') OR NOT public.ew_pode(p_empresa,'relatorios.financeiros') THEN RAISE EXCEPTION 'Sem acesso'; END IF; END $$;
\ir ../database/proposals/20261128_resultados_gerenciais_v462940.sql
\ir ../database/proposals/20261128_dre_classificacao_v462941.sql
\ir ../database/proposals/20261128_rateio_industrial_v462942.sql
\ir ../database/proposals/20261128_rateio_lote_v462947.sql
CREATE TABLE ew_financeiro_interna.horas_industriais (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 galpao_id uuid NOT NULL,
 data_trabalho date NOT NULL,
 minutos bigint NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_operacao_id uuid,
 estorno_motivo text
);
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_minutos_check CHECK (((minutos >= 0) AND (minutos <= 10000000)));
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_pkey PRIMARY KEY (empresa_id, operacao_id);
CREATE UNIQUE INDEX ew_horas_dia_ativo ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, galpao_id, data_trabalho) WHERE (estornado_em IS NULL);
CREATE UNIQUE INDEX ew_horas_estorno_op ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, estorno_operacao_id) WHERE (estorno_operacao_id IS NOT NULL);
ALTER TABLE ew_financeiro_interna.horas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.horas_industriais FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'rh.consultar') OR NOT public.ew_pode(p_empresa,p_flag) THEN RAISE EXCEPTION 'Sem acesso ao RH.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.estornar_horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Informe justificativa válida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS_ESTORNO|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND estorno_operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.operacao_id IS DISTINCT FROM p_registro_id OR h.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 UPDATE ew_financeiro_interna.horas_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_operacao_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND operacao_id=p_registro_id AND estornado_em IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registro ativo indisponível.';END IF;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_estornar_horas(p_empresa_id uuid, p_operacao_id uuid, p_registro_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE h ew_financeiro_interna.horas_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.horas');
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_data IS NULL OR p_data>(now() AT TIME ZONE 'America/Recife')::date OR p_minutos IS NULL OR p_minutos NOT BETWEEN 0 AND 10000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Dados de horas inválidos.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|HORAS|'||p_operacao_id::text,0));
 SELECT * INTO h FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.galpao_id IS DISTINCT FROM p_galpao_id OR h.data_trabalho IS DISTINCT FROM p_data OR h.minutos IS DISTINCT FROM p_minutos OR h.motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_galpao_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Local ativo indisponível.';END IF;
 INSERT INTO ew_financeiro_interna.horas_industriais(empresa_id,operacao_id,galpao_id,data_trabalho,minutos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_galpao_id,p_data,p_minutos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_registrar_horas(p_empresa_id uuid, p_operacao_id uuid, p_galpao_id uuid, p_data date, p_minutos bigint, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;

-- PR186: only the numbering and dispatch functions in disposable CI, not the migration.
ALTER TABLE public.usuarios_empresas ADD COLUMN perfil text DEFAULT 'administrador';
CREATE TABLE public.usuarios_login(usuario_id uuid,empresa_id uuid,perfil text,ativo boolean,excluido_em timestamptz);
ALTER TABLE public.esquadrias ADD COLUMN tipologia_id uuid,ADD COLUMN localizacao text;
CREATE TABLE public.tipologias(id uuid PRIMARY KEY,empresa_id uuid);
ALTER TABLE public.esquadrias_saida_config ADD COLUMN configurado_por uuid;
CREATE TABLE public.saidas_producao(id uuid PRIMARY KEY,esquadria_id uuid,tipo text,quantidade integer,data_saida date,usuario_id uuid,cancelado_em timestamptz);
ALTER TABLE public.romaneios ALTER COLUMN id SET DEFAULT gen_random_uuid(),ALTER COLUMN status SET DEFAULT 'emitido',ALTER COLUMN criado_em SET DEFAULT transaction_timestamp(),ADD COLUMN numero text,ADD COLUMN chave_operacao uuid UNIQUE,ADD COLUMN motorista text,ADD COLUMN placa text,ADD COLUMN observacoes text,ADD COLUMN criado_por uuid,ADD UNIQUE(empresa_id,obra_id,numero);
ALTER TABLE public.romaneios_itens ADD COLUMN id uuid DEFAULT gen_random_uuid(),ADD COLUMN sequencia integer,ADD COLUMN saida_producao_id uuid,ADD COLUMN codigo text,ADD COLUMN localizacao text,ADD COLUMN descricao text,ADD COLUMN medida text,ADD COLUMN unidade text,ADD COLUMN prazo_liberacao_saida_dias numeric,ADD COLUMN descricao_impressao_definida boolean,ADD COLUMN componente_id text,ADD COLUMN componente_nome text;
CREATE TABLE public.ew_romaneios_transferencia(id uuid DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,numero text,status text,criado_por uuid);
CREATE SCHEMA ew_romnum_interna;
CREATE TABLE ew_romnum_interna.pisos(empresa_id uuid,obra_id uuid PRIMARY KEY,piso bigint);
CREATE TABLE ew_romnum_interna.eventos(id uuid DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,usuario_id uuid,evento text,documento_id uuid,numero text,detalhes jsonb,criado_em timestamptz DEFAULT now());
CREATE SCHEMA ew_expedicao_interna;
-- Scenario is explicitly legacy, with no configured component revision.
CREATE TABLE ew_expedicao_interna.revisoes(id uuid PRIMARY KEY,empresa_id uuid,tipologia_id uuid,revisao integer,partes jsonb,UNIQUE(empresa_id,tipologia_id,revisao));
ALTER TABLE public.saidas_producao ADD COLUMN cancelado_por uuid,ADD COLUMN composicao_revisao_id uuid,ADD COLUMN componente_id text,ADD COLUMN equivalente_expedido numeric;
ALTER TABLE public.saidas_producao ADD COLUMN componente_nome text;
-- Real catalog functions, not a synthetic implementation.
CREATE OR REPLACE FUNCTION ew_expedicao_interna.estado_item(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE e public.esquadrias%rowtype; rev ew_expedicao_interna.revisoes%rowtype; vid uuid; ativos int; legados int; nrevs int;
 nlib bigint; mlib bigint; flib bigint; p jsonb; pid text; pq integer; peso integer;
 enviados bigint; saldo bigint; total bigint; completas bigint:=NULL; completas_env bigint:=NULL; eq numeric:=0; partes jsonb:='[]'::jsonb;
BEGIN
 SELECT * INTO e FROM public.esquadrias WHERE id=p_id;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT count(*),count(*) FILTER(WHERE composicao_revisao_id IS NULL),count(DISTINCT composicao_revisao_id)
 INTO ativos,legados,nrevs FROM public.saidas_producao WHERE esquadria_id=e.id AND cancelado_em IS NULL;
 IF nrevs>1 OR (legados>0 AND nrevs>0) THEN RAISE EXCEPTION 'Histórico incompatível de composições na esquadria %.',e.codigo;END IF;
 IF legados>0 THEN RETURN NULL; END IF;
 IF nrevs=1 THEN
  SELECT composicao_revisao_id INTO vid FROM public.saidas_producao WHERE esquadria_id=e.id AND cancelado_em IS NULL LIMIT 1;
  SELECT * INTO rev FROM ew_expedicao_interna.revisoes WHERE id=vid AND empresa_id=e.empresa_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Revisão histórica indisponível.'; END IF;
 ELSE
  -- Não reinterpretar faturamentos antigos sem saídas ativas.
  IF EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens i JOIN public.ew_obra_faturamentos h ON h.id=i.faturamento_id
   WHERE i.esquadria_id=e.id AND h.status='emitido') THEN RETURN NULL;END IF;
  SELECT * INTO rev FROM ew_expedicao_interna.revisoes WHERE empresa_id=e.empresa_id AND tipologia_id=e.tipologia_id ORDER BY revisao DESC LIMIT 1;
  IF NOT FOUND THEN RETURN NULL;END IF;
 END IF;
 SELECT coalesce(sum(quantidade) FILTER(WHERE tipo_componente IN ('completo','marco')),0),
        coalesce(sum(quantidade) FILTER(WHERE tipo_componente IN ('completo','folhas')),0)
 INTO mlib,flib FROM public.liberacoes_corte WHERE esquadria_id=e.id AND cancelado_em IS NULL;
 nlib:=least(mlib,flib,e.quantidade);
 FOR p IN SELECT value FROM jsonb_array_elements(rev.partes) LOOP
  pid:=p->>'id'; pq:=(p->>'quantidade')::integer;peso:=(p->>'peso')::integer;
  total:=nlib*pq;
  SELECT coalesce(sum(CASE WHEN tipo='completo' THEN quantidade::bigint*pq WHEN tipo='componente' AND componente_id=pid THEN quantidade ELSE 0 END),0)
   INTO enviados FROM public.saidas_producao WHERE esquadria_id=e.id AND cancelado_em IS NULL AND composicao_revisao_id=rev.id;
  IF enviados>total THEN RAISE EXCEPTION 'Saldo de componentes inconsistente na esquadria %.',e.codigo;END IF;
  saldo:=total-enviados;
  completas:=least(coalesce(completas,saldo/pq),saldo/pq);
  completas_env:=least(coalesce(completas_env,enviados/pq),enviados/pq);
  eq:=eq+enviados::numeric*peso/(10000::numeric*pq);
  partes:=partes||jsonb_build_array(p||jsonb_build_object('saldo',saldo,'enviado',enviados,'total',total));
 END LOOP;
 RETURN jsonb_build_object('esquadria_id',e.id,'revisao_id',rev.id,'revisao',rev.revisao,'partes',partes,'liberadas',nlib,
 'completas_disponiveis',completas,'completas_enviadas',completas_env,'equivalente_expedido',eq);
END;$function$
;
CREATE OR REPLACE FUNCTION ew_expedicao_interna.registrar_saida(p_id uuid, p_esquadria uuid, p_tipo text, p_qtd integer, p_data date, p_revisao uuid, p_componente text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e public.esquadrias%rowtype; est jsonb; p jsonb; eq numeric; nome text; u uuid:=auth.uid();
BEGIN
 SELECT * INTO e FROM public.esquadrias WHERE id=p_esquadria FOR UPDATE;
 IF NOT FOUND OR u IS NULL OR NOT public.ew_pode(e.empresa_id,'romaneios.emitir') OR NOT EXISTS(
 SELECT 1 FROM public.romaneios h WHERE h.id::text=pg_catalog.current_setting('ewgest.romaneio_emissao_id',true)
 AND h.empresa_id=e.empresa_id AND h.obra_id=e.obra_id AND h.criado_por=u AND h.status='emitido'
 AND h.criado_em=pg_catalog.transaction_timestamp()) THEN RAISE EXCEPTION 'Saída deve pertencer ao romaneio em emissão.';END IF;
 IF p_id IS NULL OR p_qtd NOT BETWEEN 1 AND 100000 OR p_data IS NULL OR p_data<date '2000-01-01' OR p_data>current_date
 OR p_revisao IS NULL OR p_tipo NOT IN ('completo','componente') THEN RAISE EXCEPTION 'Saída inválida.';END IF;
 IF EXISTS(SELECT 1 FROM public.liberacoes_corte l WHERE l.esquadria_id=e.id AND l.cancelado_em IS NULL)
  AND p_data<(SELECT min(data_liberacao) FROM public.liberacoes_corte WHERE esquadria_id=e.id AND cancelado_em IS NULL)
 THEN RAISE EXCEPTION 'Data de saída anterior à liberação.';END IF;
 -- Evita que uma nova revisão seja salva entre conferência e emissão.
 PERFORM 1 FROM public.tipologias WHERE id=e.tipologia_id AND empresa_id=e.empresa_id FOR SHARE;
 est:=ew_expedicao_interna.estado_item(e.id);
 IF est IS NULL OR (est->>'revisao_id')::uuid IS DISTINCT FROM p_revisao THEN RAISE EXCEPTION 'Composição alterada ou incompatível. Atualize o romaneio.';END IF;
 IF p_tipo='completo' THEN
  IF p_componente IS NOT NULL OR p_qtd>(est->>'completas_disponiveis')::bigint THEN RAISE EXCEPTION 'Saldo insuficiente de esquadrias completas.'; END IF;
  eq:=p_qtd; nome:='Esquadria completa';
 ELSE
  SELECT value INTO p FROM jsonb_array_elements(est->'partes') WHERE value->>'id'=p_componente;
  IF p IS NULL OR p_qtd>(p->>'saldo')::bigint THEN RAISE EXCEPTION 'Componente inválido ou saldo insuficiente.';END IF;
  eq:=p_qtd::numeric*(p->>'peso')::integer/(10000::numeric*(p->>'quantidade')::integer);nome:=p->>'nome';
 END IF;
 INSERT INTO public.saidas_producao(id,esquadria_id,tipo,quantidade,data_saida,usuario_id,composicao_revisao_id,componente_id,componente_nome,equivalente_expedido)
 VALUES(p_id,e.id,p_tipo,p_qtd,p_data,u,p_revisao,p_componente,nome,eq);
 RETURN jsonb_build_object('equivalente',eq,'nome',nome);
END;$function$
;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ew_expedicao_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ew_romnum_interna.codigo(n bigint) RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $f$
 SELECT 'RM'||lpad(n::text,greatest(3,length(n::text)),'0')
$f$;
CREATE FUNCTION ew_romnum_interna.travar(e uuid,o uuid) RETURNS void LANGUAGE plpgsql SET search_path='' AS $f$
BEGIN
 -- Falha rápida, em vez de esperar mantendo locks de estoque e criar deadlock.
 IF NOT pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('EW_ROMNUM|'||e::text||'|'||o::text,4627)) THEN
 RAISE EXCEPTION 'Numeração desta obra em uso. Tente novamente.' USING ERRCODE='55P03';END IF;
END;$f$;
CREATE FUNCTION ew_romnum_interna.proximo(e uuid,o uuid) RETURNS bigint LANGUAGE sql VOLATILE SET search_path='' AS $f$
 SELECT greatest(coalesce((SELECT piso FROM ew_romnum_interna.pisos WHERE empresa_id=e AND obra_id=o),1),1+coalesce(max(n),0))
 FROM (
 SELECT substring(numero from 3)::bigint n FROM public.romaneios WHERE empresa_id=e AND obra_id=o
 UNION ALL SELECT substring(numero from 3)::bigint FROM public.ew_romaneios_transferencia WHERE empresa_id=e AND obra_id=o AND status<>'AGRUPADO'
 ) d
$f$;
CREATE FUNCTION ew_romnum_interna.atribuir() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE n bigint; reutilizado boolean;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE id=NEW.obra_id AND empresa_id=NEW.empresa_id AND arquivada_em IS NULL) THEN RAISE EXCEPTION 'Obra indisponível para numeração.';END IF;
 PERFORM ew_romnum_interna.travar(NEW.empresa_id,NEW.obra_id);
 n:=ew_romnum_interna.proximo(NEW.empresa_id,NEW.obra_id);
 IF n>999999999 THEN RAISE EXCEPTION 'Limite de numeração atingido.';END IF;
 NEW.numero:=ew_romnum_interna.codigo(n);
 SELECT EXISTS(SELECT 1 FROM public.ew_romaneios_transferencia WHERE empresa_id=NEW.empresa_id AND obra_id=NEW.obra_id AND numero=NEW.numero AND status='AGRUPADO') INTO reutilizado;
 INSERT INTO ew_romnum_interna.eventos(empresa_id,obra_id,usuario_id,evento,documento_id,numero,detalhes)
 VALUES(NEW.empresa_id,NEW.obra_id,NEW.criado_por,CASE WHEN reutilizado THEN 'NUMERO_REUTILIZADO' ELSE 'NUMERO_ATRIBUIDO' END,NEW.id,NEW.numero,jsonb_build_object('tipo',TG_TABLE_NAME));
 RETURN NEW;
END;$f$;
CREATE FUNCTION ew_romnum_interna.proteger() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $f$
BEGIN
 IF NEW.numero IS DISTINCT FROM OLD.numero OR NEW.empresa_id IS DISTINCT FROM OLD.empresa_id OR NEW.obra_id IS DISTINCT FROM OLD.obra_id THEN RAISE EXCEPTION 'Identificação histórica do romaneio não pode ser alterada.';END IF;
 IF TG_TABLE_NAME='ew_romaneios_transferencia' THEN
  IF OLD.status='AGRUPADO' AND NEW.status<>'AGRUPADO' THEN RAISE EXCEPTION 'Rascunho agrupado não pode ser reativado.';END IF;
  IF NEW.status='AGRUPADO' AND OLD.status<>'AGRUPADO' THEN
   IF OLD.status<>'RASCUNHO' THEN RAISE EXCEPTION 'Somente rascunhos podem liberar número.';END IF;
   PERFORM ew_romnum_interna.travar(NEW.empresa_id,NEW.obra_id);
  END IF;
 END IF;
 RETURN NEW;
END;$f$;
CREATE TRIGGER ew_romnum_atribuir BEFORE INSERT ON public.romaneios FOR EACH ROW EXECUTE FUNCTION ew_romnum_interna.atribuir();
CREATE TRIGGER ew_romnum_atribuir BEFORE INSERT ON public.ew_romaneios_transferencia FOR EACH ROW EXECUTE FUNCTION ew_romnum_interna.atribuir();
CREATE TRIGGER ew_romnum_proteger BEFORE UPDATE ON public.romaneios FOR EACH ROW EXECUTE FUNCTION ew_romnum_interna.proteger();
CREATE TRIGGER ew_romnum_proteger BEFORE UPDATE ON public.ew_romaneios_transferencia FOR EACH ROW EXECUTE FUNCTION ew_romnum_interna.proteger();


\ir ../database/test_support/20261128_piloto_registrar_saida_producao.sql
CREATE OR REPLACE FUNCTION public.emitir_romaneio_com_saidas(p_chave_operacao uuid, p_obra_id uuid, p_data_saida date, p_motorista text, p_placa text, p_observacoes text, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid:=auth.uid(); v_work public.obras%rowtype; v_rom public.romaneios%rowtype;
 v_item public.esquadrias%rowtype; v_line jsonb; v_num integer:=0;
 v_id uuid; v_ship uuid; v_qty integer; v_per integer; v_kind text;
 v_previous integer; v_factory text; v_mean numeric(8,2); v_tipo_saida text;
 v_total integer:=0; v_area numeric(14,3); v_desc text; v_code text;
 v_location text; v_measure text; v_unit text; v_desc_definida boolean;
 v_var uuid;v_length integer;v_local text;v_available numeric;v_material_tipo text;
 v_cor text;v_perfil_peso numeric;v_ri_id uuid;v_movimento_id uuid;v_peso_total numeric;
 v_rev uuid;v_comp text;v_comp_nome text;v_equiv numeric;v_comp_result jsonb;
BEGIN
 PERFORM public.ew_exigir_permissao('romaneios.emitir');
  PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_chave_operacao IS NULL OR p_obra_id IS NULL THEN
  RAISE EXCEPTION 'Faça login e informe a obra e a operação.';
 END IF;
 SELECT * INTO v_work FROM public.obras WHERE id=p_obra_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Obra inexistente.'; END IF;
 IF v_work.arquivada_em IS NOT NULL THEN RAISE EXCEPTION 'Obra arquivada não pode emitir romaneio.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue WHERE ue.usuario_id=v_uid
    AND ue.empresa_id=v_work.empresa_id AND public.ew_pode(v_work.empresa_id,'romaneios.emitir')
    AND EXISTS(SELECT 1 FROM public.usuarios_login ul
      WHERE ul.usuario_id=v_uid AND ul.empresa_id=ue.empresa_id
      AND ul.ativo AND ul.perfil=ue.perfil)) THEN
   RAISE EXCEPTION 'Sem permissão para emitir romaneios desta obra.';
 END IF;
 IF p_data_saida IS NULL OR p_data_saida<'2000-01-01'::date OR p_data_saida>current_date THEN
   RAISE EXCEPTION 'Data do romaneio inválida ou futura.';
 END IF;
 IF length(btrim(coalesce(p_motorista,''))) NOT BETWEEN 2 AND 140
    OR length(btrim(coalesce(p_placa,''))) NOT BETWEEN 5 AND 12 THEN
   RAISE EXCEPTION 'Informe motorista e placa válidos.';
 END IF;
 IF length(coalesce(p_observacoes,''))>1000 THEN RAISE EXCEPTION 'Observações muito extensas.'; END IF;
 IF p_itens IS NULL OR jsonb_typeof(p_itens)<>'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 60 THEN
   RAISE EXCEPTION 'Informe de 1 a 60 itens para o romaneio.';
 END IF;
 -- Idempotência da emissão inteira, incluindo todas as saídas.
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_chave_operacao::text));
 SELECT * INTO v_rom FROM public.romaneios WHERE chave_operacao=p_chave_operacao;
 IF FOUND THEN
  IF v_rom.empresa_id<>v_work.empresa_id OR v_rom.obra_id<>p_obra_id THEN
    RAISE EXCEPTION 'Chave de emissão já usada em outra obra.';
  END IF;
  RETURN pg_catalog.jsonb_build_object('id',v_rom.id,'numero',v_rom.numero,'repetido',true);
 END IF;
 -- O trigger de numeração usa a trava transacional compartilhada por obra.
 INSERT INTO public.romaneios(empresa_id,obra_id,chave_operacao,data_saida,motorista,placa,observacoes,criado_por)
 VALUES(v_work.empresa_id,p_obra_id,p_chave_operacao,p_data_saida,btrim(p_motorista),upper(btrim(p_placa)),
   coalesce(p_observacoes,''),v_uid)
 RETURNING * INTO v_rom;
 -- Contexto transacional emitido apenas após validar empresa, papel e itens.
 PERFORM pg_catalog.set_config('ewgest.romaneio_emissao_id',v_rom.id::text,true);
 FOR v_line IN SELECT value FROM pg_catalog.jsonb_array_elements(p_itens) LOOP
   v_num:=v_num+1;
   IF pg_catalog.jsonb_typeof(v_line)<>'object' THEN RAISE EXCEPTION 'Item % inválido.',v_num; END IF;
   v_kind:=v_line->>'natureza';
   IF v_kind NOT IN ('esquadria','material') OR v_kind IS NULL THEN
    RAISE EXCEPTION 'Item % precisa ser esquadria ou material.',v_num;
   END IF;
   BEGIN v_qty:=(v_line->>'quantidade')::integer;
   EXCEPTION WHEN others THEN RAISE EXCEPTION 'Quantidade do item % inválida.',v_num; END;
   IF v_qty NOT BETWEEN 1 AND 100000 THEN RAISE EXCEPTION 'Quantidade inválida no item %.',v_num; END IF;
   v_desc:=btrim(coalesce(v_line->>'descricao',''));
   v_code:=btrim(coalesce(v_line->>'codigo',''));
   v_location:=btrim(coalesce(v_line->>'localizacao',''));
   v_measure:=btrim(coalesce(v_line->>'medida',''));
   v_unit:=upper(btrim(coalesce(v_line->>'unidade','UNID.')));
   IF length(v_unit) NOT BETWEEN 1 AND 12 OR length(v_desc)>350 OR length(v_code)>60
      OR length(v_location)>120 OR length(v_measure)>100 THEN
     RAISE EXCEPTION 'Dados extensos ou unidade inválida no item %.',v_num;
   END IF;
   v_factory:=NULL;v_mean:=NULL;v_id:=NULL;v_ship:=NULL;v_desc_definida:=false;
   v_rev:=NULL;v_comp:=NULL;v_comp_nome:=NULL;v_equiv:=NULL;
   IF v_kind='esquadria' THEN
     v_tipo_saida:=coalesce(nullif(v_line->>'tipo_saida',''),'completo');
     v_rev:=nullif(v_line->>'composicao_revisao_id','')::uuid;
     v_comp:=nullif(v_line->>'componente_id','');
     IF v_tipo_saida NOT IN ('completo','marco','folha','componente') OR
        (v_tipo_saida='componente' AND (v_rev IS NULL OR v_comp IS NULL)) OR
        (v_rev IS NOT NULL AND v_tipo_saida NOT IN ('completo','componente')) OR
        (v_tipo_saida<>'componente' AND v_comp IS NOT NULL) THEN
       RAISE EXCEPTION 'Tipo de saída inválido no item %.',v_num;
     END IF;
     IF NULLIF(v_line->>'esquadria_id','') IS NULL THEN
       RAISE EXCEPTION 'Selecione a esquadria no item %.',v_num;
     END IF;
     v_id:=(v_line->>'esquadria_id')::uuid;
     IF EXISTS(SELECT 1 FROM public.romaneios_itens
       WHERE romaneio_id=v_rom.id AND esquadria_id=v_id AND tipo_saida=v_tipo_saida AND componente_id IS NOT DISTINCT FROM v_comp) THEN
       RAISE EXCEPTION 'Componente da esquadria repetido neste romaneio (item %).',v_num;
     END IF;
     SELECT * INTO v_item FROM public.esquadrias WHERE id=v_id FOR UPDATE;
     IF NOT FOUND OR v_item.obra_id<>p_obra_id OR v_item.empresa_id<>v_work.empresa_id THEN
       RAISE EXCEPTION 'Esquadria do item % não pertence a esta obra.',v_num;
     END IF;
     BEGIN v_per:=(v_line->>'folhas_por_unidade')::integer;
     EXCEPTION WHEN others THEN RAISE EXCEPTION 'Confirme as folhas por unidade do item %.',v_num; END;
     -- Esquadria completa não precisa de folhas por unidade.
     -- O registrador resolve eventual composição já cadastrada.
     IF v_rev IS NULL AND ((v_per IS NOT NULL AND v_per NOT BETWEEN 1 AND 12)
       OR (v_tipo_saida<>'completo' AND v_per IS NULL)) THEN
       RAISE EXCEPTION 'Confirme folhas por unidade somente para saída de marco/folha (item %).',v_num;
     END IF;
     v_ship:=gen_random_uuid();
     IF v_rev IS NOT NULL THEN
       v_comp_result:=ew_expedicao_interna.registrar_saida(v_ship,v_id,v_tipo_saida,v_qty,p_data_saida,v_rev,v_comp);
       v_equiv:=(v_comp_result->>'equivalente')::numeric;v_comp_nome:=v_comp_result->>'nome';
     ELSE
       PERFORM public.registrar_saida_producao(v_ship,v_id,v_tipo_saida,v_qty,p_data_saida,v_per);
     END IF;
     v_code:=v_item.codigo;
     v_location:=coalesce(v_item.localizacao,'');
     v_desc:=case v_tipo_saida when 'marco' then 'MARCO — '
             when 'folha' then 'FOLHA — ' when 'componente' then v_comp_nome||' — ' else '' end ||
             coalesce(v_item.descricao,'Esquadria '||v_item.codigo);
     IF v_line ? 'descricao_romaneio' THEN
       IF jsonb_typeof(v_line->'descricao_romaneio')<>'string' THEN
         RAISE EXCEPTION 'Descrição do romaneio deve ser texto no item %.',v_num;
       END IF;
       v_desc:=btrim(v_line->>'descricao_romaneio');
       IF length(v_desc) NOT BETWEEN 2 AND 350 THEN
         RAISE EXCEPTION 'Descrição do romaneio precisa ter entre 2 e 350 caracteres (item %).',v_num;
       END IF;
       v_desc_definida:=true;
     END IF;
     v_measure:=to_char(v_item.largura_mm,'FM99999990D00')||' x '||
                  to_char(v_item.altura_mm,'FM99999990D00')||' mm';
     v_unit:='UNID.';
     SELECT CASE WHEN count(*)=count(fabrica) AND count(DISTINCT fabrica)=1
         THEN min(fabrica) ELSE NULL END INTO v_factory
       FROM public.liberacoes_corte WHERE esquadria_id=v_id;
     IF v_tipo_saida='completo' AND v_rev IS NULL AND v_factory IS NOT NULL AND NOT EXISTS(
       SELECT 1 FROM public.saidas_producao h
       WHERE h.esquadria_id=v_id AND h.tipo IN ('marco','folha')
     ) THEN
       SELECT coalesce(sum(s.quantidade),0)::integer INTO v_previous
       FROM public.saidas_producao s WHERE s.esquadria_id=v_id
         AND s.tipo='completo' AND s.cancelado_em IS NULL AND s.id<>v_ship;
       WITH lotes AS (
         SELECT data_liberacao,quantidade,
          (sum(quantidade) OVER(ORDER BY data_liberacao,id)-quantidade)::integer AS inicio,
          (sum(quantidade) OVER(ORDER BY data_liberacao,id))::integer AS fim
         FROM public.liberacoes_corte WHERE esquadria_id=v_id
       ), partes AS (
        SELECT greatest(0,least(fim,v_previous+v_qty)-greatest(inicio,v_previous)) as qtd,
        p_data_saida-data_liberacao as dias FROM lotes
       )
       SELECT CASE WHEN sum(qtd)=v_qty AND min(dias)>=0
         THEN round(sum(qtd*dias)::numeric/v_qty,2) ELSE NULL END
       INTO v_mean FROM partes WHERE qtd>0;
     END IF;
     v_area:=CASE WHEN v_rev IS NOT NULL THEN round(v_item.largura_mm::numeric*v_item.altura_mm::numeric*v_equiv/1000000,3)
       ELSE case v_tipo_saida
       when 'completo' then
         round((v_item.largura_mm*v_item.altura_mm*v_qty/1000000.0)::numeric,3)
       when 'marco' then
         round((v_item.largura_mm*v_item.altura_mm*v_qty/2000000.0)::numeric,3)
       when 'folha' then
         round((v_item.largura_mm*v_item.altura_mm*v_qty/(2000000.0*v_per))::numeric,3)
       else null end END;
   ELSE
     -- A baixa de material é atribuição do almoxarife ou ADM.
     IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
       JOIN public.usuarios_login ul ON ul.empresa_id=ue.empresa_id AND ul.usuario_id=ue.usuario_id
       WHERE ue.usuario_id=v_uid AND ue.empresa_id=v_work.empresa_id
         AND public.ew_pode(v_work.empresa_id,'estoque.baixar')
         AND ul.perfil=ue.perfil AND ul.ativo AND ul.excluido_em IS NULL)
       THEN RAISE EXCEPTION 'Somente ADM ou almoxarife pode expedir materiais físicos do estoque.';END IF;
     -- Material avulso NÃO é texto livre: exige estoque real identificado.
     v_tipo_saida:=NULL;
     IF v_line->>'variacao_id' IS NULL OR v_line->>'local_estoque' IS NULL
       THEN RAISE EXCEPTION 'Material % deve ser escolhido do estoque da obra.',v_num; END IF;
     v_var:=(v_line->>'variacao_id')::uuid;
     v_length:=nullif(v_line->>'comprimento_mm','')::integer;
     v_local:=upper(btrim(v_line->>'local_estoque'));
     SELECT v.tipo,coalesce(p.codigo,a.codigo),coalesce(p.descricao,a.descricao),
       coalesce(nullif(v.cor,''),nullif(v.acabamento,''),''),p.peso_kg_m
       INTO v_material_tipo,v_code,v_desc,v_cor,v_perfil_peso
     FROM public.ew_materiais_variacoes v
      LEFT JOIN public.ew_perfis p ON p.id=v.perfil_id
      LEFT JOIN public.ew_acessorios a ON a.id=v.acessorio_id
     WHERE v.id=v_var AND v.empresa_id=v_work.empresa_id AND v.ativo;
     IF v_material_tipo IS NULL OR v_code IS NULL OR v_desc IS NULL THEN
       RAISE EXCEPTION 'Item % não está cadastrado como material ativo da empresa.',v_num;END IF;
     IF (v_material_tipo='perfil' AND (v_unit<>'BARRA' OR v_length NOT BETWEEN 100 AND 20000))
       OR (v_material_tipo='acessorio' AND (v_length IS NOT NULL OR v_unit NOT IN
        ('PC','PR','CJ','MT','KG','UN'))) OR v_material_tipo NOT IN ('perfil','acessorio')
       THEN RAISE EXCEPTION 'Unidade e comprimento incompatíveis com o material %.',v_num;END IF;
     IF NOT EXISTS(SELECT 1 FROM public.ew_estoques_locais l WHERE l.empresa_id=v_work.empresa_id
       AND l.obra_id=p_obra_id AND l.excluido_em IS NULL)
       THEN RAISE EXCEPTION 'Estoque da obra inativo. Não é possível expedir material.';END IF;
     IF NOT EXISTS(SELECT 1 FROM public.ew_locais_fisicos l WHERE l.empresa_id=v_work.empresa_id
       AND l.nome=v_local AND l.ativo)
       THEN RAISE EXCEPTION 'Galpão de origem do material % não está ativo.',v_num;END IF;
     PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
       p_obra_id::text||'|'||v_var::text||'|'||coalesce(v_length::text,'-')||'|'||v_unit,34777));
     SELECT coalesce(sum(m.quantidade_delta),0) INTO v_available
     FROM public.ew_estoque_obras_movimentos m
     WHERE m.empresa_id=v_work.empresa_id AND m.obra_id=p_obra_id
      AND m.variacao_id=v_var AND m.comprimento_mm IS NOT DISTINCT FROM v_length
      AND m.unidade=v_unit AND m.local_estoque=v_local;
     IF v_available<v_qty THEN
       RAISE EXCEPTION 'Item % sem saldo no galpão %. Disponível: % %, solicitado: % %.',
         v_num,v_local,v_available,v_unit,v_qty,v_unit;END IF;
     v_location:=v_local;
     v_measure:=CASE WHEN v_length IS NULL THEN '' ELSE v_length::text||' mm' END;
     v_desc:=v_desc||CASE WHEN v_cor<>'' THEN ' · '||v_cor ELSE '' END;
     v_area:=NULL;
   END IF;
   INSERT INTO public.romaneios_itens(romaneio_id,sequencia,natureza,esquadria_id,saida_producao_id,
    codigo,localizacao,descricao,medida,quantidade,unidade,area_m2,fabrica,prazo_liberacao_saida_dias,tipo_saida,descricao_impressao_definida,composicao_revisao_id,componente_id,componente_nome,equivalente_expedido)
   VALUES(v_rom.id,v_num,v_kind,v_id,v_ship,v_code,v_location,v_desc,v_measure,v_qty,v_unit,v_area,v_factory,v_mean,v_tipo_saida,v_desc_definida,v_rev,v_comp,v_comp_nome,v_equiv)
   RETURNING id INTO v_ri_id;
   IF v_kind='material' THEN
     INSERT INTO public.ew_estoque_obras_movimentos
      (empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,origem,
       operacao_id,observacao,usuario_id,local_estoque)
     VALUES(v_work.empresa_id,p_obra_id,v_var,v_length,v_unit,-v_qty,'SAIDA_OBRA',
       gen_random_uuid(),'Saída direta para obra no romaneio '||v_rom.numero,v_uid,v_local)
     RETURNING id INTO v_movimento_id;
     v_peso_total:=CASE WHEN v_material_tipo='perfil' AND v_perfil_peso>0
      THEN round(v_qty*v_length/1000.0*v_perfil_peso,6) ELSE NULL END;
     INSERT INTO public.ew_romaneios_materiais_saidas
      (empresa_id,obra_id,romaneio_id,romaneio_item_id,movimento_id,variacao_id,
       comprimento_mm,unidade,quantidade,local_estoque,peso_kg,criado_por)
     VALUES(v_work.empresa_id,p_obra_id,v_rom.id,v_ri_id,v_movimento_id,v_var,
       v_length,v_unit,v_qty,v_local,v_peso_total,v_uid);
   END IF;
   v_total:=v_total+v_qty;
 END LOOP;
 RETURN pg_catalog.jsonb_build_object('id',v_rom.id,'numero',v_rom.numero,
    'repetido',false,'itens',v_num,'quantidade_total',v_total);
END;$function$;

REVOKE ALL ON FUNCTION public.emitir_romaneio_com_saidas(uuid,uuid,date,text,text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Cancelamento real, definição do catálogo de restauração; apenas CI descartável.

ALTER TABLE public.romaneios ADD COLUMN cancelado_por uuid,ADD COLUMN motivo_cancelamento text;
CREATE TABLE public.ew_romaneios_materiais_saidas(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,romaneio_id uuid,romaneio_item_id uuid,movimento_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade numeric,local_estoque text,peso_kg numeric,criado_por uuid,estorno_movimento_id uuid);
CREATE OR REPLACE FUNCTION public.cancelar_romaneio_com_estorno(p_romaneio_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid:=auth.uid();
 v_header public.romaneios%rowtype;
 v_expected integer;v_updated integer;v_materal record;v_movimento uuid;v_materiais integer:=0;
 v_motivo text:=btrim(coalesce(p_motivo,''));
BEGIN
 PERFORM public.ew_exigir_permissao('romaneios.cancelar');
  PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_romaneio_id IS NULL THEN RAISE EXCEPTION 'Entre no EWGEST e escolha um romaneio.'; END IF;
 IF length(v_motivo) NOT BETWEEN 10 AND 400 THEN
  RAISE EXCEPTION 'Informe um motivo de cancelamento com 10 a 400 caracteres.';
 END IF;
 SELECT * INTO v_header FROM public.romaneios WHERE id=p_romaneio_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio não encontrado.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
  WHERE ue.empresa_id=v_header.empresa_id AND ue.usuario_id=v_uid AND public.ew_pode(v_header.empresa_id,'romaneios.cancelar')) THEN
   RAISE EXCEPTION 'Apenas um administrador pode cancelar romaneios.';
 END IF;
 IF v_header.status='cancelado' THEN RAISE EXCEPTION 'Este romaneio já foi cancelado.'; END IF;
 -- Mesmos bloqueios de esquadria usados pelo registrador de saídas.
 PERFORM 1 FROM public.esquadrias e
 JOIN public.romaneios_itens ri ON ri.esquadria_id=e.id
 WHERE ri.romaneio_id=p_romaneio_id
 ORDER BY e.id FOR UPDATE OF e;
 -- A composição não pode perder lastro para faturamentos ativos.
 IF EXISTS(SELECT 1 FROM public.romaneios_itens ri JOIN public.ew_obra_faturamentos_itens fi ON fi.esquadria_id=ri.esquadria_id
 JOIN public.ew_obra_faturamentos f ON f.id=fi.faturamento_id
 WHERE ri.romaneio_id=p_romaneio_id AND ri.composicao_revisao_id IS NOT NULL AND f.status='emitido')
 THEN RAISE EXCEPTION 'Estorne os faturamentos ativos das esquadrias deste romaneio antes de cancelar a expedição por componentes.'; END IF;
 SELECT count(*) INTO v_expected FROM public.romaneios_itens ri
 WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria';
 IF EXISTS(
  SELECT 1 FROM public.romaneios_itens ri
  LEFT JOIN public.saidas_producao s ON s.id=ri.saida_producao_id
  WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
    AND (s.id IS NULL OR s.cancelado_em IS NOT NULL OR s.esquadria_id IS DISTINCT FROM ri.esquadria_id
      OR s.tipo IS DISTINCT FROM ri.tipo_saida OR s.quantidade IS DISTINCT FROM ri.quantidade
      OR s.composicao_revisao_id IS DISTINCT FROM ri.composicao_revisao_id OR s.componente_id IS DISTINCT FROM ri.componente_id OR s.equivalente_expedido IS DISTINCT FROM ri.equivalente_expedido)
 ) THEN RAISE EXCEPTION 'Os movimentos não coincidem com o romaneio. Solicite revisão técnica antes do estorno.'; END IF;
 UPDATE public.saidas_producao s
 SET cancelado_em=now(),cancelado_por=v_uid
 WHERE s.id IN (
  SELECT ri.saida_producao_id FROM public.romaneios_itens ri
  WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
 ) AND s.cancelado_em IS NULL;
 GET DIAGNOSTICS v_updated=ROW_COUNT;
 IF v_updated<>v_expected THEN RAISE EXCEPTION 'Estorno incompleto. Nenhum registro foi alterado.'; END IF;
 -- A devolução física deve ser confirmada na interface antes de cancelar.
 -- O estoque é recomposto com um movimento de ESTORNO rastreável, não com DELETE.
 FOR v_materal IN
   SELECT x.id AS vinculo_id,m.id AS mov_id,m.empresa_id,m.obra_id,m.variacao_id,
    m.comprimento_mm,m.unidade,m.quantidade_delta,m.local_estoque,m.origem,x.estorno_movimento_id
   FROM public.ew_romaneios_materiais_saidas x
   JOIN public.ew_estoque_obras_movimentos m ON m.id=x.movimento_id
   WHERE x.romaneio_id=p_romaneio_id ORDER BY x.id FOR UPDATE OF x
 LOOP
   IF v_materal.origem<>'SAIDA_OBRA' OR v_materal.quantidade_delta>=0
     OR v_materal.estorno_movimento_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m
       WHERE m.estorno_de_id=v_materal.mov_id)
     THEN RAISE EXCEPTION 'Material do romaneio já estornado ou inconsistente. Cancelamento suspenso.';END IF;
   PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_materal.obra_id::text||'|'||v_materal.variacao_id::text||'|'||
    coalesce(v_materal.comprimento_mm::text,'-')||'|'||v_materal.unidade,34777));
   INSERT INTO public.ew_estoque_obras_movimentos
     (empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
      origem,operacao_id,observacao,usuario_id,local_estoque,estorno_de_id)
   VALUES(v_materal.empresa_id,v_materal.obra_id,v_materal.variacao_id,
      v_materal.comprimento_mm,v_materal.unidade,-v_materal.quantidade_delta,
      'ESTORNO',gen_random_uuid(),'Devolução física confirmada no cancelamento de romaneio '||
      v_header.numero||'. Motivo: '||v_motivo,v_uid,v_materal.local_estoque,v_materal.mov_id)
   RETURNING id INTO v_movimento;
   UPDATE public.ew_romaneios_materiais_saidas
     SET estorno_movimento_id=v_movimento WHERE id=v_materal.vinculo_id;
   v_materiais:=v_materiais+1;
 END LOOP;
 UPDATE public.romaneios SET status='cancelado',cancelado_em=now(),
  cancelado_por=v_uid,motivo_cancelamento=v_motivo WHERE id=p_romaneio_id;
 RETURN pg_catalog.jsonb_build_object('id',p_romaneio_id,'numero',v_header.numero,
  'status','cancelado','saidas_estornadas',v_updated,'materiais_devolvidos',v_materiais,
  'historico_preservado',true);
END;$function$
;
REVOKE ALL ON FUNCTION public.cancelar_romaneio_com_estorno(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- Candidato exclusivo CI: apropriação integral de título de serviço de instalação.
-- Não altera caixa, estoque, classificação, flags ou documentos originais.
CREATE TABLE ew_financeiro_interna.instalacao_apropriacoes(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,titulo_id uuid NOT NULL,obra_id uuid NOT NULL,
 operacao_id uuid NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),versao_classificacao integer NOT NULL,
 competencia date NOT NULL,motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_operacao_id uuid,estorno_motivo text,
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),
 UNIQUE(empresa_id,operacao_id),UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_operacao_id IS NULL AND estorno_motivo IS NULL) OR
 (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_operacao_id IS NOT NULL AND estorno_motivo IS NOT NULL))
);
CREATE UNIQUE INDEX instalacao_titulo_ativo ON ew_financeiro_interna.instalacao_apropriacoes(empresa_id,titulo_id) WHERE estornado_em IS NULL;
ALTER TABLE ew_financeiro_interna.instalacao_apropriacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.instalacao_apropriacoes FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ew_instalacao_apropriar(p_empresa uuid,p_titulo uuid,p_obra uuid,p_op uuid,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;a ew_financeiro_interna.instalacao_apropriacoes%ROWTYPE;c record;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,true,false);
 IF auth.uid() IS NULL OR p_op IS NULL OR p_titulo IS NULL OR p_obra IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Dados de apropriação inválidos';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa::text||'|INSTALACAO|'||p_op::text,0));
 SELECT * INTO a FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=p_empresa AND operacao_id=p_op;
 IF FOUND THEN
 IF a.titulo_id IS DISTINCT FROM p_titulo OR a.obra_id IS DISTINCT FROM p_obra OR a.motivo IS DISTINCT FROM btrim(p_motivo) OR a.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada';END IF;
 RETURN jsonb_build_object('id',a.id,'repetido',true);END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa AND id=p_titulo FOR UPDATE;
 IF NOT FOUND OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL' OR t.cancelado_em IS NOT NULL OR t.valor_centavos<=0 THEN RAISE EXCEPTION 'Título de serviço indisponível';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa AND titulo_id=p_titulo;
 IF NOT FOUND OR c.classe IS DISTINCT FROM 'CUSTO_SERVICOS' THEN RAISE EXCEPTION 'Classifique o serviço antes de apropriar';END IF;
 PERFORM 1 FROM public.obras WHERE empresa_id=p_empresa AND id=p_obra AND arquivada_em IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Obra indisponível';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=p_empresa AND titulo_id=p_titulo AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já apropriado';END IF;
 INSERT INTO ew_financeiro_interna.instalacao_apropriacoes(empresa_id,titulo_id,obra_id,operacao_id,valor_centavos,versao_classificacao,competencia,motivo,criado_por)
 VALUES(p_empresa,p_titulo,p_obra,p_op,t.valor_centavos,c.versao,t.competencia,btrim(p_motivo),auth.uid()) RETURNING * INTO a;
 RETURN jsonb_build_object('id',a.id,'repetido',false);
END $fn$;
CREATE FUNCTION public.ew_instalacao_estornar(p_empresa uuid,p_id uuid,p_op uuid,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE a ew_financeiro_interna.instalacao_apropriacoes%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,false,true);
 IF auth.uid() IS NULL OR p_op IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Dados de estorno inválidos';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa::text||'|INSTALACAO_ESTORNO|'||p_op::text,0));
 SELECT * INTO a FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=p_empresa AND estorno_operacao_id=p_op;
 IF FOUND THEN IF a.id IS DISTINCT FROM p_id OR a.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada';END IF;RETURN jsonb_build_object('id',a.id,'repetido',true);END IF;
 UPDATE ew_financeiro_interna.instalacao_apropriacoes SET estornado_em=now(),estornado_por=auth.uid(),estorno_operacao_id=p_op,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa AND id=p_id AND lote_id IS NULL AND estornado_em IS NULL RETURNING * INTO a;
 IF NOT FOUND THEN RAISE EXCEPTION 'Apropriação ativa indisponível';END IF;
 RETURN jsonb_build_object('id',a.id,'repetido',false);
END $fn$;
CREATE FUNCTION public.ew_instalacao_consultar(p_empresa uuid,p_obra uuid,p_inicio date,p_fim date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,false,false);
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa AND id=p_obra) OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Obra ou período indisponível';END IF;
 SELECT jsonb_build_object('centavos',coalesce(sum(a.valor_centavos) FILTER(WHERE t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.valor_centavos=(SELECT sum(z.valor_centavos) FROM ew_financeiro_interna.instalacao_apropriacoes z WHERE z.empresa_id=a.empresa_id AND z.titulo_id=a.titulo_id AND z.estornado_em IS NULL) AND t.competencia=a.competencia AND c.classe='CUSTO_SERVICOS' AND c.versao=a.versao_classificacao),0),
 'pendentes',count(*) FILTER(WHERE NOT coalesce(t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.valor_centavos=(SELECT sum(z.valor_centavos) FROM ew_financeiro_interna.instalacao_apropriacoes z WHERE z.empresa_id=a.empresa_id AND z.titulo_id=a.titulo_id AND z.estornado_em IS NULL) AND t.competencia=a.competencia AND c.classe='CUSTO_SERVICOS' AND c.versao=a.versao_classificacao,false))) INTO r
 FROM ew_financeiro_interna.instalacao_apropriacoes a JOIN ew_financeiro_interna.titulos t ON t.empresa_id=a.empresa_id AND t.id=a.titulo_id LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=a.empresa_id AND c.titulo_id=a.titulo_id
 WHERE a.empresa_id=p_empresa AND a.obra_id=p_obra AND a.estornado_em IS NULL AND a.competencia BETWEEN p_inicio AND p_fim;
 RETURN r;
END $fn$;
REVOKE ALL ON FUNCTION public.ew_instalacao_apropriar(uuid,uuid,uuid,uuid,text),public.ew_instalacao_estornar(uuid,uuid,uuid,text),public.ew_instalacao_consultar(uuid,uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- Rateio integral atômico: um título, um lote, N obras; mantém a DRE original.
ALTER TABLE ew_financeiro_interna.instalacao_apropriacoes ADD COLUMN lote_id uuid;
DROP INDEX ew_financeiro_interna.instalacao_titulo_ativo;
CREATE UNIQUE INDEX instalacao_titulo_obra_ativo ON ew_financeiro_interna.instalacao_apropriacoes(empresa_id,titulo_id,obra_id) WHERE estornado_em IS NULL;
CREATE TABLE ew_financeiro_interna.instalacao_lotes(
 empresa_id uuid NOT NULL,titulo_id uuid NOT NULL,id uuid NOT NULL,linhas jsonb NOT NULL,motivo text NOT NULL,criado_por uuid NOT NULL,criado_em timestamptz DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_op uuid,estorno_motivo text,PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,estorno_op),
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id));
ALTER TABLE ew_financeiro_interna.instalacao_lotes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.instalacao_lotes FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ew_instalacao_ratear(p_empresa uuid,p_titulo uuid,p_op uuid,p_linhas jsonb,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;l ew_financeiro_interna.instalacao_lotes%ROWTYPE;c record;x record;v_normal jsonb;v_total numeric;v_n int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,true,false);
 IF auth.uid() IS NULL OR p_op IS NULL OR p_titulo IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 OR jsonb_typeof(p_linhas) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Dados de rateio inválidos';END IF;
 IF jsonb_array_length(p_linhas) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Informe entre 2 e 100 obras';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_linhas) j WHERE jsonb_typeof(j) IS DISTINCT FROM 'object' OR jsonb_typeof(j->'centavos') IS DISTINCT FROM 'number' OR coalesce(j->>'centavos','') !~ '^[0-9]+$' OR coalesce(j->>'obra_id','')='') THEN RAISE EXCEPTION 'Linha inválida';END IF;
 SELECT jsonb_agg(jsonb_build_object('obra_id',obra_id,'centavos',centavos) ORDER BY obra_id),sum(centavos),count(DISTINCT obra_id) INTO v_normal,v_total,v_n FROM jsonb_to_recordset(p_linhas) AS z(obra_id uuid,centavos bigint);
 IF v_n<>jsonb_array_length(p_linhas) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v_normal) AS z(obra_id uuid,centavos bigint) WHERE centavos<=0) THEN RAISE EXCEPTION 'Obras duplicadas ou valor inválido';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa::text||'|INSTALACAO_LOTE|'||p_op::text,0));
 SELECT * INTO l FROM ew_financeiro_interna.instalacao_lotes WHERE empresa_id=p_empresa AND id=p_op;
 IF FOUND THEN IF l.titulo_id IS DISTINCT FROM p_titulo OR l.linhas IS DISTINCT FROM v_normal OR l.motivo IS DISTINCT FROM btrim(p_motivo) OR l.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada';END IF;RETURN jsonb_build_object('id',l.id,'repetido',true);END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa AND id=p_titulo FOR UPDATE;
 IF NOT FOUND OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL' OR t.cancelado_em IS NOT NULL OR t.valor_centavos IS DISTINCT FROM v_total THEN RAISE EXCEPTION 'Título indisponível ou rateio não fecha';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa AND titulo_id=p_titulo;
 IF NOT FOUND OR c.classe IS DISTINCT FROM 'CUSTO_SERVICOS' THEN RAISE EXCEPTION 'Classifique o serviço antes de apropriar';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=p_empresa AND titulo_id=p_titulo AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já apropriado';END IF;
 FOR x IN SELECT * FROM jsonb_to_recordset(v_normal) AS z(obra_id uuid,centavos bigint) ORDER BY obra_id LOOP
 PERFORM 1 FROM public.obras WHERE empresa_id=p_empresa AND id=x.obra_id AND arquivada_em IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Obra indisponível';END IF;
 END LOOP;
 INSERT INTO ew_financeiro_interna.instalacao_lotes(empresa_id,titulo_id,id,linhas,motivo,criado_por) VALUES(p_empresa,p_titulo,p_op,v_normal,btrim(p_motivo),auth.uid());
 INSERT INTO ew_financeiro_interna.instalacao_apropriacoes(empresa_id,titulo_id,obra_id,operacao_id,valor_centavos,versao_classificacao,competencia,motivo,criado_por,lote_id)
 SELECT p_empresa,p_titulo,obra_id,gen_random_uuid(),centavos,c.versao,t.competencia,btrim(p_motivo),auth.uid(),p_op FROM jsonb_to_recordset(v_normal) AS z(obra_id uuid,centavos bigint);
 RETURN jsonb_build_object('id',p_op,'repetido',false);
END $fn$;
CREATE FUNCTION public.ew_instalacao_estornar_lote(p_empresa uuid,p_id uuid,p_op uuid,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE l ew_financeiro_interna.instalacao_lotes%ROWTYPE;n int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,false,true);
 IF auth.uid() IS NULL OR p_id IS NULL OR p_op IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Dados de estorno inválidos';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa::text||'|INSTALACAO_LOTE_ESTORNO|'||p_op::text,0));
 SELECT * INTO l FROM ew_financeiro_interna.instalacao_lotes WHERE empresa_id=p_empresa AND estorno_op=p_op;
 IF FOUND THEN IF l.id IS DISTINCT FROM p_id OR l.estorno_motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada';END IF;RETURN jsonb_build_object('id',p_id,'repetido',true);END IF;
 SELECT * INTO l FROM ew_financeiro_interna.instalacao_lotes WHERE empresa_id=p_empresa AND id=p_id FOR UPDATE;
 IF NOT FOUND OR l.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Lote ativo indisponível';END IF;
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa AND id=l.titulo_id FOR UPDATE;
 UPDATE ew_financeiro_interna.instalacao_apropriacoes SET estornado_em=now(),estornado_por=auth.uid(),estorno_operacao_id=gen_random_uuid(),estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa AND lote_id=p_id AND estornado_em IS NULL;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>jsonb_array_length(l.linhas) THEN RAISE EXCEPTION 'Estorno incompleto';END IF;
 UPDATE ew_financeiro_interna.instalacao_lotes SET estornado_em=now(),estornado_por=auth.uid(),estorno_op=p_op,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa AND id=p_id;
 RETURN jsonb_build_object('id',p_id,'repetido',false);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text),public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

-- Preview and confirmation use billed installation area in the selected period.
-- Largest remainder, with UUID tie-break, guarantees exact cent closure.
CREATE FUNCTION public.ew_instalacao_previa_area(p_empresa uuid,p_titulo uuid,p_obras uuid[],p_inicio date,p_fim date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;r jsonb;n int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,true,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 OR coalesce(cardinality(p_obras),0) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Seleção ou período inválido';END IF;
 SELECT count(DISTINCT z) INTO n FROM unnest(p_obras) z;
 IF n<>cardinality(p_obras) OR (SELECT count(*) FROM public.obras WHERE empresa_id=p_empresa AND id=ANY(p_obras) AND arquivada_em IS NULL)<>n THEN RAISE EXCEPTION 'Obras duplicadas ou indisponíveis';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa AND id=p_titulo AND tipo='PAGAR' AND origem_tipo='MANUAL' AND cancelado_em IS NULL AND valor_centavos>0;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa AND titulo_id=p_titulo AND classe='CUSTO_SERVICOS') THEN RAISE EXCEPTION 'Título de serviço indisponível';END IF;
 WITH areas AS (
 SELECT o.id obra_id,coalesce(sum(i.area_m2),0)::numeric area
 FROM public.obras o LEFT JOIN public.ew_obra_faturamentos f ON f.empresa_id=o.empresa_id AND f.obra_id=o.id AND f.categoria='instalacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 LEFT JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=f.empresa_id AND i.faturamento_id=f.id
 WHERE o.empresa_id=p_empresa AND o.id=ANY(p_obras) GROUP BY o.id
 ), quotas AS (SELECT *,t.valor_centavos*area/nullif(sum(area) OVER(),0) quota FROM areas),
 bases AS (SELECT *,floor(quota)::bigint base FROM quotas),
 ordenado AS (SELECT *,row_number() OVER(ORDER BY quota-base DESC NULLS LAST,obra_id) pos,t.valor_centavos-sum(base) OVER() resto FROM bases),
 linhas AS (SELECT obra_id,area,base+CASE WHEN pos<=resto THEN 1 ELSE 0 END centavos FROM ordenado)
 SELECT jsonb_build_object('linhas',jsonb_agg(jsonb_build_object('obra_id',obra_id,'centavos',centavos) ORDER BY obra_id),'areas',jsonb_agg(jsonb_build_object('obra_id',obra_id,'m2',area) ORDER BY obra_id),'total_centavos',t.valor_centavos,'valido',bool_and(area>0 AND centavos>0)) INTO r FROM linhas;
 IF r->>'valido' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Todas as obras precisam ter área faturada e valor positivo';END IF;
 RETURN r;
END $fn$;
CREATE FUNCTION public.ew_instalacao_ratear_area(p_empresa uuid,p_titulo uuid,p_op uuid,p_obras uuid[],p_inicio date,p_fim date,p_previa jsonb,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE r jsonb;l ew_financeiro_interna.instalacao_lotes%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,true,false);
 IF p_op IS NULL OR auth.uid() IS NULL THEN RAISE EXCEPTION 'Dados de rateio inválidos';END IF;
 -- Same lock ordering as manual lot: operation first, title second.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa::text||'|INSTALACAO_LOTE|'||p_op::text,0));
 SELECT * INTO l FROM ew_financeiro_interna.instalacao_lotes WHERE empresa_id=p_empresa AND id=p_op;
 IF FOUND THEN
  IF l.titulo_id IS DISTINCT FROM p_titulo OR l.motivo IS DISTINCT FROM btrim(p_motivo) OR l.estornado_em IS NOT NULL OR l.linhas IS DISTINCT FROM p_previa->'linhas' THEN RAISE EXCEPTION 'Operação já utilizada';END IF;
  IF (SELECT array_agg(z ORDER BY z) FROM unnest(p_obras) z) IS DISTINCT FROM (SELECT array_agg((j->>'obra_id')::uuid ORDER BY (j->>'obra_id')::uuid) FROM jsonb_array_elements(l.linhas) j) THEN RAISE EXCEPTION 'Operação já utilizada';END IF;
  RETURN jsonb_build_object('id',l.id,'repetido',true);
 END IF;
 -- Serialize against manual appropriation and title edits.
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa AND id=p_titulo FOR UPDATE;
 r:=public.ew_instalacao_previa_area(p_empresa,p_titulo,p_obras,p_inicio,p_fim);
 IF r IS DISTINCT FROM p_previa THEN RAISE EXCEPTION 'Área ou valores alterados: gere nova prévia';END IF;
 RETURN public.ew_instalacao_ratear(p_empresa,p_titulo,p_op,r->'linhas',p_motivo);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_instalacao_previa_area(uuid,uuid,uuid[],date,date),public.ew_instalacao_ratear_area(uuid,uuid,uuid,uuid[],date,date,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;

-- Consolidated contribution, not accounting net profit. Uses recognized material and valid allocations.
CREATE FUNCTION public.ew_rentabilidade_obra_piloto(p_empresa uuid,p_obra uuid,p_inicio date,p_fim date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE ind jsonb;ins jsonb;dre jsonb;linha jsonb;fab bigint;inst bigint;mat bigint;industrial bigint;serv bigint;resultado bigint;duplicados bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,false,false);
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa AND id=p_obra) THEN RAISE EXCEPTION 'Obra indisponível';END IF;
 ind:=public.ew_rateio_industrial_consultar(p_empresa,p_inicio,p_fim);
 ins:=public.ew_instalacao_consultar(p_empresa,p_obra,p_inicio,p_fim);
 dre:=public.ew_dre_consultar(p_empresa,p_inicio,p_fim);
 SELECT j INTO linha FROM jsonb_array_elements(ind->'obras') j WHERE j->>'obra_id'=p_obra::text;
 fab:=coalesce((linha->>'receita_centavos')::bigint,0);mat:=coalesce((linha->>'material_centavos')::bigint,0);industrial:=coalesce((linha->>'rateio_centavos')::bigint,0);
 serv:=(ins->>'centavos')::bigint;
 SELECT coalesce(sum(round(valor_total*100)::bigint),0)::bigint INTO inst FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa AND obra_id=p_obra AND categoria='instalacao' AND status='emitido' AND cancelado_em IS NULL AND data_faturamento BETWEEN p_inicio AND p_fim;
 SELECT count(DISTINCT a.titulo_id) INTO duplicados FROM ew_financeiro_interna.instalacao_apropriacoes a JOIN ew_financeiro_interna.rateios_industriais r ON r.empresa_id=a.empresa_id AND r.titulo_id=a.titulo_id AND r.estornado_em IS NULL
 WHERE a.empresa_id=p_empresa AND a.estornado_em IS NULL AND a.competencia BETWEEN p_inicio AND p_fim AND (a.obra_id=p_obra OR r.obra_id=p_obra);
 resultado:=CASE WHEN duplicados=0 THEN fab+inst-mat-industrial-serv ELSE NULL END;
 RETURN jsonb_build_object('obra_id',p_obra,'fabricacao_centavos',fab,'instalacao_centavos',inst,'material_centavos',mat,'industrial_centavos',industrial,'servicos_instalacao_centavos',serv,'resultado_parcial_centavos',resultado,'margem_parcial_percentual',CASE WHEN fab+inst>0 THEN round(resultado::numeric*100/(fab+inst),2) END,
 'duplicidades',duplicados,'instalacao_pendentes',ins->'pendentes','rateios_pendentes_empresa',ind->'rateios_pendentes','reconhecimentos_pendentes_empresa',dre->'reconhecimentos_pendentes','manuais_pendentes_empresa',dre->'manuais_pendentes','resultado_parcial',true);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- Authorized pilot catalog, no private table access by the browser.
CREATE FUNCTION public.ew_instalacao_catalogo_piloto(p_empresa uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,false,false);
 RETURN jsonb_build_object('obras',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'nome',nome,'codigo',codigo) ORDER BY nome,id) FROM public.obras WHERE empresa_id=p_empresa AND arquivada_em IS NULL),'[]'::jsonb),
 'titulos',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'centavos',t.valor_centavos) ORDER BY t.descricao,t.id) FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.valor_centavos>0 AND c.classe='CUSTO_SERVICOS' AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes a WHERE a.empresa_id=t.empresa_id AND a.titulo_id=t.id AND a.estornado_em IS NULL) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais a WHERE a.empresa_id=t.empresa_id AND a.titulo_id=t.id AND a.estornado_em IS NULL)),'[]'::jsonb),
 'lotes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'titulo',titulo_id,'linhas',linhas) ORDER BY criado_em DESC,id) FROM ew_financeiro_interna.instalacao_lotes WHERE empresa_id=p_empresa AND estornado_em IS NULL),'[]'::jsonb),
 'individuais',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'obra',obra_id,'titulo',titulo_id,'centavos',valor_centavos) ORDER BY criado_em DESC,id) FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=p_empresa AND estornado_em IS NULL AND lote_id IS NULL),'[]'::jsonb));
END $fn$;
REVOKE ALL ON FUNCTION public.ew_instalacao_catalogo_piloto(uuid) FROM PUBLIC,anon,authenticated,service_role;

SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';
SET test.fail_custo='no';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); u uuid:=auth.uid(); o uuid:=gen_random_uuid(); local uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); rev uuid:=gen_random_uuid(); mat uuid:=gen_random_uuid(); l1 uuid:=gen_random_uuid(); l2 uuid:=gen_random_uuid(); m1 uuid:=gen_random_uuid(); m2 uuid:=gen_random_uuid(); it1 uuid:=gen_random_uuid(); it2 uuid:=gen_random_uuid(); f1 uuid:=gen_random_uuid(); f2 uuid:=gen_random_uuid(); tr uuid:=gen_random_uuid(); tr2 uuid:=gen_random_uuid(); tr_op uuid:=gen_random_uuid(); tr_id uuid; ev uuid; ev2 uuid; frag uuid; consumo uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); lib uuid:=gen_random_uuid(); rom uuid:=gen_random_uuid(); rom_op uuid:=gen_random_uuid(); rom_mat uuid; tip_comp uuid:=gen_random_uuid(); rev_comp uuid:=gen_random_uuid(); esqu_comp uuid:=gen_random_uuid(); rom_comp uuid; rom_comp_op uuid:=gen_random_uuid(); perfil_mat uuid:=gen_random_uuid(); mov_mat uuid; forn uuid:=gen_random_uuid(); sol uuid; cot uuid; ped uuid; rec1 uuid; rec2 uuid; fat uuid; folha uuid:=gen_random_uuid(); energia uuid:=gen_random_uuid(); custo_inst uuid:=gen_random_uuid(); aprop_inst uuid; obra_rateio uuid:=gen_random_uuid(); lote_inst uuid:=gen_random_uuid(); lote_est uuid:=gen_random_uuid(); linhas_inst jsonb; previa_area jsonb; lote_area uuid:=gen_random_uuid(); fat_area uuid:=gen_random_uuid(); esqu_area uuid:=gen_random_uuid(); aprop_op uuid:=gen_random_uuid(); aprop_est uuid:=gen_random_uuid(); centro uuid:=gen_random_uuid(); horas_op uuid:=gen_random_uuid(); horas_est uuid:=gen_random_uuid(); rateio_folha uuid; rateio_energia uuid; op_folha uuid:=gen_random_uuid(); inst uuid; instop uuid:=gen_random_uuid(); fatop uuid:=gen_random_uuid(); est uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); r jsonb; negado boolean; hoje date:=(clock_timestamp() AT TIME ZONE 'America/Recife')::date; h timestamptz:=clock_timestamp()-interval '1 minute';
BEGIN
 INSERT INTO public.usuarios_empresas(usuario_id,empresa_id) VALUES(u,e),(u,b);
 INSERT INTO public.usuarios_login VALUES(u,e,'administrador',true,NULL);
 INSERT INTO public.obras(id,empresa_id,nome,codigo) VALUES(o,e,'Obra sintética homologação','HOMOLOG');
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,quantidade,largura_mm,altura_mm) VALUES(s,e,o,'EA01',1,1000,1000);
 INSERT INTO public.ew_compras_locais_empresa VALUES(e,local,NULL,true);
 INSERT INTO public.ew_obra_orcamento VALUES(e,o,1000,200);
 INSERT INTO public.ew_precificacao_revisoes VALUES(rev,e,o,'aprovada',1,100000,20000);
 INSERT INTO public.ew_precificacao_revisoes_itens VALUES(rev,e,o,s,1,1000,1000,1,100000,20000);
 -- Compra real no mesmo cenário. O espelho de custo ainda é sintético.
 INSERT INTO public.ew_fornecedores VALUES(forn,e,'Fornecedor integrado',true);
 INSERT INTO public.ew_perfis VALUES(perfil_mat,e,'PERFIL-PILOTO','Perfil sintético',0.5);
 INSERT INTO public.ew_materiais_variacoes(id,empresa_id,ativo,tipo,acessorio_id,perfil_id) VALUES(mat,e,true,'perfil',NULL,perfil_mat);
 INSERT INTO public.ew_locais_fisicos(empresa_id,nome,ativo,id) VALUES(e,'IMBIRIBEIRA',true,gen_random_uuid()),(e,'AFOGADOS',true,centro);
 r:=public.ew_compras_criar_solicitacao(e,NULL,local,jsonb_build_array(jsonb_build_object('chave','A','variacao_id',mat,'quantidade',10,'unidade','BARRA','comprimento_mm',6000)),'Compra integrada',gen_random_uuid());sol:=(r->>'id')::uuid;
 r:=public.ew_compras_criar_cotacao(sol,forn,'[{"chave":"A","preco_unitario_centavos":10000}]',gen_random_uuid());cot:=(r->>'id')::uuid;
 IF (r->>'total_centavos')::bigint IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Cotação integrada';END IF;
 r:=public.ew_compras_criar_pedido(cot,gen_random_uuid());ped:=(r->>'id')::uuid;
 r:=public.ew_compras_receber_pedido(ped,'IMBIRIBEIRA','[{"chave":"A","quantidade":6}]',gen_random_uuid());rec1:=(r->>'id')::uuid;
 IF r->>'status' IS DISTINCT FROM 'PARCIAL' THEN RAISE EXCEPTION 'Recebimento parcial real';END IF;
 SELECT movimento_empresa_id INTO STRICT m1 FROM public.ew_compras_recebimentos_movimentos WHERE recebimento_id=rec1;

 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,m1,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',6,'COMPRA',NULL);
 INSERT INTO ew_compras_interna.custo_lotes(empresa_id,lote_id,fonte,item_fiscal_id,movimento_id,quantidade,custo_centavos,categoria) VALUES(e,l1,'PEDIDO_EMPRESA',it1,m1,6,60000,'aluminio');
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'PEDIDO_EMPRESA',it1,m1,'TECNICO',mat,6000,'BARRA','aluminio',6,60000);
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l1,f1,0,6,'EMPRESA',local,'IMBIRIBEIRA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,m1,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 60000 THEN RAISE EXCEPTION 'Primeira entrega parcial: %',r;END IF;
 r:=public.ew_compras_receber_pedido(ped,'IMBIRIBEIRA','[{"chave":"A","quantidade":4}]',gen_random_uuid());rec2:=(r->>'id')::uuid;
 IF r->>'status' IS DISTINCT FROM 'CONCLUIDO' OR (SELECT sum(quantidade_delta) FROM public.ew_compras_estoque_empresa WHERE empresa_id=e AND local_empresa_id=local) IS DISTINCT FROM 10 THEN RAISE EXCEPTION 'Recebimento integral real';END IF;
 SELECT movimento_empresa_id INTO STRICT m2 FROM public.ew_compras_recebimentos_movimentos WHERE recebimento_id=rec2;
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,m2,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',4,'COMPRA',NULL);
 INSERT INTO ew_compras_interna.custo_lotes(empresa_id,lote_id,fonte,item_fiscal_id,movimento_id,quantidade,custo_centavos,categoria) VALUES(e,l2,'PEDIDO_EMPRESA',it2,m2,4,40000,'aluminio');
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'PEDIDO_EMPRESA',it2,m2,'TECNICO',mat,6000,'BARRA','aluminio',4,40000);
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l2,f2,0,4,'EMPRESA',local,'IMBIRIBEIRA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,m2,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Recebimento completo: %',r;END IF;
 INSERT INTO public.ew_estoques_locais(empresa_id,obra_id,criado_por) VALUES(e,o,u);
 r:=public.ew_compras_transferir_locais(e,'EMPRESA',local,'OBRA',o,mat,6000,'BARRA',4,'IMBIRIBEIRA','AFOGADOS','Transferência da obra integrada',tr_op);tr_id:=(r->>'id')::uuid;
 SELECT movimento_origem_empresa_id,movimento_destino_obra_id INTO STRICT tr,tr2 FROM public.ew_compras_transferencias WHERE id=tr_id;
 IF (r->>'saldo_origem')::numeric IS DISTINCT FROM 6 OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o) IS DISTINCT FROM 4 THEN RAISE EXCEPTION 'Transferência física integrada';END IF;
 -- Executa funções reais de fracionamento e estorno (snapshot de definições do banco 46.29.92).
 ev:=ew_compras_interna.custo_mover_fragmento(e,l1,f1,tr,1,4,'OBRA',o,'AFOGADOS',u);
 IF ew_compras_interna.custo_mover_fragmento(e,l1,f1,tr,1,4,'OBRA',o,'AFOGADOS',u) IS DISTINCT FROM ev THEN RAISE EXCEPTION 'Duplicidade de transferência';END IF;
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,tr,'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',-4,'TRANSFERENCIA',NULL),(e,tr2,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',4,'TRANSFERENCIA',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,tr,false),(e,tr2,false);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Transferência alterou valor: %',r;END IF;
 SELECT fragmento_id INTO STRICT frag FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND lote_id=l1 AND tipo='OBRA';
 ev2:=ew_compras_interna.custo_mover_fragmento(e,l1,frag,op,1,2,'PRODUCAO',o,'AFOGADOS',u);
 negado:=false;BEGIN PERFORM public.ew_registrar_liberacao_componente(s,1,hoje,'AFOGADOS','marco');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'A liberação deve ser%';END;IF NOT negado THEN RAISE EXCEPTION 'Liberação parcial indevida';END IF;
 r:=public.registrar_liberacao_corte_fabrica(s,1,hoje,'AFOGADOS');lib:=(r->>'registro_id')::uuid;
 IF r->>'tipo_componente' IS DISTINCT FROM 'completo' OR (SELECT qtd_liberada FROM public.esquadrias WHERE id=s) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Liberação completa não confirmada';END IF;
 negado:=false;BEGIN PERFORM public.registrar_liberacao_corte_fabrica(s,1,hoje,'AFOGADOS');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Quantidade excede%';END;IF NOT negado THEN RAISE EXCEPTION 'Liberação excedente aceita';END IF;
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,origem,quantidade_delta,liberacao_id,lote_id,local_estoque,estorno_de_id,criado_em,variacao_id,comprimento_mm,unidade) VALUES(consumo,e,o,'PLANO_CORTE',-2,lib,NULL,'AFOGADOS',NULL,clock_timestamp(),mat,6000,'BARRA');
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,consumo,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',-2,'PLANO_CORTE',NULL);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,consumo,false);
 INSERT INTO ew_compras_interna.custo_consumos_integrados VALUES(e,consumo,op,2,NULL);
 r:=public.ew_estoque_valorizado_resumo(e);IF (r->>'total_centavos')::bigint IS DISTINCT FROM 80000 THEN RAISE EXCEPTION 'Consumo não baixado: %',r;END IF;
 negado:=false;BEGIN PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev,gen_random_uuid(),u);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Estorne primeiro%';END;IF NOT negado THEN RAISE EXCEPTION 'Transferência com consumo não bloqueada';END IF;
 negado:=false;BEGIN PERFORM public.ew_registrar_faturamento_financeiro(e,o,'fabricacao',hoje,'HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',1000,'area_m2',1,'preco_m2',1000,'modo_preco','auto','valor_centavos',100000,'saldo_antes_centavos',100000)),fatop,true);EXCEPTION WHEN OTHERS THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Faturamento antes da expedição';END IF;
 r:=public.emitir_romaneio_com_saidas(rom_op,o,hoje,'Motorista teste','ABC1234','Homologação',jsonb_build_array(jsonb_build_object('natureza','esquadria','esquadria_id',s,'tipo_saida','completo','quantidade',1)));rom:=(r->>'id')::uuid;
 IF r->>'numero' IS DISTINCT FROM 'RM001' OR r->>'repetido' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Emissão ou numeração incorreta: %',r;END IF;
 r:=public.emitir_romaneio_com_saidas(rom_op,o,hoje,'Motorista teste','ABC1234','Homologação',jsonb_build_array(jsonb_build_object('natureza','esquadria','esquadria_id',s,'tipo_saida','completo','quantidade',1)));
 IF r->>'repetido' IS DISTINCT FROM 'true' OR (SELECT count(*) FROM public.saidas_producao WHERE esquadria_id=s)<>1 THEN RAISE EXCEPTION 'Expedição duplicada';END IF;
 negado:=false;BEGIN PERFORM public.emitir_romaneio_com_saidas(gen_random_uuid(),o,hoje,'Motorista teste','ABC1234','Excedente',jsonb_build_array(jsonb_build_object('natureza','esquadria','esquadria_id',s,'tipo_saida','completo','quantidade',1)));EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Marcos sem liberação suficiente%';END;
 IF NOT negado OR (SELECT count(*) FROM public.romaneios WHERE obra_id=o)<>1 OR ew_romnum_interna.proximo(e,o) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'Expedição excedente ou número consumido indevidamente';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.romaneios_itens WHERE romaneio_id=rom AND fabrica='AFOGADOS' AND area_m2=1 AND saida_producao_id IS NOT NULL) THEN RAISE EXCEPTION 'Saída real não conciliada';END IF;
 r:=public.ew_registrar_faturamento_financeiro(e,o,'fabricacao',hoje,'HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',1000,'area_m2',1,'preco_m2',1000,'modo_preco','auto','valor_centavos',100000,'saldo_antes_centavos',100000)),fatop,true);
 fat:=(r->>'id')::uuid;IF (r->>'valor_total')::numeric IS DISTINCT FROM 1000 THEN RAISE EXCEPTION 'Faturamento errado';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'consumos_pendentes')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Resultado material gerencial incorreto: %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'fabrica') a WHERE a->>'fabrica'='AFOGADOS' AND (a->>'faturamento_centavos')::bigint=100000 AND (a->>'material_centavos')::bigint=20000) THEN RAISE EXCEPTION 'Fábrica incorreta';END IF;
 -- A mesma esquadria também deve faturar instalação, sem duplicar o custo industrial.
 negado:=false;BEGIN PERFORM public.ew_registrar_faturamento_financeiro(e,o,'instalacao',hoje,'INST-HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',200,'area_m2',1,'preco_m2',200,'modo_preco','auto','valor_centavos',20000,'saldo_antes_centavos',20000)),instop,false);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM ILIKE '%instala%';END;IF NOT negado THEN RAISE EXCEPTION 'Instalação sem confirmação não bloqueada';END IF;
 r:=public.ew_registrar_faturamento_financeiro(e,o,'instalacao',hoje,'INST-HOMOLOG','',jsonb_build_array(jsonb_build_object('esquadria_id',s,'quantidade',1,'valor_unitario',200,'area_m2',1,'preco_m2',200,'modo_preco','auto','valor_centavos',20000,'saldo_antes_centavos',20000)),instop,true);
 inst:=(r->>'id')::uuid;
 IF (r->>'valor_total')::numeric IS DISTINCT FROM 200 THEN RAISE EXCEPTION 'Faturamento instalação incorreto';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Receita ou custo duplicado: %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') a WHERE a->>'obra_id'=o::text AND (a->>'faturamento_centavos')::bigint=120000 AND (a->>'material_centavos')::bigint=20000) THEN RAISE EXCEPTION 'Contribuição material da obra não conciliada';END IF;
 -- RH registra horas da fábrica, não gera despesa adicional nem atribuição individual por obra.
 r:=public.ew_industrial_registrar_horas(e,horas_op,centro,hoje,480,'Jornada da fábrica piloto');
 IF r->>'repetido' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Registro RH inicial';END IF;
 r:=public.ew_industrial_registrar_horas(e,horas_op,centro,hoje,480,'Jornada da fábrica piloto');
 IF r->>'repetido' IS DISTINCT FROM 'true' OR (SELECT sum(minutos) FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=e AND galpao_id=centro AND estornado_em IS NULL) IS DISTINCT FROM 480 THEN RAISE EXCEPTION 'Duplicidade homem-hora';END IF;
 -- Apropriação real dos custos industriais da mesma liberação.
 PERFORM public.ew_dre_reconhecer_material(e,consumo,fat,gen_random_uuid(),20000,'Material da obra faturada');
 INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,cancelado_em,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id) VALUES
 (folha,e,'PAGAR','MANUAL',NULL,hoje,'Salários','AFOGADOS',30000,'Folha industrial sintética',centro),
 (energia,e,'PAGAR','MANUAL',NULL,hoje,'Energia','GERAL',10000,'Energia industrial sintética',NULL);
 PERFORM public.ew_dre_classificar_titulo(e,folha,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha reconhecida');
 PERFORM public.ew_dre_classificar_titulo(e,energia,gen_random_uuid(),0,'CUSTO_INDIRETO','Energia reconhecida');
 r:=public.ew_rateio_industrial_criar(e,folha,lib,1,op_folha,30000,'Mão de obra da liberação');rateio_folha:=(r->>'id')::uuid;
 r:=public.ew_rateio_industrial_criar(e,folha,lib,1,op_folha,30000,'Mão de obra da liberação');
 IF r->>'repetido' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Rateio folha não idempotente';END IF;
 r:=public.ew_rateio_industrial_criar(e,energia,lib,1,gen_random_uuid(),10000,'Energia da liberação');rateio_energia:=(r->>'id')::uuid;
 r:=public.ew_rateio_industrial_consultar(e,date_trunc('month',hoje)::date,hoje);
 IF (r->>'rateado_centavos')::bigint IS DISTINCT FROM 40000 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'itens') x WHERE x->>'codigo'='EA01' AND (x->>'receita_centavos')::bigint=100000 AND (x->>'material_centavos')::bigint=20000 AND (x->>'rateio_centavos')::bigint=40000) THEN RAISE EXCEPTION 'Rentabilidade industrial da obra divergente: %',r;END IF;
 r:=public.ew_dre_consultar(e,date_trunc('month',hoje)::date,hoje);
 IF (r->'classes'->>'CUSTO_MAO_OBRA')::bigint IS DISTINCT FROM 30000 OR (r->'classes'->>'CUSTO_INDIRETO')::bigint IS DISTINCT FROM 10000 THEN RAISE EXCEPTION 'Rateio duplicou despesas DRE';END IF;
 -- Serviço de instalação: custo separado da fabricação, sem novo rateio industrial.
 INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,cancelado_em,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id) VALUES
 (custo_inst,e,'PAGAR','MANUAL',NULL,hoje,'Instalação','OBRA',8000,'Serviço de instalação sintético da obra piloto',NULL);
 PERFORM public.ew_dre_classificar_titulo(e,custo_inst,gen_random_uuid(),0,'CUSTO_SERVICOS','Serviço de instalação reconhecido');
 r:=public.ew_dre_consultar(e,date_trunc('month',hoje)::date,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'material_reconhecido_centavos')::bigint IS DISTINCT FROM 20000 OR (r->'classes'->>'CUSTO_MAO_OBRA')::bigint IS DISTINCT FROM 30000 OR (r->'classes'->>'CUSTO_INDIRETO')::bigint IS DISTINCT FROM 10000 OR (r->'classes'->>'CUSTO_SERVICOS')::bigint IS DISTINCT FROM 8000 THEN RAISE EXCEPTION 'Conciliação fabricação e instalação: %',r;END IF;
 IF (r->>'fabricacao_centavos')::bigint+(r->>'instalacao_centavos')::bigint-(r->>'material_reconhecido_centavos')::bigint-(r->'classes'->>'CUSTO_MAO_OBRA')::bigint-(r->'classes'->>'CUSTO_INDIRETO')::bigint-(r->'classes'->>'CUSTO_SERVICOS')::bigint IS DISTINCT FROM 52000 THEN RAISE EXCEPTION 'Resultado parcial integrado divergente';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE titulo_id=custo_inst) THEN RAISE EXCEPTION 'Instalação duplicada no rateio industrial';END IF;
 r:=public.ew_instalacao_apropriar(e,custo_inst,o,aprop_op,'Serviço da obra piloto');aprop_inst:=(r->>'id')::uuid;
 r:=public.ew_instalacao_apropriar(e,custo_inst,o,aprop_op,'Serviço da obra piloto');
 IF r->>'repetido' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Apropriação repetida';END IF;
 negado:=false;BEGIN PERFORM public.ew_instalacao_apropriar(e,custo_inst,o,gen_random_uuid(),'Serviço duplicado');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Título já apropriado%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Dupla apropriação aceita';END IF;
 r:=public.ew_instalacao_consultar(e,o,date_trunc('month',hoje)::date,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 8000 OR (r->>'pendentes')::bigint IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Custo por obra divergente: %',r;END IF;
 r:=public.ew_rentabilidade_obra_piloto(e,o,hoje,hoje);
 IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 100000 OR (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 OR (r->>'industrial_centavos')::bigint IS DISTINCT FROM 40000 OR (r->>'servicos_instalacao_centavos')::bigint IS DISTINCT FROM 8000 OR (r->>'resultado_parcial_centavos')::bigint IS DISTINCT FROM 52000 OR (r->>'margem_parcial_percentual')::numeric IS DISTINCT FROM 43.33 THEN RAISE EXCEPTION 'Rentabilidade consolidada divergente %',r;END IF;
 IF has_function_privilege('anon','public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date)','EXECUTE') OR has_function_privilege('authenticated','public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date)','EXECUTE') THEN RAISE EXCEPTION 'Endpoint candidato exposto';END IF;
 negado:=false;BEGIN PERFORM public.ew_rentabilidade_obra_piloto(e,gen_random_uuid(),hoje,hoje);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Obra indisponível%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Consulta de obra inexistente aceita';END IF;
 PERFORM set_config('test.perm','no',true);
 negado:=false;BEGIN PERFORM public.ew_rentabilidade_obra_piloto(e,o,hoje,hoje);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%' OR SQLERRM LIKE 'Sem permissão%';END;
 PERFORM set_config('test.perm','yes',true);
 IF NOT negado THEN RAISE EXCEPTION 'Consulta sem flag aceita';END IF;
 PERFORM public.ew_instalacao_estornar(e,aprop_inst,aprop_est,'Estorno da apropriação piloto');
 r:=public.ew_instalacao_estornar(e,aprop_inst,aprop_est,'Estorno da apropriação piloto');
 IF r->>'repetido' IS DISTINCT FROM 'true' OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE id=aprop_inst AND estornado_em IS NOT NULL AND valor_centavos=8000) THEN RAISE EXCEPTION 'Histórico de instalação perdido';END IF;
 r:=public.ew_instalacao_consultar(e,o,date_trunc('month',hoje)::date,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Estorno não recompôs apropriação';END IF;
 r:=public.ew_dre_consultar(e,date_trunc('month',hoje)::date,hoje);
 IF (r->'classes'->>'CUSTO_SERVICOS')::bigint IS DISTINCT FROM 8000 THEN RAISE EXCEPTION 'Estorno da apropriação alterou despesa original';END IF;
 INSERT INTO public.obras(id,empresa_id,nome,codigo) VALUES(obra_rateio,e,'Segunda obra sintética','RATEIO-2');
 linhas_inst:=jsonb_build_array(jsonb_build_object('obra_id',o,'centavos',5001),jsonb_build_object('obra_id',obra_rateio,'centavos',2999));
 r:=public.ew_instalacao_ratear(e,custo_inst,lote_inst,linhas_inst,'Rateio entre duas obras');
 r:=public.ew_instalacao_ratear(e,custo_inst,lote_inst,linhas_inst,'Rateio entre duas obras');
 IF r->>'repetido' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Rateio duplicado';END IF;
 r:=public.ew_instalacao_consultar(e,o,hoje,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 5001 THEN RAISE EXCEPTION 'Primeira obra não conciliada %',r;END IF;
 r:=public.ew_instalacao_consultar(e,obra_rateio,hoje,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 2999 THEN RAISE EXCEPTION 'Segunda obra não conciliada %',r;END IF;
 negado:=false;BEGIN PERFORM public.ew_instalacao_apropriar(e,custo_inst,o,gen_random_uuid(),'Duplicidade integral');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Título já apropriado%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Rateio e apropriação duplicados';END IF;
 PERFORM public.ew_instalacao_estornar_lote(e,lote_inst,lote_est,'Estorno do lote piloto');
 r:=public.ew_instalacao_estornar_lote(e,lote_inst,lote_est,'Estorno do lote piloto');
 IF r->>'repetido' IS DISTINCT FROM 'true' OR (SELECT count(*) FROM ew_financeiro_interna.instalacao_apropriacoes WHERE lote_id=lote_inst AND estornado_em IS NOT NULL)<>2 THEN RAISE EXCEPTION 'Histórico do lote perdido';END IF;
 r:=public.ew_instalacao_consultar(e,o,hoje,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Saldo do lote não estornado';END IF;
 -- Synthetic second invoice supplies 2 m² versus 1 m² on the original work.
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,quantidade,largura_mm,altura_mm) VALUES(esqu_area,e,obra_rateio,'AREA-2',1,2000,1000);
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,data_faturamento,numero_documento,valor_total,criado_por,operacao_id) VALUES(fat_area,e,obra_rateio,'instalacao',hoje,'AREA-PILOTO',100,u,gen_random_uuid());
 INSERT INTO public.ew_obra_faturamentos_itens(faturamento_id,empresa_id,esquadria_id,quantidade,valor_unitario,valor_total,area_m2,preco_m2) VALUES(fat_area,e,esqu_area,1,100,100,2,50);
 previa_area:=public.ew_instalacao_previa_area(e,custo_inst,ARRAY[o,obra_rateio],hoje,hoje);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(previa_area->'linhas') j WHERE j->>'obra_id'=o::text AND (j->>'centavos')::bigint=2667) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(previa_area->'linhas') j WHERE j->>'obra_id'=obra_rateio::text AND (j->>'centavos')::bigint=5333) THEN RAISE EXCEPTION 'Distribuição por área incorreta %',previa_area;END IF;
 negado:=false;BEGIN PERFORM public.ew_instalacao_ratear_area(e,custo_inst,lote_area,ARRAY[o,obra_rateio],hoje,hoje,'{}','Prévia divergente');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Área ou valores alterados%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Prévia divergente aceita';END IF;
 PERFORM public.ew_instalacao_ratear_area(e,custo_inst,lote_area,ARRAY[o,obra_rateio],hoje,hoje,previa_area,'Rateio por área faturada');
 r:=public.ew_instalacao_consultar(e,o,hoje,hoje);
 IF (r->>'centavos')::bigint IS DISTINCT FROM 2667 THEN RAISE EXCEPTION 'Área não apropriada';END IF;
 PERFORM public.ew_instalacao_estornar_lote(e,lote_area,gen_random_uuid(),'Estorno rateio por área');
 -- Isolate the synthetic invoice from the remaining original work scenario.
 UPDATE public.ew_obra_faturamentos SET status='cancelado',cancelado_em=now(),cancelado_por=u WHERE id=fat_area;
 PERFORM public.ew_rateio_industrial_estornar(e,rateio_folha,gen_random_uuid(),'Estorno rateio folha');
 PERFORM public.ew_rateio_industrial_estornar(e,rateio_energia,gen_random_uuid(),'Estorno rateio energia');
 PERFORM public.ew_industrial_estornar_horas(e,horas_est,horas_op,'Estorno jornada piloto');
 r:=public.ew_industrial_estornar_horas(e,horas_est,horas_op,'Estorno jornada piloto');
 IF r->>'repetido' IS DISTINCT FROM 'true' OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=e AND operacao_id=horas_op AND minutos=480 AND estornado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico RH não preservado';END IF;
 PERFORM public.ew_cancelar_faturamento_financeiro(e,inst,'Estorno instalação homologação');
 IF NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos WHERE id=inst AND cancelado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico instalação perdido';END IF;
 PERFORM public.ew_cancelar_faturamento_financeiro(e,fat,'Estorno homologação');
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);IF (r->>'fabricacao_centavos')::bigint IS DISTINCT FROM 0 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Cancelamento financeiro alterou custo físico';END IF;
 -- Cancelamento de ambos os documentos não pode apagar suas linhas nem o consumo.
 IF (SELECT count(*) FROM public.ew_obra_faturamentos WHERE empresa_id=e AND obra_id=o AND id IN (fat,inst) AND status='cancelado' AND cancelado_em IS NOT NULL)<>2 THEN RAISE EXCEPTION 'Histórico dos documentos cancelados';END IF;
 IF (SELECT count(*) FROM public.ew_obra_faturamentos_itens WHERE empresa_id=e AND faturamento_id IN (fat,inst))<>2 THEN RAISE EXCEPTION 'Histórico de itens faturados perdido';END IF;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);
 IF (r->>'instalacao_centavos')::bigint IS DISTINCT FROM 0 OR (r->>'material_centavos')::bigint IS DISTINCT FROM 20000 THEN RAISE EXCEPTION 'Estorno instalação interferiu no custo';END IF;
 -- Exercise a separate physical material dispatch and its real reversal.
 r:=public.emitir_romaneio_com_saidas(gen_random_uuid(),o,hoje,'Motorista teste','ABC1234','Material avulso',jsonb_build_array(jsonb_build_object('natureza','material','variacao_id',mat,'comprimento_mm',6000,'unidade','BARRA','local_estoque','AFOGADOS','quantidade',1)));rom_mat:=(r->>'id')::uuid;
 IF r->>'numero' IS DISTINCT FROM 'RM002' THEN RAISE EXCEPTION 'Numeração material avulso';END IF;
 SELECT movimento_id INTO STRICT mov_mat FROM public.ew_romaneios_materiais_saidas WHERE romaneio_id=rom_mat;
 IF (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o AND variacao_id=mat) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Baixa física de material avulso';END IF;
 r:=public.cancelar_romaneio_com_estorno(rom_mat,'Devolução física de material piloto');
 IF (r->>'materiais_devolvidos')::integer IS DISTINCT FROM 1 OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o AND variacao_id=mat) IS DISTINCT FROM 2 OR NOT EXISTS(SELECT 1 FROM public.ew_romaneios_materiais_saidas x JOIN public.ew_estoque_obras_movimentos m ON m.id=x.estorno_movimento_id WHERE x.romaneio_id=rom_mat AND m.estorno_de_id=mov_mat AND m.quantidade_delta=1 AND m.local_estoque='AFOGADOS') THEN RAISE EXCEPTION 'Devolução física não conciliada';END IF;
 -- Cancelamento depois de estornar faturamentos; número e linhas permanecem reservados.
 r:=public.cancelar_romaneio_com_estorno(rom,'Cancelamento da expedição piloto');
 IF r->>'historico_preservado' IS DISTINCT FROM 'true' OR (r->>'saidas_estornadas')::integer IS DISTINCT FROM 1 OR NOT EXISTS(SELECT 1 FROM public.romaneios WHERE id=rom AND numero='RM001' AND status='cancelado' AND cancelado_em IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM public.saidas_producao sp JOIN public.romaneios_itens ri ON ri.saida_producao_id=sp.id WHERE ri.romaneio_id=rom AND sp.cancelado_em IS NOT NULL) OR ew_romnum_interna.proximo(e,o) IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Cancelamento de expedição não conciliado: %',r;END IF;
 negado:=false;BEGIN PERFORM public.cancelar_romaneio_com_estorno(rom,'Cancelamento repetido piloto');EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Este romaneio já foi cancelado%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Cancelamento duplicado aceito';END IF;
 -- Same work, second item with a configured composition; no additional financial recognition.
 INSERT INTO public.tipologias VALUES(tip_comp,e);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,quantidade,largura_mm,altura_mm,tipologia_id) VALUES(esqu_comp,e,o,'EA-COMP',1,1000,1000,tip_comp);
 INSERT INTO ew_expedicao_interna.revisoes VALUES(rev_comp,e,tip_comp,1,'[{"id":"marco","nome":"Marco","quantidade":1,"peso":4000},{"id":"folha","nome":"Folha","quantidade":2,"peso":6000}]'::jsonb);
 PERFORM public.registrar_liberacao_corte_fabrica(esqu_comp,1,hoje,'AFOGADOS');
 r:=public.emitir_romaneio_com_saidas(rom_comp_op,o,hoje,'Motorista teste','ABC1234','Composição piloto',jsonb_build_array(jsonb_build_object('natureza','esquadria','esquadria_id',esqu_comp,'tipo_saida','componente','quantidade',1,'composicao_revisao_id',rev_comp,'componente_id','folha')));rom_comp:=(r->>'id')::uuid;
 IF r->>'numero' IS DISTINCT FROM 'RM003' OR (ew_expedicao_interna.estado_item(esqu_comp)->>'equivalente_expedido')::numeric IS DISTINCT FROM 0.3 THEN RAISE EXCEPTION 'Composição não conciliada';END IF;
 negado:=false;BEGIN PERFORM public.emitir_romaneio_com_saidas(gen_random_uuid(),o,hoje,'Motorista teste','ABC1234','Componente excedente',jsonb_build_array(jsonb_build_object('natureza','esquadria','esquadria_id',esqu_comp,'tipo_saida','componente','quantidade',2,'composicao_revisao_id',rev_comp,'componente_id','folha')));EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Componente inválido ou saldo insuficiente%';END;
 IF NOT negado OR ew_romnum_interna.proximo(e,o) IS DISTINCT FROM 4 THEN RAISE EXCEPTION 'Excesso de componente ou número consumido';END IF;
 PERFORM public.cancelar_romaneio_com_estorno(rom_comp,'Estorno componente piloto');
 IF (ew_expedicao_interna.estado_item(esqu_comp)->>'equivalente_expedido')::numeric IS DISTINCT FROM 0 OR (ew_expedicao_interna.estado_item(esqu_comp)->>'completas_disponiveis')::bigint IS DISTINCT FROM 1 OR NOT EXISTS(SELECT 1 FROM public.saidas_producao WHERE esquadria_id=esqu_comp AND composicao_revisao_id=rev_comp AND cancelado_em IS NOT NULL) THEN RAISE EXCEPTION 'Estorno da composição não preservou saldo e histórico';END IF;
 -- Reversão do consumo antes da transferência. Movimentos físicos são simulados.
 PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev2,est,u);PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev2,est,u);
 UPDATE ew_compras_interna.custo_consumos_integrados SET estornado_em=now() WHERE empresa_id=e AND movimento_id=consumo;
 INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id,obra_id,origem,quantidade_delta,liberacao_id,lote_id,local_estoque,estorno_de_id,criado_em,variacao_id,comprimento_mm,unidade) VALUES(z,e,o,'ESTORNO',2,lib,NULL,'AFOGADOS',consumo,clock_timestamp(),mat,6000,'BARRA');
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,z,'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',2,'ESTORNO',consumo);
 INSERT INTO ew_compras_interna.custo_movimentos_reconhecidos VALUES(e,z,false);
 UPDATE ew_compras_interna.custo_movimentos_reconhecidos SET estornado=true WHERE empresa_id=e AND id=consumo;
 r:=public.ew_resultados_gerenciais(e,hoje,hoje);IF (r->>'material_centavos')::bigint IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Custo estornado mantido';END IF;
 PERFORM ew_compras_interna.custo_estornar_evento(e,l1,ev,gen_random_uuid(),u);
 IF (SELECT sum(quantidade) FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND tipo='EMPRESA') IS DISTINCT FROM 10 OR (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE empresa_id=e AND tipo='EMPRESA') IS DISTINCT FROM 100000 THEN RAISE EXCEPTION 'Conservação após reversão';END IF;
 PERFORM public.ew_compras_estornar_transferencia(tr_id,'Estorno integrado da transferência',gen_random_uuid());
 IF (SELECT sum(quantidade_delta) FROM public.ew_compras_estoque_empresa WHERE empresa_id=e AND local_empresa_id=local) IS DISTINCT FROM 10 OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Saldo físico real após estorno';END IF;
 -- A devolução física de transferência deve espelhar os eventos revertidos.
 INSERT INTO ew_compras_interna.custo_movimentos_fisicos VALUES(e,gen_random_uuid(),'OBRA',o,'AFOGADOS','TECNICO',mat,6000,'BARRA',-4,'ESTORNO',tr2),(e,gen_random_uuid(),'EMPRESA',local,'IMBIRIBEIRA','TECNICO',mat,6000,'BARRA',4,'ESTORNO',tr);
 UPDATE ew_compras_interna.custo_movimentos_reconhecidos SET estornado=true WHERE empresa_id=e AND id IN (tr,tr2);
 IF (SELECT sum(quantidade_delta) FROM ew_compras_interna.custo_movimentos_fisicos WHERE empresa_id=e AND tipo='EMPRESA' AND local_id=local) IS DISTINCT FROM 10 OR (SELECT sum(quantidade_delta) FROM ew_compras_interna.custo_movimentos_fisicos WHERE empresa_id=e AND tipo='OBRA' AND local_id=o) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Conservação física da devolução';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos WHERE empresa_id=e AND evento_id=ev AND estornado_em IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos WHERE empresa_id=e AND evento_id=ev2 AND estornado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico dos eventos de custo perdido';END IF;
 negado:=false;BEGIN PERFORM public.ew_resultados_gerenciais(b,hoje,hoje);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;IF NOT negado THEN RAISE EXCEPTION 'Acesso cruzado';END IF;
 PERFORM set_config('test.perm','no',true);negado:=false;BEGIN PERFORM public.ew_estoque_valorizado_resumo(e);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;IF NOT negado THEN RAISE EXCEPTION 'Acesso sem flag';END IF;
END $$;
SELECT 'OK: fluxo integrado em fixture, compras e recebimentos reais, espelho de custo sintético, fracionamento real, faturamento real, custo, relatórios e estornos' AS resultado;
