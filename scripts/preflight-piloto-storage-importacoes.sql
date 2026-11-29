-- Preflight exclusivo do piloto: ensaio transacional, nunca implantação.
-- Não cria bucket, não altera flags, não concede privilégios de tabela.
BEGIN;
DO $guard$
DECLARE a uuid; b uuid; n integer; pred text;
BEGIN
 SELECT count(*), min(empresa_id::text) FILTER (WHERE codigo='A')::uuid,
        min(empresa_id::text) FILTER (WHERE codigo='B')::uuid
 INTO n,a,b FROM ew_financeiro_interna.piloto_empresas_sinteticas;
 IF n<>2 OR a IS NULL OR b IS NULL OR a=b
 OR EXISTS (SELECT 1 FROM storage.buckets)
 OR EXISTS (SELECT 1 FROM storage.objects)
 OR EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects')
 THEN RAISE EXCEPTION 'Preflight exige restauração isolada, Storage vazio e duas empresas sintéticas'; END IF;
 -- Somente nomes canônicos, com empresa na primeira pasta e uma categoria fixa.
 -- Não converter entrada arbitrária para UUID: comparar o prefixo como texto.
 pred := format(
   'bucket_id = %L AND name ~ %L AND (storage.foldername(name))[1] IN (%L,%L)',
   'ewgest-piloto-importacoes',
   '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/importacoes/[A-Za-z0-9_-]{1,100}[.](zip|txt)$',
   a::text,b::text);
 -- O CASE evita cast de prefixos inválidos e preserva negação por padrão.
 EXECUTE format('CREATE POLICY piloto_importacao_leitura ON storage.objects FOR SELECT TO authenticated USING (CASE WHEN %s THEN public.ew_pode(((storage.foldername(name))[1])::uuid,%L) ELSE false END)',pred,'obras.consultar');
 EXECUTE format('CREATE POLICY piloto_importacao_upload ON storage.objects FOR INSERT TO authenticated WITH CHECK (CASE WHEN %s THEN public.ew_pode(((storage.foldername(name))[1])::uuid,%L) AND public.ew_pode(((storage.foldername(name))[1])::uuid,%L) ELSE false END)',pred,'obras.consultar','obras.importar');
 -- Sem UPDATE/DELETE; não permitir substituir, mover ou apagar histórico.
END $guard$;
DO $check$
BEGIN
 IF (SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects')<>2
 OR NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='piloto_importacao_leitura' AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[])
 OR NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='piloto_importacao_upload' AND cmd='INSERT' AND roles=ARRAY['authenticated']::name[])
 OR NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace WHERE s.nspname='storage' AND c.relname='objects' AND c.relrowsecurity)
 THEN RAISE EXCEPTION 'Políticas candidatas divergentes'; END IF;
END $check$;
ROLLBACK;
