-- Apenas no banco efêmero e vazio do CI.
\set ON_ERROR_STOP on
begin;
do $$begin
 if current_database()<>'ewgest_ci' or to_regclass('public.empresas') is not null then raise exception 'Use um banco de CI vazio';end if;
end$$;
create role anon;
create role authenticated;
create schema auth;
create function auth.uid() returns uuid language sql as $$select '11111111-1111-1111-1111-111111111111'::uuid$$;
create function public.ew_exigir_sessao_atual() returns void language plpgsql as $$begin return;end$$;
create function public.ew_pode(uuid,text) returns boolean language sql as $$select current_setting('test.permissao')='sim'$$;
set local test.permissao='sim';
create table empresas(id uuid primary key default gen_random_uuid());
create table usuarios_empresas(empresa_id uuid,usuario_id uuid,perfil text,nivel_acesso smallint);
create table fabricantes(empresa_id uuid,nome text);
create table tipologias_origens(empresa_id uuid,ativo boolean,tipo_chave_origem text,codigo_origem text);
create table tipologias(id uuid default gen_random_uuid(),empresa_id uuid,codigo text,descricao text,fabricante text,provisoria boolean,quantidade_modulos integer,unique(empresa_id,codigo));
create table tipologias_modulacoes(empresa_id uuid,tipologia_principal_id uuid,descricao text,quantidade_modulos integer,criado_por uuid);
create table ew_materiais_alias(empresa_id uuid,tipo text,fabricante text,codigo_alternativo text);
create table ew_perfis(id uuid default gen_random_uuid(),empresa_id uuid,codigo text,fabricante text,descricao text,linha text,prenativo text,peso_kg_m numeric,criado_por uuid,atualizado_por uuid,unique(empresa_id,codigo,fabricante));
create table ew_acessorios(id uuid default gen_random_uuid(),empresa_id uuid,codigo text,fabricante text,descricao text,linha text,unidade_item text,unidade_embalagem text,quantidade_por_embalagem numeric,criado_por uuid,atualizado_por uuid,unique(empresa_id,codigo,fabricante));
create table ew_materiais_variacoes(empresa_id uuid,tipo text,perfil_id uuid,acessorio_id uuid,acabamento text,cor text,codigo_cor text,criado_por uuid,atualizado_por uuid);
\ir ../supabase/migrations/20261220233000_cem_somente_cadastros.sql
do $$
declare e uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); r jsonb;
 itens jsonb:='[{"tipo":"tipologia","codigo":"J1","descricao":"Janela de correr","modulos":"2"},{"tipo":"perfil","codigo":"P1","fabricante":"F","descricao":"Perfil novo","peso":"0.123","variacoes":[{"acabamento":"NATURAL","cor":"NATURAL"}]},{"tipo":"acessorio","codigo":"A1","fabricante":"F","descricao":"Fecho","unidade":"PC","fator":"10","embalagem":"PT"}]';
begin
 insert into empresas values(e);
 insert into usuarios_empresas values(e,auth.uid(),'administrador',1);
 assert not has_function_privilege('anon','public.ew_cem_cadastrar_catalogo(uuid,uuid,jsonb)','execute');
 assert has_function_privilege('authenticated','public.ew_cem_cadastrar_catalogo(uuid,uuid,jsonb)','execute');
 r:=ew_cem_cadastrar_catalogo(e,op,itens);
 assert r @> '{"tipologias":1,"perfis":1,"acessorios":1,"variacoes":1,"existentes":0}';
 assert (select count(*)=1 from tipologias_modulacoes where quantidade_modulos=2);
 assert ew_cem_cadastrar_catalogo(e,op,itens)=r;
 assert ew_cem_cadastrar_catalogo(e,gen_random_uuid(),itens)->>'existentes'='3';
 assert (select count(*)=1 from ew_materiais_variacoes);
 insert into ew_materiais_alias values(e,'perfil','F','P2');
 assert ew_cem_cadastrar_catalogo(e,gen_random_uuid(),'[{"tipo":"perfil","codigo":"P2","fabricante":"F","descricao":"Alias"}]')->>'existentes'='1';
 begin
  perform ew_cem_cadastrar_catalogo(e,gen_random_uuid(),'[{"tipo":"perfil","codigo":"P3","fabricante":"F","descricao":"Teste"},{"tipo":"acessorio","codigo":"A2","fabricante":"F","descricao":"Invalido","unidade":"!"}]');
  raise exception 'aceitou dados inválidos';
 exception when raise_exception then if sqlerrm not like 'Unidade ou embalagem inválida%' then raise;end if;end;
 assert (select count(*)=1 from ew_perfis);
 begin
  perform ew_cem_cadastrar_catalogo(gen_random_uuid(),gen_random_uuid(),itens);
  raise exception 'aceitou outra empresa';
 exception when raise_exception then if sqlerrm not like 'Sem permissão%' then raise;end if;end;
 perform set_config('test.permissao','nao',true);
 begin
  perform ew_cem_cadastrar_catalogo(e,gen_random_uuid(),itens);
  raise exception 'aceitou sem permissão';
 exception when raise_exception then if sqlerrm not like 'Sem permissão%' then raise;end if;end;
end$$;
rollback;
