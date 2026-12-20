-- Importação aditiva. Nenhuma rotina de criação de obra ou de estoque é chamada.
create table public.ew_cem_catalogo_operacoes (
 empresa_id uuid not null references public.empresas(id),
 operacao_id uuid not null,
 usuario_id uuid not null,
 criado_em timestamptz not null default now(),
 resultado jsonb not null,
 primary key (empresa_id,operacao_id)
);
alter table public.ew_cem_catalogo_operacoes enable row level security;
revoke all on public.ew_cem_catalogo_operacoes from public,anon,authenticated;

create function public.ew_cem_cadastrar_catalogo(p_empresa_id uuid,p_operacao_id uuid,p_itens jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 uid_atual uuid:=auth.uid(); x jsonb; v jsonb; resposta jsonb;
 tipo_item text; cod text; fab text; descr text; linha_item text; un text; emb text;
 peso numeric; fator numeric; modulos integer; ref_id uuid; familia uuid;
 novas integer:=0; perfis integer:=0; acessorios integer:=0; cores integer:=0; ignorados integer:=0;
begin
 perform public.ew_exigir_sessao_atual();
 if uid_atual is null or p_empresa_id is null or not exists(
   select 1 from public.usuarios_empresas u where u.empresa_id=p_empresa_id
   and u.usuario_id=uid_atual and u.nivel_acesso in (1,2) and u.perfil in ('administrador','gerenciador'))
   or public.ew_pode(p_empresa_id,'obras.importar') is not true
   or public.ew_pode(p_empresa_id,'cadastros.consultar') is not true
   or public.ew_pode(p_empresa_id,'cadastros.editar') is not true
 then raise exception 'Sem permissão para importar cadastros técnicos nesta empresa.'; end if;
 if p_operacao_id is null or jsonb_typeof(p_itens) is distinct from 'array'
   or jsonb_array_length(p_itens) not between 1 and 5000 or octet_length(p_itens::text)>12000000
 then raise exception 'Selecione de 1 a 5000 registros por operação.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('ew-cem-catalogo:'||p_empresa_id::text,0));
 select o.resultado into resposta from public.ew_cem_catalogo_operacoes o
   where o.empresa_id=p_empresa_id and o.operacao_id=p_operacao_id and o.usuario_id=uid_atual;
 if found then return resposta; end if;
 for x in select value from jsonb_array_elements(p_itens) loop
  tipo_item:=coalesce(x->>'tipo','');
  cod:=upper(btrim(coalesce(x->>'codigo','')));
  fab:=upper(btrim(coalesce(x->>'fabricante','')));
  descr:=btrim(coalesce(x->>'descricao',''));
  linha_item:=upper(btrim(coalesce(x->>'linha','')));
  if tipo_item not in ('tipologia','perfil','acessorio') or length(cod) not between 1 and 90
   or length(descr) not between 2 and 500 or length(fab)>150 or length(linha_item)>150
   or cod ~ '[[:cntrl:]]' or fab ~ '[[:cntrl:]]'
  then raise exception 'Confira o código, a descrição e o fabricante de %.',left(cod,90); end if;
  if tipo_item='tipologia' then
   modulos:=nullif(x->>'modulos','')::integer;
   if length(descr)<5 or modulos not between 1 and 100 or
     (fab<>'' and (length(fab) not between 2 and 80 or not exists(
       select 1 from public.fabricantes f where f.empresa_id=p_empresa_id and upper(btrim(f.nome))=fab)))
   then raise exception 'Confira a tipologia %, os módulos e o fabricante cadastrado.',cod; end if;
   if exists(select 1 from public.tipologias_origens o where o.empresa_id=p_empresa_id and o.ativo
    and o.tipo_chave_origem='codigo_tipologia_relatorio' and upper(btrim(o.codigo_origem))=cod)
   then ignorados:=ignorados+1;continue;end if;
   insert into public.tipologias(empresa_id,codigo,descricao,fabricante,provisoria,quantidade_modulos)
    values(p_empresa_id,cod,descr,nullif(fab,''),false,modulos)
    on conflict do nothing returning id into familia;
   if familia is null then ignorados:=ignorados+1;continue;end if;
   insert into public.tipologias_modulacoes(empresa_id,tipologia_principal_id,descricao,quantidade_modulos,criado_por)
    values(p_empresa_id,familia,descr,modulos,uid_atual);
   novas:=novas+1;
   continue;
  end if;
  if fab='' or length(coalesce(x->>'prenativo',''))>150 then raise exception 'Confira a referência do material %.',cod;end if;
  if exists(select 1 from public.ew_materiais_alias a where a.empresa_id=p_empresa_id and a.tipo=tipo_item
    and upper(btrim(a.codigo_alternativo))=cod and upper(btrim(a.fabricante))=fab)
  then ignorados:=ignorados+1;continue;end if;
  if tipo_item='perfil' then
   peso:=nullif(x->>'peso','')::numeric;
   if peso<0 or peso>=10000000 or peso<>round(peso,5) then raise exception 'Peso inválido para %.',cod;end if;
   insert into public.ew_perfis(empresa_id,codigo,fabricante,descricao,linha,prenativo,peso_kg_m,criado_por,atualizado_por)
   values(p_empresa_id,cod,fab,descr,linha_item,coalesce(x->>'prenativo',''),peso,uid_atual,uid_atual)
   on conflict do nothing returning id into ref_id;
   if ref_id is not null then perfis:=perfis+1;end if;
  else
   un:=upper(btrim(coalesce(x->>'unidade','')));emb:=upper(btrim(coalesce(x->>'embalagem','')));
   fator:=nullif(x->>'fator','')::numeric;
   if un !~ '^[A-Z0-9._/-]{1,15}$' or (emb<>'' and emb !~ '^[A-Z0-9._/-]{1,30}$')
    or (fator is not null and (emb='' or fator<=0 or fator>1000000 or fator<>round(fator,3)))
   then raise exception 'Unidade ou embalagem inválida para %.',cod;end if;
   insert into public.ew_acessorios(empresa_id,codigo,fabricante,descricao,linha,unidade_item,unidade_embalagem,quantidade_por_embalagem,criado_por,atualizado_por)
    values(p_empresa_id,cod,fab,descr,linha_item,un,emb,fator,uid_atual,uid_atual)
    on conflict do nothing returning id into ref_id;
   if ref_id is not null then acessorios:=acessorios+1;end if;
  end if;
  if ref_id is null then ignorados:=ignorados+1;continue;end if;
  if jsonb_array_length(coalesce(x->'variacoes','[]'::jsonb))>200 then raise exception 'Excesso de variações em %.',cod;end if;
  for v in select value from jsonb_array_elements(x->'variacoes') loop
   if length(btrim(coalesce(v->>'acabamento',''))) not between 1 and 150 or
    length(btrim(coalesce(v->>'cor',''))) not between 1 and 150 or length(coalesce(v->>'codigo_cor',''))>150
   then raise exception 'Variação inválida em %.',cod;end if;
   insert into public.ew_materiais_variacoes(empresa_id,tipo,perfil_id,acessorio_id,acabamento,cor,codigo_cor,criado_por,atualizado_por)
    values(p_empresa_id,tipo_item,case when tipo_item='perfil' then ref_id end,case when tipo_item='acessorio' then ref_id end,
     upper(btrim(v->>'acabamento')),upper(btrim(v->>'cor')),upper(btrim(coalesce(v->>'codigo_cor',''))),uid_atual,uid_atual)
   on conflict do nothing;
   if found then cores:=cores+1;end if;
  end loop;
 end loop;
 resposta:=jsonb_build_object('operacao_id',p_operacao_id,'tipologias',novas,'perfis',perfis,'acessorios',acessorios,'variacoes',cores,'existentes',ignorados);
 insert into public.ew_cem_catalogo_operacoes(empresa_id,operacao_id,usuario_id,resultado)
 values(p_empresa_id,p_operacao_id,uid_atual,resposta);
 return resposta;
end;
$$;
revoke all on function public.ew_cem_cadastrar_catalogo(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.ew_cem_cadastrar_catalogo(uuid,uuid,jsonb) to authenticated;
