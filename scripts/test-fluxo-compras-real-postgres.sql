\set ON_ERROR_STOP on
-- Ambiente descartável de CI. Definições dos cinco RPCs capturadas do catálogo 46.29.92, sem dados reais.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL OR current_setting('test.session',true) IS DISTINCT FROM 'ok' THEN RAISE EXCEPTION 'Sessão inválida';END IF;END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND (current_setting('test.flags',true)='all' OR $2=ANY(string_to_array(current_setting('test.flags',true),','))) $$;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,arquivada_em timestamptz,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_locais_empresa(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,ativo boolean NOT NULL,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_fornecedores(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,nome text,ativo boolean NOT NULL,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_acessorios(id uuid PRIMARY KEY,empresa_id uuid,unidade_item text);
CREATE TABLE public.ew_materiais_variacoes(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,ativo boolean,tipo text,acessorio_id uuid);
CREATE TABLE public.ew_locais_fisicos(empresa_id uuid,nome text,ativo boolean);
CREATE TABLE public.ew_estoques_locais(empresa_id uuid,obra_id uuid,criado_por uuid,excluido_em timestamptz,UNIQUE(empresa_id,obra_id));
CREATE TABLE public.ew_compras_solicitacoes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,obra_id uuid,local_empresa_id uuid,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,observacoes text,criado_por uuid,status text NOT NULL DEFAULT 'ABERTA',agrupada_em uuid,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_cotacoes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,solicitacao_id uuid NOT NULL,fornecedor_id uuid NOT NULL,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,total_centavos bigint NOT NULL,criado_por uuid,status text NOT NULL DEFAULT 'ABERTA',UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_pedidos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,solicitacao_id uuid,cotacao_id uuid,fornecedor_id uuid,obra_id uuid,local_empresa_id uuid,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,total_centavos bigint NOT NULL,criado_por uuid,numero bigint GENERATED ALWAYS AS IDENTITY,status text NOT NULL DEFAULT 'ABERTO',UNIQUE(empresa_id,id));
CREATE TABLE public.ew_compras_recebimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,pedido_id uuid NOT NULL,galpao text,operacao_id uuid UNIQUE NOT NULL,itens jsonb NOT NULL,criado_por uuid,estornado_em timestamptz,estornado_por uuid,estorno_motivo text,estorno_operacao_id uuid UNIQUE,estorno_detalhes jsonb,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,operacao_id uuid,observacao text,usuario_id uuid,local_estoque text,estorno_de_id uuid,criado_em timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ew_compras_estoque_empresa(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,local_empresa_id uuid,recebimento_id uuid,chave text,variacao_id uuid,galpao text,unidade text,comprimento_mm integer,quantidade_delta numeric,origem text DEFAULT 'RECEBIMENTO_PEDIDO',estorno_de_id uuid,criado_em timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ew_compras_recebimentos_movimentos(empresa_id uuid,recebimento_id uuid,chave text,movimento_obra_id uuid,movimento_empresa_id uuid,PRIMARY KEY(empresa_id,recebimento_id,chave));
CREATE TABLE public.ew_nfe_recebimentos(empresa_id uuid,obra_id uuid,despesa_item_id uuid,estornado_em timestamptz,variacao_id uuid,comprimento_mm integer,unidade text);
CREATE TABLE public.ew_obra_despesas_itens(id uuid,despesa_id uuid);
CREATE TABLE public.ew_obra_despesas(id uuid,fornecedor text,status text);
-- Restrições por empresa já instaladas em produção; reproduzidas na fixture.
ALTER TABLE public.ew_compras_solicitacoes ADD FOREIGN KEY(empresa_id,obra_id) REFERENCES public.obras(empresa_id,id),ADD FOREIGN KEY(empresa_id,local_empresa_id) REFERENCES public.ew_compras_locais_empresa(empresa_id,id);
ALTER TABLE public.ew_compras_cotacoes ADD FOREIGN KEY(empresa_id,solicitacao_id) REFERENCES public.ew_compras_solicitacoes(empresa_id,id),ADD FOREIGN KEY(empresa_id,fornecedor_id) REFERENCES public.ew_fornecedores(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD FOREIGN KEY(empresa_id,solicitacao_id) REFERENCES public.ew_compras_solicitacoes(empresa_id,id),ADD FOREIGN KEY(empresa_id,cotacao_id) REFERENCES public.ew_compras_cotacoes(empresa_id,id),ADD FOREIGN KEY(empresa_id,fornecedor_id) REFERENCES public.ew_fornecedores(empresa_id,id),ADD FOREIGN KEY(empresa_id,obra_id) REFERENCES public.obras(empresa_id,id),ADD FOREIGN KEY(empresa_id,local_empresa_id) REFERENCES public.ew_compras_locais_empresa(empresa_id,id);
ALTER TABLE public.ew_compras_recebimentos ADD FOREIGN KEY(empresa_id,pedido_id) REFERENCES public.ew_compras_pedidos(empresa_id,id);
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
DO $$ DECLARE r record;BEGIN FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('ew_compras_criar_solicitacao','ew_compras_criar_cotacao','ew_compras_criar_pedido','ew_compras_receber_pedido','ew_compras_estornar_recebimento') LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon',r.f);EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated',r.f);END LOOP;END $$;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE TABLE public.test_fluxo_compras(pedido_id uuid,operacao_id uuid);
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; o uuid:=gen_random_uuid(); l uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); f uuid:=gen_random_uuid(); f2 uuid:=gen_random_uuid(); s uuid; q uuid; ped uuid; rec1 uuid; rec2 uuid; op uuid:=gen_random_uuid(); op2 uuid:=gen_random_uuid(); op3 uuid:=gen_random_uuid(); op4 uuid:=gen_random_uuid(); est uuid:=gen_random_uuid(); mov uuid; dep uuid; r jsonb; itens jsonb; precos jsonb; seis jsonb:='[{"chave":"A","quantidade":6}]'; quatro jsonb:='[{"chave":"A","quantidade":4}]'; negado boolean;
BEGIN
 INSERT INTO public.obras VALUES(o,e,NULL); INSERT INTO public.ew_compras_locais_empresa VALUES(l,e,true);
 INSERT INTO public.ew_fornecedores VALUES(f,e,'Fornecedor teste',true),(f2,b,'Outra empresa',true);
 INSERT INTO public.ew_materiais_variacoes VALUES(m,e,true,'perfil',NULL);
 INSERT INTO public.ew_locais_fisicos VALUES(e,'AFOGADOS',true),(e,'IMBIRIBEIRA',true);
 itens:=jsonb_build_array(jsonb_build_object('chave','A','variacao_id',m,'quantidade',10,'unidade','BARRA','comprimento_mm',6000));
 precos:='[{"chave":"A","preco_unitario_centavos":10000}]';
 r:=public.ew_compras_criar_solicitacao(e,o,NULL,itens,'Homologação',op);s:=(r->>'id')::uuid;
 r:=public.ew_compras_criar_solicitacao(e,o,NULL,itens,'Homologação',op);IF NOT (r->>'repetida')::boolean THEN RAISE EXCEPTION 'Solicitação duplicada';END IF;
 negado:=false;BEGIN PERFORM public.ew_compras_criar_cotacao(s,f2,precos,gen_random_uuid());EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Fornecedor inválido%';END;IF NOT negado THEN RAISE EXCEPTION 'Fornecedor cruzado aceito';END IF;
 r:=public.ew_compras_criar_cotacao(s,f,precos,op2);q:=(r->>'id')::uuid;IF (r->>'total_centavos')::bigint<>100000 THEN RAISE EXCEPTION 'Cotação incorreta';END IF;
 r:=public.ew_compras_criar_cotacao(s,f,precos,op2);IF NOT (r->>'repetida')::boolean THEN RAISE EXCEPTION 'Cotação duplicada';END IF;
 r:=public.ew_compras_criar_pedido(q,op3);ped:=(r->>'id')::uuid;
 r:=public.ew_compras_criar_pedido(q,op3);IF NOT (r->>'repetida')::boolean OR (SELECT count(*) FROM public.ew_compras_pedidos WHERE solicitacao_id=s)<>1 THEN RAISE EXCEPTION 'Pedido duplicado';END IF;
 PERFORM set_config('test.flags','compras.receber',true);
 negado:=false;BEGIN PERFORM public.ew_compras_receber_pedido(ped,'AFOGADOS',seis,op4);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;IF NOT negado THEN RAISE EXCEPTION 'Recebimento sem estoque.receber';END IF;
 PERFORM set_config('test.flags','all',true);
 r:=public.ew_compras_receber_pedido(ped,'AFOGADOS',seis,op4);rec1:=(r->>'id')::uuid;IF r->>'status'<>'PARCIAL' THEN RAISE EXCEPTION 'Parcial incorreto';END IF;
 r:=public.ew_compras_receber_pedido(ped,'AFOGADOS',seis,op4);IF NOT (r->>'repetida')::boolean THEN RAISE EXCEPTION 'Recebimento duplicado';END IF;
 negado:=false;BEGIN PERFORM public.ew_compras_receber_pedido(ped,'AFOGADOS','[{"chave":"A","quantidade":5}]',gen_random_uuid());EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Quantidade inválida%';END;IF NOT negado THEN RAISE EXCEPTION 'Recebimento acima do saldo';END IF;
 r:=public.ew_compras_receber_pedido(ped,'AFOGADOS',quatro,gen_random_uuid());rec2:=(r->>'id')::uuid;IF r->>'status'<>'CONCLUIDO' OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o)<>10 THEN RAISE EXCEPTION 'Recebimento integral incorreto';END IF;
 SELECT movimento_obra_id INTO STRICT mov FROM public.ew_compras_recebimentos_movimentos WHERE recebimento_id=rec2;
 INSERT INTO public.ew_estoque_obras_movimentos(empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,origem,local_estoque) VALUES(e,o,m,6000,'BARRA',-1,'PLANO_CORTE','AFOGADOS') RETURNING id INTO dep;
 negado:=false;BEGIN PERFORM public.ew_compras_estornar_recebimento(rec2,'Estorno com dependência',est);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Existe saída/transferência%';END;IF NOT negado THEN RAISE EXCEPTION 'Estorno com consumo permitido';END IF;
 INSERT INTO public.ew_estoque_obras_movimentos(empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,origem,local_estoque,estorno_de_id) VALUES(e,o,m,6000,'BARRA',1,'ESTORNO','AFOGADOS',dep);
 r:=public.ew_compras_estornar_recebimento(rec2,'Estorno após dependência',est);IF r->>'pedido_status'<>'PARCIAL' OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o)<>6 THEN RAISE EXCEPTION 'Estorno parcial incorreto';END IF;
 r:=public.ew_compras_estornar_recebimento(rec2,'Estorno após dependência',est);IF NOT (r->>'repetida')::boolean THEN RAISE EXCEPTION 'Estorno duplicado';END IF;
 r:=public.ew_compras_estornar_recebimento(rec1,'Estornar primeiro recebimento',gen_random_uuid());IF r->>'pedido_status'<>'ABERTO' OR (SELECT sum(quantidade_delta) FROM public.ew_estoque_obras_movimentos WHERE obra_id=o)<>0 THEN RAISE EXCEPTION 'Reabertura incorreta';END IF;
 IF (SELECT total_centavos FROM public.ew_compras_pedidos WHERE id=ped)<>100000 THEN RAISE EXCEPTION 'Estorno físico alterou compromisso';END IF;
 -- Preparar pedido do estoque empresarial para duas sessões concorrentes.
 r:=public.ew_compras_criar_solicitacao(e,NULL,l,itens,'Concorrência',gen_random_uuid());s:=(r->>'id')::uuid;
 r:=public.ew_compras_criar_cotacao(s,f,precos,gen_random_uuid());q:=(r->>'id')::uuid;
 r:=public.ew_compras_criar_pedido(q,gen_random_uuid());ped:=(r->>'id')::uuid;
 INSERT INTO public.test_fluxo_compras VALUES(ped,gen_random_uuid());
 PERFORM set_config('test.session','expired',true);negado:=false;BEGIN PERFORM public.ew_compras_receber_pedido(ped,'IMBIRIBEIRA',seis,gen_random_uuid());EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sessão inválida%';END;IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida aceita';END IF;
END $$;
SELECT 'OK: cinco RPCs de compras, pedido, recebimento parcial e estorno' AS resultado;
