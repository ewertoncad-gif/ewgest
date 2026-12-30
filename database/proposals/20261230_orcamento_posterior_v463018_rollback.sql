-- ============================================================================
-- ROLLBACK — EWGEST v46.30.18
-- Reverte database/proposals/20261230_orcamento_posterior_v463018.sql
-- restaurando as 5 RPCs de recebimento/despesa à definição exata pré-v46.30.18
-- e removendo ew_cadastrar_orcamento_obra_posterior, sem apagar dados reais.
-- ============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.ew_cadastrar_orcamento_obra_posterior(uuid, uuid, jsonb, jsonb, uuid);

CREATE OR REPLACE FUNCTION public.ew_receber_materiais_almox(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_categoria text,
  p_valor numeric,
  p_fornecedor text,
  p_numero_documento text,
  p_data_documento date,
  p_observacoes text,
  p_local_estoque text,
  p_itens jsonb,
  p_operacao_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();
 v_local text:=upper(btrim(coalesce(p_local_estoque,'')));
 v_previous public.ew_obra_despesas%rowtype;
 v_despesa_id uuid;v_item_id uuid;v_mov_id uuid;
 v_row jsonb;v_var public.ew_materiais_variacoes%rowtype;
 v_codigo text;v_descricao text;v_unidade text;v_length integer;
 v_qty numeric;v_subtotal numeric;v_sum numeric:=0;v_count integer:=0;
begin
 PERFORM public.ew_exigir_permissao('estoque.receber');
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_empresa_id is null or p_obra_id is null or p_operacao_id is null
  or not exists(select 1 from public.usuarios_empresas u
   where u.usuario_id=v_uid and u.empresa_id=p_empresa_id and public.ew_pode(p_empresa_id,'estoque.receber'))
 then raise exception 'Acesso não autorizado ao recebimento.';end if;
 if p_categoria not in ('aluminio','acessorios') or p_valor is null
    or p_valor<=0 or p_valor>999999999999.99 or p_valor<>round(p_valor,2)
    or p_data_documento is null
    or char_length(btrim(coalesce(p_numero_documento,''))) not between 1 and 100
    or length(coalesce(p_observacoes,''))>1000
    or jsonb_typeof(p_itens) is distinct from 'array'
    or jsonb_array_length(p_itens) not between 1 and 100
 then raise exception 'Nota ou itens recebidos inválidos.';end if;
 if not exists(select 1 from public.ew_fornecedores f where f.empresa_id=p_empresa_id
    and f.nome=p_fornecedor and f.ativo)
 then raise exception 'Selecione fornecedor cadastrado e ativo.';end if;
 if not exists(select 1 from public.ew_locais_fisicos l where l.empresa_id=p_empresa_id
    and l.nome=v_local and l.ativo)
 then raise exception 'Selecione galpão de destino ativo.';end if;
 if not exists(select 1 from public.ew_obra_orcamento o
    where o.empresa_id=p_empresa_id and o.obra_id=p_obra_id)
  or not exists(select 1 from public.ew_estoques_locais l where l.empresa_id=p_empresa_id
    and l.obra_id=p_obra_id and l.excluido_em is null)
 then raise exception 'Obra sem orçamento ou estoque ativo.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_operacao_id::text,541889));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   p_empresa_id::text||'|'||p_obra_id::text||'|'||p_categoria||'|'||
   lower(btrim(coalesce(p_fornecedor,'')))||'|'||lower(btrim(p_numero_documento)),541890));
 select * into v_previous from public.ew_obra_despesas d
  where d.empresa_id=p_empresa_id and d.operacao_id=p_operacao_id;
 if found then
   if v_previous.obra_id<>p_obra_id or v_previous.categoria<>p_categoria
      or v_previous.valor<>p_valor or v_previous.status<>'aprovada'
   then raise exception 'Identificador já utilizado para outro lançamento.';end if;
   select count(*) into v_count
    from public.ew_nfe_recebimentos n
    join public.ew_obra_despesas_itens i on i.id=n.despesa_item_id
    where i.despesa_id=v_previous.id and n.empresa_id=p_empresa_id;
   if v_count<>jsonb_array_length(p_itens) then
    raise exception 'Operação anterior incompleta; confira antes de repetir.';end if;
   return jsonb_build_object('id',v_previous.id,'ja_registrado',true);
 end if;
 if exists(select 1 from public.ew_obra_despesas d where d.empresa_id=p_empresa_id
   and d.obra_id=p_obra_id and d.status='aprovada' and d.categoria=p_categoria
   and lower(btrim(d.numero_documento))=lower(btrim(p_numero_documento))
   and lower(btrim(d.fornecedor))=lower(btrim(p_fornecedor)))
 then raise exception 'Já existe nota com este número, fornecedor e categoria nesta obra.';end if;

 for v_row in select value from jsonb_array_elements(p_itens) loop
   if jsonb_typeof(v_row) is distinct from 'object' or
     jsonb_typeof(v_row->'quantidade') is distinct from 'number' or
     jsonb_typeof(v_row->'valor_total') is distinct from 'number' or
     jsonb_typeof(v_row->'variacao_id') is distinct from 'string'
   then raise exception 'Linha de material incompleta.';end if;
   v_qty:=(v_row->>'quantidade')::numeric;
   v_subtotal:=(v_row->>'valor_total')::numeric;
   if v_qty<=0 or v_qty>1000000 or v_qty<>round(v_qty,3)
      or v_subtotal<0 or v_subtotal>999999999999.99 or v_subtotal<>round(v_subtotal,2)
   then raise exception 'Quantidade ou valor do material inválido.';end if;
   select * into v_var from public.ew_materiais_variacoes v
    where v.id=(v_row->>'variacao_id')::uuid and v.empresa_id=p_empresa_id and v.ativo;
   if not found or (p_categoria='aluminio' and v_var.tipo<>'perfil')
     or (p_categoria='acessorios' and v_var.tipo<>'acessorio')
   then raise exception 'Material ou cor incompatível com a categoria.';end if;
   if not exists(select 1 from public.ew_cem_obras_materiais m
     where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id and m.variacao_id=v_var.id)
   then raise exception 'O material não está previsto nesta obra.';end if;
   if v_var.tipo='perfil' then
    if jsonb_typeof(v_row->'comprimento_mm') is distinct from 'number'
    then raise exception 'Informe o comprimento da barra.';end if;
    v_length:=(v_row->>'comprimento_mm')::integer;
    if v_length not between 100 and 20000 or v_qty<>trunc(v_qty)
    then raise exception 'Perfis exigem barras inteiras e comprimento válido.';end if;
   elsif v_row->>'comprimento_mm' is not null
   then raise exception 'Acessórios não possuem comprimento de barra.';end if;
   v_count:=v_count+1;v_sum:=v_sum+v_subtotal;
 end loop;
 if v_sum<>p_valor then raise exception 'A soma dos itens não confere com a nota.';end if;

 insert into public.ew_obra_despesas
 (empresa_id,obra_id,categoria,valor,origem,fornecedor,numero_documento,
  data_documento,status,observacoes,criado_por,aprovado_por,aprovado_em,operacao_id)
 values(p_empresa_id,p_obra_id,p_categoria,p_valor,'manual',p_fornecedor,btrim(p_numero_documento),
  p_data_documento,'aprovada',coalesce(p_observacoes,''),v_uid,v_uid,now(),p_operacao_id)
 returning id into v_despesa_id;
 for v_row in select value from jsonb_array_elements(p_itens) loop
  select * into v_var from public.ew_materiais_variacoes v
   where v.id=(v_row->>'variacao_id')::uuid and v.empresa_id=p_empresa_id and v.ativo;
  v_qty:=(v_row->>'quantidade')::numeric;
  v_subtotal:=(v_row->>'valor_total')::numeric;
  if v_var.tipo='perfil' then
   select p.codigo,p.descricao into v_codigo,v_descricao from public.ew_perfis p
    where p.id=v_var.perfil_id and p.empresa_id=p_empresa_id;
   v_unidade:='BARRA';v_length:=(v_row->>'comprimento_mm')::integer;
  else
   select a.codigo,a.descricao,
    case when upper(btrim(a.unidade_item)) in ('PEÇA','PECA','PÇ','PÇS') then 'PC'
     when upper(btrim(a.unidade_item)) in ('PAR','PARES') then 'PR'
     when upper(btrim(a.unidade_item)) in ('METRO','M') then 'MT'
     when upper(btrim(a.unidade_item))='UNIDADE' then 'UN'
     else upper(btrim(a.unidade_item)) end
   into v_codigo,v_descricao,v_unidade
   from public.ew_acessorios a
   where a.id=v_var.acessorio_id and a.empresa_id=p_empresa_id;
   v_length:=null;
   if v_unidade not in ('PC','PR','CJ','MT','KG','UN')
   then raise exception 'Unidade do acessório não suportada.';end if;
  end if;
  if v_codigo is null then raise exception 'Material sem cadastro.';end if;
  if v_unidade in ('PC','UN','PR','CJ','CX') and v_qty<>trunc(v_qty) then
   raise exception 'Acessorios em % exigem quantidade inteira (1, 2, 3...).',v_unidade;
  end if;
  insert into public.ew_obra_despesas_itens
  (despesa_id,empresa_id,codigo_fornecedor,descricao,unidade,quantidade,
    valor_unitario,valor_total,perfil_id,acessorio_id)
  values(v_despesa_id,p_empresa_id,left(v_codigo,120),left(v_descricao,500),
    v_unidade,v_qty,round(v_subtotal/v_qty,6),v_subtotal,v_var.perfil_id,v_var.acessorio_id)
  returning id into v_item_id;
  insert into public.ew_estoque_obras_movimentos
  (empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
   origem,operacao_id,observacao,usuario_id,local_estoque)
  values(p_empresa_id,p_obra_id,v_var.id,v_length,v_unidade,v_qty,
   'COMPRA',gen_random_uuid(),'Recebimento NF '||left(p_numero_documento,75),
   v_uid,v_local)
  returning id into v_mov_id;
  insert into public.ew_nfe_recebimentos
  (empresa_id,obra_id,despesa_item_id,variacao_id,comprimento_mm,unidade,
   quantidade,local_estoque,movimento_id,usuario_id)
  values(p_empresa_id,p_obra_id,v_item_id,v_var.id,v_length,v_unidade,
   v_qty,v_local,v_mov_id,v_uid);
 end loop;
 return jsonb_build_object('id',v_despesa_id,'ja_registrado',false,
   'itens_recebidos',v_count,'obra_id',p_obra_id);
end
$function$;

CREATE OR REPLACE FUNCTION public.ew_insumos_receber(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_categoria text,
  p_valor numeric,
  p_fornecedor text,
  p_numero_documento text,
  p_data_documento date,
  p_observacoes text,
  p_operacao_id uuid,
  p_itens jsonb,
  p_local_estoque text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();v_item jsonb;v_despesa uuid;v_despesa_item uuid;v_catalogo uuid;
 v_antiga public.ew_obra_despesas%rowtype;
 v_qtd numeric;v_subtotal numeric;v_total numeric:=0;v_count integer:=0;
 v_desc text;v_unit text;v_local text:=upper(btrim(coalesce(p_local_estoque,'')));
 v_cad public.ew_insumos_catalogo%rowtype;
begin
 IF NOT (public.ew_pode(p_empresa_id,'financeiro.despesas') AND public.ew_pode(p_empresa_id,'estoque.receber')) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: operação de estoque'; END IF;

 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_empresa_id is null or p_obra_id is null or p_operacao_id is null
  or not exists(select 1 from public.usuarios_empresas u where u.empresa_id=p_empresa_id
    and u.usuario_id=v_uid)
 then raise exception 'Usuário sem permissão para recebimento.';end if;
 if p_categoria not in ('vidros','outros') or p_valor is null or p_valor<=0
  or p_valor>999999999999.99 or p_valor<>round(p_valor,2)
  or p_data_documento is null or length(btrim(coalesce(p_numero_documento,''))) not between 1 and 100
  or length(coalesce(p_observacoes,''))>1000
  or jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 100
 then raise exception 'Categoria, valor ou itens de NF inválidos.';end if;
 if not exists(select 1 from public.ew_obra_orcamento b
    where b.empresa_id=p_empresa_id and b.obra_id=p_obra_id)
  or not exists(select 1 from public.ew_estoques_locais l
    where l.empresa_id=p_empresa_id and l.obra_id=p_obra_id and l.excluido_em is null)
 then raise exception 'Selecione obra com orçamento e estoque ativo.';end if;
 if not exists(select 1 from public.ew_locais_fisicos l
    where l.empresa_id=p_empresa_id and l.nome=v_local and l.ativo)
 then raise exception 'Galpão de recebimento não cadastrado/ativo.';end if;
 if not exists(select 1 from public.ew_fornecedores f
    where f.empresa_id=p_empresa_id and f.nome=p_fornecedor and f.ativo)
 then raise exception 'Selecione fornecedor ativo cadastrado.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_operacao_id::text,541889));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   p_empresa_id::text||'|'||p_obra_id::text||'|'||p_categoria||'|'||
   lower(btrim(p_fornecedor))||'|'||lower(btrim(p_numero_documento)),541890));
 select * into v_antiga from public.ew_obra_despesas d
 where d.empresa_id=p_empresa_id and d.operacao_id=p_operacao_id;
 if found then
  if v_antiga.obra_id<>p_obra_id or v_antiga.categoria<>p_categoria
   or v_antiga.valor<>p_valor or v_antiga.status<>'aprovada'
   then raise exception 'Identificador de operação reutilizado para outro documento.';end if;
  select count(*) into v_count from public.ew_insumos_movimentos m
   join public.ew_obra_despesas_itens i on i.id=m.despesa_item_id
   where i.despesa_id=v_antiga.id and m.empresa_id=p_empresa_id and m.origem='RECEBIMENTO';
  if v_count<>jsonb_array_length(p_itens) then
   raise exception 'Nota anterior não possui os itens físicos esperados.';end if;
  return jsonb_build_object('id',v_antiga.id,'ja_registrado',true);
 end if;
 if exists(select 1 from public.ew_obra_despesas d where d.empresa_id=p_empresa_id
  and d.obra_id=p_obra_id and d.status='aprovada' and d.categoria=p_categoria
  and lower(btrim(d.numero_documento))=lower(btrim(p_numero_documento))
  and lower(btrim(d.fornecedor))=lower(btrim(p_fornecedor)))
 then raise exception 'Nota já recebida deste fornecedor/categoria nesta obra.';end if;
 for v_item in select value from jsonb_array_elements(p_itens) loop
   if jsonb_typeof(v_item) is distinct from 'object'
    or jsonb_typeof(v_item->'quantidade') is distinct from 'number'
    or jsonb_typeof(v_item->'valor_total') is distinct from 'number'
   then raise exception 'Item da nota deve ter quantidade e subtotal numéricos.';end if;
   v_desc:=upper(btrim(pg_catalog.regexp_replace(coalesce(v_item->>'descricao',''),'\s+',' ','g')));
   v_unit:=btrim(coalesce(v_item->>'unidade',''));
   v_qtd:=(v_item->>'quantidade')::numeric;
   v_subtotal:=(v_item->>'valor_total')::numeric;
   if length(v_desc) not between 2 and 500
    or not exists(select 1 from public.ew_unidades_medida u where u.empresa_id=p_empresa_id and u.codigo=v_unit and u.ativo)
    or v_qtd<=0 or v_qtd>1000000 or v_qtd<>round(v_qtd,3)
    or (v_unit in ('PC','UN','CX','CJ','PR') and v_qtd<>trunc(v_qtd))
    or v_subtotal<0 or v_subtotal>999999999999.99 or v_subtotal<>round(v_subtotal,2)
   then raise exception 'Descrição, unidade, quantidade ou subtotal inválidos.';end if;
   v_count:=v_count+1;v_total:=v_total+v_subtotal;
 end loop;
 if v_total<>p_valor then raise exception 'A soma dos itens não confere com o valor da nota.';end if;
 insert into public.ew_obra_despesas(
  empresa_id,obra_id,categoria,valor,origem,fornecedor,numero_documento,data_documento,
  status,observacoes,criado_por,aprovado_por,aprovado_em,operacao_id
 ) values(
  p_empresa_id,p_obra_id,p_categoria,p_valor,'manual',p_fornecedor,btrim(p_numero_documento),
  p_data_documento,'aprovada',coalesce(p_observacoes,''),v_uid,v_uid,now(),p_operacao_id
 ) returning id into v_despesa;
 for v_item in select value from jsonb_array_elements(p_itens) loop
   v_desc:=upper(btrim(pg_catalog.regexp_replace(v_item->>'descricao','\s+',' ','g')));
   v_unit:=v_item->>'unidade';v_qtd:=(v_item->>'quantidade')::numeric;
   v_subtotal:=(v_item->>'valor_total')::numeric;
   insert into public.ew_insumos_catalogo(empresa_id,categoria,descricao,unidade,criado_por)
   values(p_empresa_id,p_categoria,v_desc,v_unit,v_uid)
   on conflict(empresa_id,categoria,descricao,unidade) do nothing;
   select * into v_cad from public.ew_insumos_catalogo c
    where c.empresa_id=p_empresa_id and c.categoria=p_categoria
     and c.descricao=v_desc and c.unidade=v_unit for update;
   if not found or not v_cad.ativo then raise exception 'Insumo desativado ou indisponível no catálogo.';end if;
   v_catalogo:=v_cad.id;
   insert into public.ew_obra_despesas_itens(
    despesa_id,empresa_id,codigo_fornecedor,descricao,unidade,quantidade,
    valor_unitario,valor_total,perfil_id,acessorio_id
   ) values(v_despesa,p_empresa_id,'',v_desc,v_unit,v_qtd,
     round(v_subtotal/v_qtd,6),v_subtotal,null,null)
   returning id into v_despesa_item;
   insert into public.ew_insumos_movimentos(
    empresa_id,obra_id,insumo_id,local_estoque,quantidade_delta,
    origem,despesa_item_id,operacao_id,observacao,usuario_id
   ) values(p_empresa_id,p_obra_id,v_catalogo,v_local,v_qtd,'RECEBIMENTO',
    v_despesa_item,p_operacao_id,'Recebimento NF '||left(p_numero_documento,70),v_uid);
 end loop;
 return jsonb_build_object('id',v_despesa,'ja_registrado',false,'itens',v_count,'estoque_fisico',true);
end
$function$;

CREATE OR REPLACE FUNCTION public.ew_receber_despesa_com_itens_almox(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_categoria text,
  p_valor numeric,
  p_fornecedor text,
  p_numero_documento text,
  p_data_documento date,
  p_observacoes text,
  p_operacao_id uuid,
  p_itens jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();v_item jsonb;v_despesa uuid;
 v_previous public.ew_obra_despesas%rowtype;
 v_qty numeric;v_subtotal numeric;v_total numeric:=0;
 v_descricao text;v_unidade text;v_count integer:=0;
begin
 PERFORM public.ew_exigir_permissao('estoque.receber');
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_empresa_id is null or p_obra_id is null or p_operacao_id is null
    or not exists(select 1 from public.usuarios_empresas u where u.empresa_id=p_empresa_id
      and u.usuario_id=v_uid and u.perfil='almoxarife')
 then raise exception 'Acesso não autorizado ao recebimento.';end if;
 if p_categoria not in ('vidros','outros') or p_valor is null
    or p_valor<=0 or p_valor>999999999999.99 or p_valor<>round(p_valor,2)
    or p_data_documento is null or
    length(btrim(coalesce(p_numero_documento,''))) not between 1 and 100
    or length(coalesce(p_observacoes,''))>1000
    or jsonb_typeof(p_itens) is distinct from 'array'
    or jsonb_array_length(p_itens) not between 1 and 100
 then raise exception 'Nota, categoria ou itens inválidos.';end if;
 if not exists(select 1 from public.ew_obra_orcamento o
      where o.empresa_id=p_empresa_id and o.obra_id=p_obra_id)
 then raise exception 'Obra sem orçamento cadastrado.';end if;
 if not exists(select 1 from public.ew_fornecedores f where f.empresa_id=p_empresa_id
      and f.nome=p_fornecedor and f.ativo)
 then raise exception 'Selecione um fornecedor ativo cadastrado.';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_operacao_id::text,541889));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   p_empresa_id::text||'|'||p_obra_id::text||'|'||p_categoria||'|'||
   lower(btrim(p_fornecedor))||'|'||lower(btrim(p_numero_documento)),541890));
 select * into v_previous from public.ew_obra_despesas d where d.empresa_id=p_empresa_id
   and d.operacao_id=p_operacao_id;
 if found then
   if v_previous.obra_id<>p_obra_id or v_previous.categoria<>p_categoria
      or v_previous.valor<>p_valor or v_previous.status<>'aprovada'
   then raise exception 'Identificador já utilizado para outro lançamento.';end if;
   select count(*) into v_count from public.ew_obra_despesas_itens i
     where i.despesa_id=v_previous.id and i.empresa_id=p_empresa_id;
   if v_count<>jsonb_array_length(p_itens) then
    raise exception 'Documento anterior não corresponde ao número de itens.';end if;
   return jsonb_build_object('id',v_previous.id,'ja_registrado',true);
 end if;
 if exists(select 1 from public.ew_obra_despesas d where d.empresa_id=p_empresa_id
     and d.obra_id=p_obra_id and d.status='aprovada' and d.categoria=p_categoria
     and lower(btrim(d.numero_documento))=lower(btrim(p_numero_documento))
     and lower(btrim(d.fornecedor))=lower(btrim(p_fornecedor)))
 then raise exception 'Esta nota já foi lançada para o fornecedor e categoria selecionados.';end if;

 for v_item in select value from jsonb_array_elements(p_itens) loop
   if jsonb_typeof(v_item) is distinct from 'object'
      or jsonb_typeof(v_item->'quantidade') is distinct from 'number'
      or jsonb_typeof(v_item->'valor_total') is distinct from 'number'
   then raise exception 'Item sem quantidade ou subtotal numérico.';end if;
   v_descricao:=btrim(coalesce(v_item->>'descricao',''));
   v_unidade:=btrim(coalesce(v_item->>'unidade',''));
   v_qty:=(v_item->>'quantidade')::numeric;
   v_subtotal:=(v_item->>'valor_total')::numeric;
   if char_length(v_descricao) not between 2 and 500
      or not exists(select 1 from public.ew_unidades_medida u where u.empresa_id=p_empresa_id and u.codigo=v_unidade and u.ativo)
      or v_qty<=0 or v_qty>1000000 or v_qty<>round(v_qty,3)
      or v_subtotal<0 or v_subtotal>999999999999.99
      or v_subtotal<>round(v_subtotal,2)
   then raise exception 'Descrição, unidade, quantidade ou valor inválido no item.';end if;
   v_total:=v_total+v_subtotal;
   v_count:=v_count+1;
 end loop;
 if v_total<>p_valor then raise exception 'A soma dos itens não corresponde ao total da nota.';end if;
 insert into public.ew_obra_despesas(
  empresa_id,obra_id,categoria,valor,origem,fornecedor,numero_documento,
  data_documento,status,observacoes,criado_por,aprovado_por,aprovado_em,operacao_id)
 values(p_empresa_id,p_obra_id,p_categoria,p_valor,'manual',p_fornecedor,
   btrim(p_numero_documento),p_data_documento,'aprovada',coalesce(p_observacoes,''),
   v_uid,v_uid,now(),p_operacao_id)
 returning id into v_despesa;
 for v_item in select value from jsonb_array_elements(p_itens) loop
   v_qty:=(v_item->>'quantidade')::numeric;
   v_subtotal:=(v_item->>'valor_total')::numeric;
   insert into public.ew_obra_despesas_itens(
     despesa_id,empresa_id,codigo_fornecedor,descricao,unidade,quantidade,
     valor_unitario,valor_total,perfil_id,acessorio_id)
   values(v_despesa,p_empresa_id,'',left(btrim(v_item->>'descricao'),500),
     v_item->>'unidade',v_qty,round(v_subtotal/v_qty,6),v_subtotal,null,null);
 end loop;
 return jsonb_build_object('id',v_despesa,'ja_registrado',false,
   'itens_recebidos',v_count,'sem_estoque_fisico',true);
end
$function$;

CREATE OR REPLACE FUNCTION public.ew_submeter_nfe_almox(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_categoria text,
  p_valor numeric,
  p_fornecedor text,
  p_numero_documento text,
  p_data_documento date,
  p_chave_nfe text,
  p_itens jsonb,
  p_observacoes text,
  p_operacao_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_uid uuid:=auth.uid();v_id uuid;v_antigo uuid;v_item jsonb;
v_q numeric;v_unit numeric;v_total numeric;v_chave text;
BEGIN
 IF NOT coalesce(public.ew_pode(p_empresa_id,'estoque.receber'),false) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: estoque.receber' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
   WHERE ue.usuario_id=v_uid AND ue.empresa_id=p_empresa_id AND ue.perfil='almoxarife')
 THEN RAISE EXCEPTION 'Somente almoxarife autorizado pode enviar NF-e.';END IF;
 IF p_operacao_id IS NULL OR p_obra_id IS NULL OR
  NOT EXISTS(SELECT 1 FROM public.ew_obra_orcamento b WHERE b.empresa_id=p_empresa_id AND b.obra_id=p_obra_id)
 THEN RAISE EXCEPTION 'Obra sem orçamento financeiro identificado.';END IF;
 v_chave:=nullif(btrim(coalesce(p_chave_nfe,'')),'');
 IF v_chave IS NULL OR v_chave !~ '^[0-9]{44}$' OR
   p_categoria NOT IN ('aluminio','acessorios','vidros','outros') OR
   p_valor IS NULL OR p_valor<=0 OR p_valor>999999999999.99 OR p_valor<>round(p_valor,2) OR
   length(btrim(coalesce(p_fornecedor,''))) NOT BETWEEN 1 AND 240 OR
   length(btrim(coalesce(p_numero_documento,''))) NOT BETWEEN 1 AND 100 OR
   p_data_documento IS NULL OR length(coalesce(p_observacoes,''))>1000 OR
   jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 500
 THEN RAISE EXCEPTION 'Nota fiscal incompleta ou inválida.';END IF;
 SELECT id INTO v_antigo FROM public.ew_obra_despesas WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF v_antigo IS NOT NULL THEN RETURN jsonb_build_object('id',v_antigo,'ja_registrado',true);END IF;
 INSERT INTO public.ew_obra_despesas(
 empresa_id,obra_id,categoria,valor,fornecedor,numero_documento,data_documento,origem,
 chave_nfe,status,observacoes,criado_por,operacao_id)
 VALUES(p_empresa_id,p_obra_id,p_categoria,p_valor,btrim(p_fornecedor),
 btrim(p_numero_documento),p_data_documento,'nfe_xml',v_chave,'pendente',coalesce(p_observacoes,''),v_uid,p_operacao_id)
 RETURNING id INTO v_id;
 FOR v_item IN SELECT value FROM jsonb_array_elements(p_itens) LOOP
  IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' OR
     jsonb_typeof(v_item->'quantidade') IS DISTINCT FROM 'number' OR
     jsonb_typeof(v_item->'valor_unitario') IS DISTINCT FROM 'number' OR
     jsonb_typeof(v_item->'valor_total') IS DISTINCT FROM 'number'
  THEN RAISE EXCEPTION 'Item da NF-e inválido.';END IF;
  v_q:=(v_item->>'quantidade')::numeric;
  v_unit:=(v_item->>'valor_unitario')::numeric;
  v_total:=(v_item->>'valor_total')::numeric;
  IF v_q<=0 OR v_q>1e9 OR v_unit<0 OR v_unit>1e9 OR v_total<0 OR v_total>1e11
  THEN RAISE EXCEPTION 'Quantidade ou preço da NF-e inválido.';END IF;
  INSERT INTO public.ew_obra_despesas_itens(
   despesa_id,empresa_id,codigo_fornecedor,descricao,unidade,quantidade,valor_unitario,valor_total)
  VALUES(v_id,p_empresa_id,left(coalesce(v_item->>'codigo',''),120),
   left(coalesce(v_item->>'descricao',''),500),left(coalesce(v_item->>'unidade',''),30),
   v_q,v_unit,v_total);
 END LOOP;
 RETURN jsonb_build_object('id',v_id,'status','pendente','valor',p_valor,'itens',jsonb_array_length(p_itens));
END;
$function$;

CREATE OR REPLACE FUNCTION public.ew_registrar_despesa_financeira(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_categoria text,
  p_valor numeric,
  p_fornecedor text,
  p_numero_documento text,
  p_data_documento date,
  p_origem text,
  p_chave_nfe text,
  p_itens jsonb,
  p_observacoes text,
  p_operacao_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid:=auth.uid();v_id uuid;v_linha jsonb;v_perfil uuid;v_acessorio uuid;
 v_qtd numeric;v_preco numeric;v_total numeric;
 v_chave text:=nullif(btrim(coalesce(p_chave_nfe,'')),'');
 v_antigo uuid;
BEGIN
 PERFORM public.ew_exigir_permissao('financeiro.despesas');
 PERFORM public.ew_exigir_sessao_atual();
 IF p_origem='manual' AND p_categoria IN ('vidros','outros') THEN
   RAISE EXCEPTION 'Vidros e outros insumos: registre a nota pelo Recebimento físico da versão atualizada.';
 END IF;
 IF v_uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
  WHERE ue.usuario_id=v_uid AND ue.empresa_id=p_empresa_id AND public.ew_pode(p_empresa_id,'financeiro.despesas'))
 THEN RAISE EXCEPTION 'Somente ADM registra despesas financeiras.';END IF;
 IF p_operacao_id IS NULL OR p_obra_id IS NULL OR
   NOT EXISTS(SELECT 1 FROM public.ew_obra_orcamento
   WHERE obra_id=p_obra_id AND empresa_id=p_empresa_id)
 THEN RAISE EXCEPTION 'Selecione uma obra com orçamento registrado.';END IF;
 IF p_categoria NOT IN ('aluminio','acessorios','vidros','outros') OR
    p_valor IS NULL OR p_valor<=0 OR p_valor>999999999999.99 OR
    p_valor<>round(p_valor,2) OR p_origem NOT IN ('manual','nfe_xml') OR
    length(coalesce(p_fornecedor,''))>240 OR length(coalesce(p_numero_documento,''))>100 OR
    length(coalesce(p_observacoes,''))>1000 THEN
  RAISE EXCEPTION 'Dados financeiros da despesa inválidos.';END IF;
 IF v_chave IS NOT NULL AND v_chave !~ '^[0-9]{44}$' THEN RAISE EXCEPTION 'Chave da NF-e inválida (44 dígitos).';END IF;
 IF p_origem='nfe_xml' AND v_chave IS NULL THEN RAISE EXCEPTION 'XML sem chave NF-e identificada.';END IF;
 IF jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens)>500
 THEN RAISE EXCEPTION 'Itens da despesa inválidos.';END IF;
 SELECT id INTO v_antigo FROM public.ew_obra_despesas WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF v_antigo IS NOT NULL THEN RETURN jsonb_build_object('id',v_antigo,'ja_registrado',true);END IF;
 INSERT INTO public.ew_obra_despesas(
 empresa_id,obra_id,categoria,valor,fornecedor,numero_documento,data_documento,
 origem,chave_nfe,status,observacoes,criado_por,aprovado_por,aprovado_em,operacao_id)
 VALUES(p_empresa_id,p_obra_id,p_categoria,p_valor,coalesce(p_fornecedor,''),
 coalesce(p_numero_documento,''),p_data_documento,p_origem,v_chave,
 'aprovada',coalesce(p_observacoes,''),v_uid,v_uid,now(),p_operacao_id)
 RETURNING id INTO v_id;
 FOR v_linha IN SELECT value FROM jsonb_array_elements(p_itens) LOOP
  IF jsonb_typeof(v_linha) IS DISTINCT FROM 'object' OR
     jsonb_typeof(v_linha->'quantidade') IS DISTINCT FROM 'number' OR
     jsonb_typeof(v_linha->'valor_unitario') IS DISTINCT FROM 'number' OR
     jsonb_typeof(v_linha->'valor_total') IS DISTINCT FROM 'number'
  THEN RAISE EXCEPTION 'Item incompleto na nota.';END IF;
  v_qtd:=(v_linha->>'quantidade')::numeric;
  v_preco:=(v_linha->>'valor_unitario')::numeric;
  v_total:=(v_linha->>'valor_total')::numeric;
  IF v_qtd<=0 OR v_qtd>1e9 OR v_preco<0 OR v_preco>1e9 OR v_total<0 OR v_total>1e11
  THEN RAISE EXCEPTION 'Quantidade ou preço inválido no XML.'; END IF;
  v_perfil:=nullif(v_linha->>'perfil_id','')::uuid;
  v_acessorio:=nullif(v_linha->>'acessorio_id','')::uuid;
  IF v_perfil IS NOT NULL AND v_acessorio IS NOT NULL
  THEN RAISE EXCEPTION 'Item com duas classificações.';END IF;
  IF v_perfil IS NOT NULL AND (p_categoria<>'aluminio' OR NOT EXISTS(
    SELECT 1 FROM public.ew_perfis WHERE id=v_perfil AND empresa_id=p_empresa_id))
  THEN RAISE EXCEPTION 'Perfil não encontrado no catálogo da empresa.';END IF;
  IF v_acessorio IS NOT NULL AND (p_categoria<>'acessorios' OR NOT EXISTS(
    SELECT 1 FROM public.ew_acessorios WHERE id=v_acessorio AND empresa_id=p_empresa_id))
  THEN RAISE EXCEPTION 'Acessório não encontrado no catálogo da empresa.';END IF;
  INSERT INTO public.ew_obra_despesas_itens(
   despesa_id,empresa_id,codigo_fornecedor,descricao,unidade,quantidade,valor_unitario,valor_total,perfil_id,acessorio_id)
  VALUES(v_id,p_empresa_id,left(coalesce(v_linha->>'codigo',''),120),
   left(coalesce(v_linha->>'descricao',''),500),
   left(coalesce(v_linha->>'unidade',''),30),v_qtd,v_preco,v_total,v_perfil,v_acessorio);
 END LOOP;
 RETURN jsonb_build_object('id',v_id,'ja_registrado',false,'valor',p_valor,'itens',jsonb_array_length(p_itens));
END;
$function$;

COMMIT;
