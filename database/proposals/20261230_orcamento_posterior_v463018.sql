-- ============================================================================
-- EWGEST v46.30.18 — Importação CEM sem valores financeiros ("Cadastrar depois")
-- e preenchimento posterior pelo módulo Financeiro das obras.
--
-- IMPORTANTE:
--   - Proposta SQL versionada. NÃO aplicar em produção sem autorização explícita.
--   - Não altera tabelas existentes nem cria valores financeiros fictícios (R$ 0,00).
--   - Preserva integralmente dados, históricos, estoques, permissões e integração OMIE.
--   - Rollback completo em:
--     database/proposals/20261230_orcamento_posterior_v463018_rollback.sql
-- ============================================================================

BEGIN;

-- 1. Liberar recebimentos e registro de despesas para obras ativas mesmo enquanto
--    o orçamento ainda não foi informado (exige obra ativa da empresa, sem bloquear
--    pela ausência de linha em public.ew_obra_orcamento).
--    Faturamento (ew_registrar_faturamento_financeiro) continua exigindo orçamento.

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
 if not exists(select 1 from public.obras o
    where o.empresa_id=p_empresa_id and o.id=p_obra_id and o.arquivada_em is null)
  or not exists(select 1 from public.ew_estoques_locais l where l.empresa_id=p_empresa_id
    and l.obra_id=p_obra_id and l.excluido_em is null)
 then raise exception 'Obra sem cadastro ou estoque ativo.';end if;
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
 if not exists(select 1 from public.obras o
    where o.empresa_id=p_empresa_id and o.id=p_obra_id and o.arquivada_em is null)
  or not exists(select 1 from public.ew_estoques_locais l
    where l.empresa_id=p_empresa_id and l.obra_id=p_obra_id and l.excluido_em is null)
 then raise exception 'Selecione obra e estoque ativos.';end if;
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
 if not exists(select 1 from public.obras o
      where o.empresa_id=p_empresa_id and o.id=p_obra_id and o.arquivada_em is null)
 then raise exception 'Obra não encontrada ou arquivada.';end if;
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
  NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.empresa_id=p_empresa_id AND o.id=p_obra_id AND o.arquivada_em IS NULL)
 THEN RAISE EXCEPTION 'Obra não encontrada ou arquivada.';END IF;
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
   NOT EXISTS(SELECT 1 FROM public.obras o
   WHERE o.id=p_obra_id AND o.empresa_id=p_empresa_id AND o.arquivada_em IS NULL)
 THEN RAISE EXCEPTION 'Selecione uma obra ativa válida.';END IF;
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

-- 2. RPC transacional para cadastrar orçamento (e precificação por m² quando aplicável)
--    posteriormente pelo módulo Financeiro das obras, sem sobrescrever orçamentos já
--    existentes e sem alterar esquadrias, estoque, composições ou despesas.
CREATE OR REPLACE FUNCTION public.ew_cadastrar_orcamento_obra_posterior(
  p_empresa_id uuid,
  p_obra_id uuid,
  p_orcamento jsonb,
  p_precificacao jsonb DEFAULT NULL,
  p_operacao_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_valor numeric(14,2);
  v_aluminio numeric(14,2) := 0;
  v_acessorios numeric(14,2) := 0;
  v_vidros numeric(14,2) := 0;
  v_outros numeric(14,2) := 0;
  v_fabricacao numeric(14,2) := 0;
  v_instalacao numeric(14,2) := 0;
  v_soma numeric(14,2) := 0;
  v_linha jsonb;
  v_nivel text;
  v_empresa_faturamento text;
  v_base text;
  v_valor_linha numeric(14,2);
  v_faturar boolean;
  v_nivel_id uuid;
  v_faturadora_id uuid;
  v_existente_base text;
  v_indice integer := 0;
  v_esq_count integer := 0;
  v_fab_origem bigint := 0;
  v_inst_origem bigint := 0;
  v_comb bigint := 0;
  v_pcent integer;
  v_fab_atual bigint;
  v_inst_atual bigint;
  v_cat jsonb;
  v_item jsonb;
  v_esq_rec record;
  v_seen_esq uuid[] := ARRAY[]::uuid[];
  v_idx integer := 0;
  v_expected_errs integer;
  v_categoria_fab bigint;
  v_categoria_inst bigint;
  v_categoria_area numeric;
  v_revisao_id uuid;
  v_nome text;
  v_categoria_uuid uuid;
  v_cat_map jsonb := '{}'::jsonb;
  v_tipo_id uuid;
  v_categoria_nome text;
  v_request_hash text;
  v_existing_rev record;
  v_existing_orc numeric;
BEGIN
  IF NOT coalesce(public.ew_pode(p_empresa_id, 'obras.importar'), false) THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: obras.importar' USING ERRCODE = '42501';
  END IF;
  PERFORM public.ew_exigir_sessao_atual();
  IF v_uid IS NULL OR p_empresa_id IS NULL OR p_obra_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.usuarios_empresas ue
     WHERE ue.usuario_id = v_uid AND ue.empresa_id = p_empresa_id
       AND ue.perfil = 'administrador'
  ) THEN
    RAISE EXCEPTION 'Somente ADM autenticado pode cadastrar o orçamento da obra.';
  END IF;

  IF jsonb_typeof(p_orcamento) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Informe os dados do orçamento antes de salvar.';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('obra-orc-posterior|' || p_empresa_id::text || '|' || p_obra_id::text, 70281)
  );

  IF NOT EXISTS (
    SELECT 1 FROM public.obras o
     WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id AND o.arquivada_em IS NULL
     FOR UPDATE
  ) THEN
    RAISE EXCEPTION 'Obra não encontrada ou arquivada para esta empresa.';
  END IF;

  v_request_hash := md5(jsonb_build_object(
    'empresa_id', p_empresa_id,
    'obra_id', p_obra_id,
    'orcamento', p_orcamento,
    'precificacao', p_precificacao
  )::text);

  -- Idempotência e proteção contra sobrescrita de orçamento já existente.
  SELECT valor_total INTO v_existing_orc
    FROM public.ew_obra_orcamento
   WHERE empresa_id = p_empresa_id AND obra_id = p_obra_id;
  IF FOUND THEN
    IF p_operacao_id IS NOT NULL THEN
      SELECT id, operacao_hash, estado INTO v_existing_rev
        FROM public.ew_precificacao_revisoes
       WHERE empresa_id = p_empresa_id AND obra_id = p_obra_id AND operacao_id = p_operacao_id;
      IF FOUND AND v_existing_rev.operacao_hash = v_request_hash AND v_existing_rev.estado = 'aprovada' THEN
        RETURN jsonb_build_object(
          'ok', true,
          'ja_registrado', true,
          'obra_id', p_obra_id,
          'orcamento_gravado', true,
          'valor_total', v_existing_orc,
          'precificacao_gravada', true,
          'precificacao_revisao_id', v_existing_rev.id,
          'estoque_fisico_alterado', false
        );
      END IF;
    END IF;
    RAISE EXCEPTION 'Esta obra já possui orçamento cadastrado.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.ew_obra_faturamentos f
     WHERE f.empresa_id = p_empresa_id AND f.obra_id = p_obra_id AND f.status = 'emitido'
  ) THEN
    RAISE EXCEPTION 'A obra já possui faturamento emitido; orçamento não pode ser cadastrado por esta rotina.';
  END IF;

  IF jsonb_typeof(p_orcamento -> 'valor_total') IS DISTINCT FROM 'number' OR
     (p_orcamento ->> 'valor_total')::numeric <= 0 OR
     (p_orcamento ->> 'valor_total')::numeric > 999999999999.99 OR
     (p_orcamento ->> 'valor_total')::numeric <> round((p_orcamento ->> 'valor_total')::numeric, 2) THEN
    RAISE EXCEPTION 'Valor total do orçamento inválido.';
  END IF;
  v_valor := (p_orcamento ->> 'valor_total')::numeric;

  IF jsonb_typeof(p_orcamento -> 'niveis') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_orcamento -> 'niveis') NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Cadastre de 1 a 100 níveis para a obra.';
  END IF;

  FOR v_linha IN SELECT value FROM jsonb_array_elements(p_orcamento -> 'niveis') LOOP
    v_indice := v_indice + 1;
    v_nivel := upper(btrim(coalesce(v_linha ->> 'nivel', '')));
    v_empresa_faturamento := upper(btrim(coalesce(v_linha ->> 'empresa_faturamento', '')));
    v_base := v_linha ->> 'categoria_base';
    IF jsonb_typeof(v_linha) IS DISTINCT FROM 'object' OR
       char_length(v_nivel) NOT BETWEEN 2 AND 120 OR
       char_length(v_empresa_faturamento) NOT BETWEEN 2 AND 120 OR
       v_base IS NULL OR v_base NOT IN ('aluminio','acessorios','vidros','outros','fabricacao','instalacao') OR
       jsonb_typeof(v_linha -> 'valor') IS DISTINCT FROM 'number' OR
       jsonb_typeof(v_linha -> 'faturar') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'Nível ou empresa inválidos na linha %.', v_indice;
    END IF;
    v_valor_linha := (v_linha ->> 'valor')::numeric;
    IF v_valor_linha < 0 OR v_valor_linha > 999999999999.99 OR v_valor_linha <> round(v_valor_linha, 2) THEN
      RAISE EXCEPTION 'Valor inválido na linha %.', v_indice;
    END IF;
    v_faturar := (v_linha ->> 'faturar')::boolean;
    v_soma := v_soma + v_valor_linha;
    CASE v_base
      WHEN 'aluminio' THEN v_aluminio := v_aluminio + v_valor_linha;
      WHEN 'acessorios' THEN v_acessorios := v_acessorios + v_valor_linha;
      WHEN 'vidros' THEN v_vidros := v_vidros + v_valor_linha;
      WHEN 'outros' THEN v_outros := v_outros + v_valor_linha;
      WHEN 'fabricacao' THEN
        v_fabricacao := v_fabricacao + v_valor_linha;
        IF v_valor_linha > 0 AND v_faturar IS DISTINCT FROM true THEN
          RAISE EXCEPTION 'Níveis de fabricação e instalação precisam ser faturáveis.';
        END IF;
        v_fab_origem := v_fab_origem + (v_valor_linha * 100)::bigint;
      WHEN 'instalacao' THEN
        v_instalacao := v_instalacao + v_valor_linha;
        IF v_valor_linha > 0 AND v_faturar IS DISTINCT FROM true THEN
          RAISE EXCEPTION 'Níveis de fabricação e instalação precisam ser faturáveis.';
        END IF;
        v_inst_origem := v_inst_origem + (v_valor_linha * 100)::bigint;
    END CASE;
  END LOOP;

  IF v_soma <> v_valor THEN
    RAISE EXCEPTION 'A soma dos níveis (%) deve corresponder ao valor total da obra.', v_soma;
  END IF;

  SELECT count(*)::integer INTO v_esq_count
    FROM public.esquadrias e
   WHERE e.empresa_id = p_empresa_id AND e.obra_id = p_obra_id;

  v_comb := v_fab_origem + v_inst_origem;

  -- Quando há fabricação/instalação e a obra possui esquadrias, exige precificação validada.
  IF v_comb > 0 AND v_esq_count > 0 THEN
    IF p_operacao_id IS NULL THEN
      RAISE EXCEPTION 'Operação inválida para registrar a precificação.';
    END IF;
    IF p_precificacao IS NULL OR jsonb_typeof(p_precificacao) IS DISTINCT FROM 'object' OR
       jsonb_typeof(p_precificacao -> 'categorias') IS DISTINCT FROM 'array' OR
       jsonb_typeof(p_precificacao -> 'itens') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Informe a precificação por m² para níveis de fabricação e instalação.';
    END IF;
    IF jsonb_array_length(p_precificacao -> 'itens') <> v_esq_count OR
       jsonb_array_length(p_precificacao -> 'categorias') NOT BETWEEN 1 AND 150 THEN
      RAISE EXCEPTION 'Quantidade de itens/categorias da precificação não corresponde às esquadrias da obra.';
    END IF;
    IF p_precificacao ->> 'versao' IS DISTINCT FROM '1' THEN
      RAISE EXCEPTION 'Versão de precificação não reconhecida.';
    END IF;
    IF jsonb_typeof(p_precificacao -> 'fabricacao_original_centavos') IS DISTINCT FROM 'number' OR
       jsonb_typeof(p_precificacao -> 'instalacao_original_centavos') IS DISTINCT FROM 'number' OR
       jsonb_typeof(p_precificacao -> 'fabricacao_distribuida_centavos') IS DISTINCT FROM 'number' OR
       jsonb_typeof(p_precificacao -> 'instalacao_distribuida_centavos') IS DISTINCT FROM 'number' OR
       jsonb_typeof(p_precificacao -> 'percentual_fabricacao_bp') IS DISTINCT FROM 'number' OR
       jsonb_typeof(p_precificacao -> 'percentual_ajustado') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'Distribuição de precificação sem os campos obrigatórios.';
    END IF;
    IF (p_precificacao ->> 'fabricacao_original_centavos')::numeric <> v_fab_origem OR
       (p_precificacao ->> 'instalacao_original_centavos')::numeric <> v_inst_origem THEN
      RAISE EXCEPTION 'Valores originais da precificação divergem do orçamento informado.';
    END IF;
    v_pcent := (p_precificacao ->> 'percentual_fabricacao_bp')::integer;
    IF v_pcent NOT BETWEEN 0 AND 10000 OR (p_precificacao ->> 'percentual_fabricacao_bp')::numeric <> v_pcent THEN
      RAISE EXCEPTION 'Percentual de fabricação inválido.';
    END IF;
    v_fab_atual := (p_precificacao ->> 'fabricacao_distribuida_centavos')::bigint;
    v_inst_atual := (p_precificacao ->> 'instalacao_distribuida_centavos')::bigint;
    IF v_fab_atual < 0 OR v_inst_atual < 0 OR v_fab_atual + v_inst_atual <> v_comb OR
       (p_precificacao ->> 'fabricacao_distribuida_centavos')::numeric <> v_fab_atual OR
       (p_precificacao ->> 'instalacao_distribuida_centavos')::numeric <> v_inst_atual THEN
      RAISE EXCEPTION 'Distribuição da precificação não fecha o total contratado.';
    END IF;
    IF (p_precificacao ->> 'percentual_ajustado')::boolean THEN
      IF v_fab_atual <> floor((v_comb::numeric * v_pcent + 5000) / 10000)::bigint THEN
        RAISE EXCEPTION 'Percentual alterado não corresponde à nova fabricação.';
      END IF;
    ELSE
      IF v_fab_atual <> v_fab_origem OR v_inst_atual <> v_inst_origem OR
         v_pcent <> round(v_fab_origem::numeric / v_comb * 10000)::integer THEN
        RAISE EXCEPTION 'Percentual sugerido difere do orçamento.';
      END IF;
    END IF;

    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_precificacao -> 'categorias') AS c
       WHERE jsonb_typeof(c) IS DISTINCT FROM 'object' OR
             jsonb_typeof(c -> 'preco_base_m2_centavos') IS DISTINCT FROM 'number' OR
             jsonb_typeof(c -> 'fabricacao_centavos') IS DISTINCT FROM 'number' OR
             jsonb_typeof(c -> 'instalacao_centavos') IS DISTINCT FROM 'number' OR
             char_length(btrim(c ->> 'nome')) NOT BETWEEN 2 AND 120 OR
             char_length(btrim(c ->> 'id_local')) NOT BETWEEN 1 AND 100
    ) THEN
      RAISE EXCEPTION 'Categoria da precificação sem nome ou valores válidos.';
    END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(p_precificacao -> 'categorias')) <>
       (SELECT count(DISTINCT lower(btrim(c ->> 'nome'))) FROM jsonb_array_elements(p_precificacao -> 'categorias') c) OR
       (SELECT count(*) FROM jsonb_array_elements(p_precificacao -> 'categorias')) <>
       (SELECT count(DISTINCT c ->> 'id_local') FROM jsonb_array_elements(p_precificacao -> 'categorias') c) THEN
      RAISE EXCEPTION 'Categorias repetidas na precificação.';
    END IF;
    FOR v_cat IN SELECT value FROM jsonb_array_elements(p_precificacao -> 'categorias') LOOP
      IF (v_cat ->> 'preco_base_m2_centavos')::numeric <> trunc((v_cat ->> 'preco_base_m2_centavos')::numeric) OR
         (v_cat ->> 'preco_base_m2_centavos')::numeric NOT BETWEEN 0 AND 100000000000 OR
         (v_cat ->> 'fabricacao_centavos')::numeric <> trunc((v_cat ->> 'fabricacao_centavos')::numeric) OR
         (v_cat ->> 'instalacao_centavos')::numeric <> trunc((v_cat ->> 'instalacao_centavos')::numeric) OR
         (v_cat ->> 'fabricacao_centavos')::numeric < 0 OR
         (v_cat ->> 'instalacao_centavos')::numeric < 0 THEN
        RAISE EXCEPTION 'Preço/valor inválido na categoria %.', v_cat ->> 'nome';
      END IF;
    END LOOP;

    v_idx := 0;
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_precificacao -> 'itens') LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' OR
         (v_item ->> 'indice_importacao')::integer IS DISTINCT FROM v_idx OR
         nullif(btrim(coalesce(v_item ->> 'esquadria_id', '')), '') IS NULL THEN
        RAISE EXCEPTION 'Item % da precificação sem esquadria válida.', v_idx + 1;
      END IF;
      SELECT id, codigo, descricao, rotulo_tipologia_relatorio, largura_mm, altura_mm, quantidade
        INTO v_esq_rec
        FROM public.esquadrias
       WHERE id = (v_item ->> 'esquadria_id')::uuid
         AND empresa_id = p_empresa_id
         AND obra_id = p_obra_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Esquadria do item % não pertence a esta obra.', v_idx + 1;
      END IF;
      IF v_esq_rec.id = ANY(v_seen_esq) THEN
        RAISE EXCEPTION 'Esquadria repetida na precificação (%).', v_esq_rec.codigo;
      END IF;
      v_seen_esq := array_append(v_seen_esq, v_esq_rec.id);

      IF v_item ->> 'codigo' IS DISTINCT FROM v_esq_rec.codigo OR
         (v_item ->> 'largura_mm')::numeric <> v_esq_rec.largura_mm::numeric OR
         (v_item ->> 'altura_mm')::numeric <> v_esq_rec.altura_mm::numeric OR
         (v_item ->> 'quantidade')::integer <> v_esq_rec.quantidade OR
         NOT EXISTS (
           SELECT 1 FROM jsonb_array_elements(p_precificacao -> 'categorias') c
            WHERE c ->> 'id_local' = v_item ->> 'categoria_id_local'
         ) THEN
        RAISE EXCEPTION 'Item % diverge dos dados atuais da esquadria %.', v_idx + 1, v_esq_rec.codigo;
      END IF;
      IF jsonb_typeof(v_item -> 'definir_padrao_tipologia') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'Definição de categoria padrão inválida no item %.', v_idx + 1;
      END IF;
      IF jsonb_typeof(v_item -> 'fabricacao_centavos') IS DISTINCT FROM 'number' OR
         jsonb_typeof(v_item -> 'instalacao_centavos') IS DISTINCT FROM 'number' OR
         (v_item ->> 'fabricacao_centavos')::numeric < 0 OR
         (v_item ->> 'instalacao_centavos')::numeric < 0 OR
         (v_item ->> 'fabricacao_centavos')::numeric <> trunc((v_item ->> 'fabricacao_centavos')::numeric) OR
         (v_item ->> 'instalacao_centavos')::numeric <> trunc((v_item ->> 'instalacao_centavos')::numeric) THEN
        RAISE EXCEPTION 'Valores fracionários ou negativos no item %.', v_idx + 1;
      END IF;
      IF round(v_esq_rec.largura_mm::numeric * v_esq_rec.altura_mm::numeric * v_esq_rec.quantidade::numeric / 1000000, 6) <>
         round((v_item ->> 'area_m2')::numeric, 6) THEN
        RAISE EXCEPTION 'Área do item % não confere com largura/altura/quantidade.', v_idx + 1;
      END IF;
      v_idx := v_idx + 1;
    END LOOP;

    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_precificacao -> 'categorias') c
       WHERE (c ->> 'preco_base_m2_centavos')::numeric > 0
    ) OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_precificacao -> 'itens') p
      JOIN jsonb_array_elements(p_precificacao -> 'categorias') c
        ON c ->> 'id_local' = p ->> 'categoria_id_local'
       WHERE (c ->> 'preco_base_m2_centavos')::numeric <= 0
    ) THEN
      RAISE EXCEPTION 'Todas as categorias em uso exigem preço-base positivo.';
    END IF;

    -- Recalcula o rateio determinístico por maior resto no servidor.
    WITH entrada AS (
      SELECT p.ord::integer - 1 AS idx, p.item,
             (p.item ->> 'largura_mm')::numeric * (p.item ->> 'altura_mm')::numeric * (p.item ->> 'quantidade')::numeric AS area,
             (c.item ->> 'preco_base_m2_centavos')::numeric AS preco
        FROM jsonb_array_elements(p_precificacao -> 'itens') WITH ORDINALITY p(item, ord)
        JOIN jsonb_array_elements(p_precificacao -> 'categorias') c(item)
          ON c.item ->> 'id_local' = p.item ->> 'categoria_id_local'
    ), pesos AS (
      SELECT idx, item, area, area * preco AS peso FROM entrada
    ), total AS (
      SELECT sum(peso) AS todo FROM pesos
    ), primeira AS (
      SELECT p.*,
             floor(v_fab_atual::numeric * p.peso / t.todo)::bigint AS f0,
             mod(v_fab_atual::numeric * p.peso, t.todo) AS fr,
             floor(v_inst_atual::numeric * p.peso / t.todo)::bigint AS i0,
             mod(v_inst_atual::numeric * p.peso, t.todo) AS ir
        FROM pesos p CROSS JOIN total t
    ), ordenada AS (
      SELECT p.*,
             row_number() OVER (ORDER BY fr DESC, idx ASC) AS rank_f,
             row_number() OVER (ORDER BY ir DESC, idx ASC) AS rank_i,
             v_fab_atual - sum(f0) OVER () AS sob_f,
             v_inst_atual - sum(i0) OVER () AS sob_i
        FROM primeira p
    )
    SELECT count(*) FILTER (WHERE
      (item ->> 'fabricacao_centavos')::bigint <> (f0 + CASE WHEN rank_f <= sob_f THEN 1 ELSE 0 END)
      OR (item ->> 'instalacao_centavos')::bigint <> (i0 + CASE WHEN rank_i <= sob_i THEN 1 ELSE 0 END)
    ) INTO v_expected_errs FROM ordenada;
    IF v_expected_errs IS NULL OR v_expected_errs <> 0 THEN
      RAISE EXCEPTION 'Valores dos itens não conferem com o rateio aprovado.';
    END IF;

    FOR v_cat IN SELECT value FROM jsonb_array_elements(p_precificacao -> 'categorias') LOOP
      SELECT coalesce(sum((it ->> 'fabricacao_centavos')::bigint), 0),
             coalesce(sum((it ->> 'instalacao_centavos')::bigint), 0),
             coalesce(sum((it ->> 'area_m2')::numeric), 0)
        INTO v_categoria_fab, v_categoria_inst, v_categoria_area
        FROM jsonb_array_elements(p_precificacao -> 'itens') it
       WHERE it ->> 'categoria_id_local' = v_cat ->> 'id_local';
      IF v_categoria_fab <> (v_cat ->> 'fabricacao_centavos')::bigint OR
         v_categoria_inst <> (v_cat ->> 'instalacao_centavos')::bigint OR
         round(v_categoria_area, 6) <> round((v_cat ->> 'area_m2')::numeric, 6) THEN
        RAISE EXCEPTION 'Total divergente da categoria %.', v_cat ->> 'nome';
      END IF;
    END LOOP;
  END IF;

  -- Grava orçamento e níveis na mesma transação.
  INSERT INTO public.ew_obra_orcamento(
    empresa_id, obra_id, valor_total, aluminio, acessorios, vidros, outros, fabricacao, instalacao, criado_por
  ) VALUES (
    p_empresa_id, p_obra_id, v_valor, v_aluminio, v_acessorios, v_vidros, v_outros, v_fabricacao, v_instalacao, v_uid
  );

  v_indice := 0;
  FOR v_linha IN SELECT value FROM jsonb_array_elements(p_orcamento -> 'niveis') LOOP
    v_indice := v_indice + 1;
    v_nivel := upper(btrim(v_linha ->> 'nivel'));
    v_empresa_faturamento := upper(btrim(v_linha ->> 'empresa_faturamento'));
    v_base := v_linha ->> 'categoria_base';
    v_valor_linha := (v_linha ->> 'valor')::numeric;
    v_faturar := (v_linha ->> 'faturar')::boolean;

    INSERT INTO public.ew_niveis_orcamento_catalogo(empresa_id, nome, categoria_base)
    VALUES (p_empresa_id, v_nivel, v_base)
    ON CONFLICT (empresa_id, nome) DO NOTHING;

    SELECT id, categoria_base INTO v_nivel_id, v_existente_base
      FROM public.ew_niveis_orcamento_catalogo
     WHERE empresa_id = p_empresa_id AND nome = v_nivel;
    IF v_nivel_id IS NULL OR v_existente_base IS DISTINCT FROM v_base THEN
      RAISE EXCEPTION 'O nível % já existe com outro grupo financeiro.', v_nivel;
    END IF;

    INSERT INTO public.ew_empresas_faturamento_catalogo(empresa_id, nome)
    VALUES (p_empresa_id, v_empresa_faturamento)
    ON CONFLICT (empresa_id, nome) DO NOTHING;

    SELECT id INTO v_faturadora_id
      FROM public.ew_empresas_faturamento_catalogo
     WHERE empresa_id = p_empresa_id AND nome = v_empresa_faturamento;
    IF v_faturadora_id IS NULL THEN
      RAISE EXCEPTION 'Empresa de faturamento não encontrada: %.', v_empresa_faturamento;
    END IF;

    INSERT INTO public.ew_obra_orcamento_niveis(
      empresa_id, obra_id, linha, nivel_id, empresa_faturamento_id,
      nivel_nome, empresa_faturamento_nome, categoria_base, valor, percentual, faturar
    ) VALUES (
      p_empresa_id, p_obra_id, v_indice, v_nivel_id, v_faturadora_id,
      v_nivel, v_empresa_faturamento, v_base, v_valor_linha,
      round(v_valor_linha / v_valor * 100, 5), v_faturar
    );
  END LOOP;

  -- Grava revisão de precificação aprovada quando aplicável.
  v_revisao_id := NULL;
  IF v_comb > 0 AND v_esq_count > 0 THEN
    INSERT INTO public.ew_precificacao_revisoes(
      empresa_id, obra_id, versao, operacao_id, operacao_hash,
      fabricacao_original_centavos, instalacao_original_centavos,
      fabricacao_distribuida_centavos, instalacao_distribuida_centavos,
      percentual_fabricacao_bp, area_total_m2, motivo, aprovado_por
    ) VALUES (
      p_empresa_id, p_obra_id, 1, p_operacao_id, v_request_hash,
      v_fab_origem, v_inst_origem, v_fab_atual, v_inst_atual,
      v_pcent,
      (SELECT round(sum((v_area.item ->> 'area_m2')::numeric), 6)
         FROM jsonb_array_elements(p_precificacao -> 'itens') AS v_area(item)),
      'Precificação aprovada no cadastro posterior do orçamento', v_uid
    ) RETURNING id INTO v_revisao_id;

    FOR v_cat IN SELECT value FROM jsonb_array_elements(p_precificacao -> 'categorias') LOOP
      v_nome := upper(btrim(v_cat ->> 'nome'));
      INSERT INTO public.ew_precificacao_categorias(empresa_id, nome, criado_por)
      VALUES (p_empresa_id, v_nome, v_uid)
      ON CONFLICT DO NOTHING;
      SELECT id INTO v_categoria_uuid
        FROM public.ew_precificacao_categorias
       WHERE empresa_id = p_empresa_id AND lower(btrim(nome)) = lower(v_nome);
      IF v_categoria_uuid IS NULL THEN
        RAISE EXCEPTION 'Categoria não encontrada após cadastro: %.', v_nome;
      END IF;
      v_cat_map := v_cat_map || jsonb_build_object(v_cat ->> 'id_local', v_categoria_uuid);
      INSERT INTO public.ew_precificacao_revisoes_categorias(
        empresa_id, obra_id, revisao_id, categoria_id, categoria_nome_snapshot,
        preco_base_m2_centavos, area_m2, fabricacao_centavos, instalacao_centavos
      ) VALUES (
        p_empresa_id, p_obra_id, v_revisao_id, v_categoria_uuid, v_nome,
        (v_cat ->> 'preco_base_m2_centavos')::bigint,
        round((v_cat ->> 'area_m2')::numeric, 6),
        (v_cat ->> 'fabricacao_centavos')::bigint, (v_cat ->> 'instalacao_centavos')::bigint
      );
    END LOOP;

    v_idx := 0;
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_precificacao -> 'itens') LOOP
      v_categoria_uuid := (v_cat_map ->> (v_item ->> 'categoria_id_local'))::uuid;
      SELECT CASE WHEN count(*) = 1 THEN (array_agg(t.id))[1] ELSE NULL END
        INTO v_tipo_id
        FROM public.tipologias t
       WHERE t.empresa_id = p_empresa_id
         AND upper(btrim(t.codigo)) = upper(btrim(coalesce(v_item ->> 'referencia_tipologia', '')));
      SELECT c ->> 'nome' INTO v_categoria_nome
        FROM jsonb_array_elements(p_precificacao -> 'categorias') c
       WHERE c ->> 'id_local' = v_item ->> 'categoria_id_local';

      INSERT INTO public.ew_precificacao_revisoes_itens(
        empresa_id, obra_id, revisao_id, indice_importacao,
        esquadria_id, tipologia_id, categoria_id, categoria_nome_snapshot,
        codigo_snapshot, descricao_snapshot, referencia_tipologia_snapshot, linha_snapshot,
        largura_mm, altura_mm, quantidade, area_m2,
        fabricacao_centavos, instalacao_centavos
      ) VALUES (
        p_empresa_id, p_obra_id, v_revisao_id, v_idx,
        (v_item ->> 'esquadria_id')::uuid, v_tipo_id, v_categoria_uuid, upper(btrim(v_categoria_nome)),
        v_item ->> 'codigo', coalesce(v_item ->> 'descricao', ''),
        coalesce(v_item ->> 'referencia_tipologia', ''), NULL,
        (v_item ->> 'largura_mm')::numeric, (v_item ->> 'altura_mm')::numeric,
        (v_item ->> 'quantidade')::integer, round((v_item ->> 'area_m2')::numeric, 6),
        (v_item ->> 'fabricacao_centavos')::bigint, (v_item ->> 'instalacao_centavos')::bigint
      );

      IF (v_item ->> 'definir_padrao_tipologia')::boolean THEN
        IF v_tipo_id IS NULL THEN
          RAISE EXCEPTION 'Só é possível salvar categoria padrão para tipologia cadastrada e identificada sem ambiguidades (%).', v_item ->> 'referencia_tipologia';
        END IF;
        IF EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_precificacao -> 'itens') outro
           WHERE upper(btrim(coalesce(outro ->> 'referencia_tipologia', ''))) =
                 upper(btrim(coalesce(v_item ->> 'referencia_tipologia', '')))
             AND outro ->> 'categoria_id_local' IS DISTINCT FROM v_item ->> 'categoria_id_local'
             AND (outro ->> 'definir_padrao_tipologia')::boolean IS TRUE
        ) THEN
          RAISE EXCEPTION 'A mesma tipologia não pode ter duas categorias padrão diferentes.';
        END IF;
        INSERT INTO public.ew_precificacao_tipologias_padrao(
          empresa_id, tipologia_id, categoria_id, alterado_por
        ) VALUES (
          p_empresa_id, v_tipo_id, v_categoria_uuid, v_uid
        )
        ON CONFLICT (empresa_id, tipologia_id) DO UPDATE
          SET categoria_id = EXCLUDED.categoria_id,
              alterado_por = EXCLUDED.alterado_por,
              atualizado_em = now();
      END IF;
      v_idx := v_idx + 1;
    END LOOP;

    IF (SELECT coalesce(sum(fabricacao_centavos), 0) FROM public.ew_precificacao_revisoes_itens WHERE revisao_id = v_revisao_id) <> v_fab_atual OR
       (SELECT coalesce(sum(instalacao_centavos), 0) FROM public.ew_precificacao_revisoes_itens WHERE revisao_id = v_revisao_id) <> v_inst_atual THEN
      RAISE EXCEPTION 'A gravação do histórico de precificação não conciliou os valores.';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'ja_registrado', false,
    'obra_id', p_obra_id,
    'orcamento_gravado', true,
    'valor_total', v_valor,
    'niveis_gravados', v_indice,
    'precificacao_gravada', v_revisao_id IS NOT NULL,
    'precificacao_revisao_id', v_revisao_id,
    'estoque_fisico_alterado', false
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_cadastrar_orcamento_obra_posterior(uuid, uuid, jsonb, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_cadastrar_orcamento_obra_posterior(uuid, uuid, jsonb, jsonb, uuid) TO authenticated;

COMMIT;
