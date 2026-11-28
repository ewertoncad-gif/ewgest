-- PROPOSTA EXCLUSIVA DE HOMOLOGAÇÃO, não executada no Supabase.
-- A execução deve ocorrer em transação, após backup e autorização.
-- Não concede permissões nem altera flags ou credenciais.
LOCK TABLE public.usuarios_login IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF EXISTS(SELECT 1 FROM public.usuarios_login) THEN
  RAISE EXCEPTION 'Cadastro não vazio: preservar registros e apurar datas históricas antes da compatibilização';
 END IF;
 IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='usuarios_login' AND column_name IN ('login_chave','excluido_por','criado_em','atualizado_em')) THEN
  RAISE EXCEPTION 'Estrutura diferente da revisão: reauditar antes de aplicar';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.usuarios_login'::regclass AND conname='usuarios_login_usuario_id_fkey' AND pg_get_constraintdef(oid)='FOREIGN KEY (usuario_id) REFERENCES auth.users(id)') THEN
  RAISE EXCEPTION 'FK de usuário diferente da revisão';
 END IF;
END;$guard$;
ALTER TABLE public.usuarios_login
 ALTER COLUMN login SET NOT NULL,
 ALTER COLUMN nome SET NOT NULL,
 ADD COLUMN login_chave text GENERATED ALWAYS AS (lower(regexp_replace(btrim(login), '[[:space:]]+'::text, ' '::text, 'g'::text))) STORED,
 ADD COLUMN excluido_por uuid,
 ADD COLUMN criado_em timestamptz NOT NULL DEFAULT now(),
 ADD COLUMN atualizado_em timestamptz NOT NULL DEFAULT now(),
 ADD CONSTRAINT usuarios_login_excluido_por_fkey FOREIGN KEY (excluido_por) REFERENCES auth.users(id),
 ADD CONSTRAINT usuarios_login_login_valido CHECK (char_length(btrim(login)) BETWEEN 3 AND 100 AND login=btrim(login) AND login !~ '[[:cntrl:]]'::text),
 ADD CONSTRAINT usuarios_login_nome_valido CHECK (char_length(btrim(nome)) BETWEEN 2 AND 100),
 ADD CONSTRAINT usuarios_login_perfil_check CHECK (perfil=ANY(ARRAY['administrador','gerenciador','supervisor','tecnico','consulta','almoxarife']::text[])),
 ADD CONSTRAINT usuarios_login_unico UNIQUE(login_chave),
 ADD CONSTRAINT usuarios_login_usuario_empresa_unico UNIQUE(usuario_id,empresa_id),
 DROP CONSTRAINT usuarios_login_usuario_id_fkey,
 ADD CONSTRAINT usuarios_login_usuario_id_fkey FOREIGN KEY(usuario_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
