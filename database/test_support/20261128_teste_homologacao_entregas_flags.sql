-- Somente ewgest-restauracao-teste. Dados sintéticos e rollback integral.
BEGIN;
DO $t$
DECLARE u uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); r jsonb;
BEGIN
 INSERT INTO auth.users(id,aud,role,email) VALUES(u,'authenticated','authenticated','homologacao-'||u||'@example.invalid');
 INSERT INTO public.empresas(id,nome) VALUES(e,'HOMOLOGACAO ENTREGA '||e),(b,'HOMOLOGACAO ISOLAMENTO '||b);
 INSERT INTO public.usuarios_empresas(empresa_id,usuario_id,perfil,nivel_acesso) VALUES(e,u,'almoxarife',4);
 INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,nivel_acesso,ativo,login,nome) VALUES(u,e,'almoxarife',4,true,'teste-'||u,'Teste sintético');
 INSERT INTO public.ew_sessoes_unicas(usuario_id,sessao_auth_id) VALUES(u,s);
 INSERT INTO public.ew_niveis_acesso(empresa_id,nivel,nome) VALUES(e,4,'Almoxarife teste') ON CONFLICT(empresa_id,nivel) DO NOTHING;
 INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido) VALUES(e,4,'estoque.consultar',true),(e,4,'estoque.baixar',true) ON CONFLICT(empresa_id,nivel,chave) DO UPDATE SET permitido=excluded.permitido;
 INSERT INTO public.obras(id,empresa_id,codigo,nome) VALUES(o,e,'HOM-'||o,'Obra sintética');
 PERFORM set_config('request.jwt.claim.sub',u::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',s)::text,true);
 r:=public.ew_entregas_pendentes_producao(e,o);
 IF r IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Fila vazia incorreta'; END IF;
 UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id=e AND nivel=4 AND chave='estoque.baixar';
 BEGIN
  PERFORM public.ew_entregas_pendentes_producao(e,o);
  RAISE EXCEPTION 'TESTE_FALHOU: acesso sem flag baixar';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'PERMISSAO_NEGADA: estoque.baixar' THEN RAISE; END IF; END;
 UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id=e AND nivel=4 AND chave='estoque.baixar';
 BEGIN
  PERFORM public.ew_entregas_pendentes_producao(b,o);
  RAISE EXCEPTION 'TESTE_FALHOU: acesso entre empresas';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'PERMISSAO_NEGADA: estoque.consultar' THEN RAISE; END IF; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',gen_random_uuid())::text,true);
 BEGIN
  PERFORM public.ew_entregas_pendentes_producao(e,o);
  RAISE EXCEPTION 'TESTE_FALHOU: sessão substituída';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'PERMISSAO_NEGADA: estoque.consultar' THEN RAISE; END IF; END;
END $t$;
ROLLBACK;
SELECT 'OK: consulta autorizada, flag baixar, isolamento e sessão substituída' resultado;
