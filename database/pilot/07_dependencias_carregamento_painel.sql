-- Projeto isolado evvoqgkldmpesmyyivzt. Nunca executar na produção.
-- Estruturas conferidas no catálogo oficial (metadados somente); leitura piloto
-- mais restritiva: exige sessão válida e flags, sem copiar políticas permissivas.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $guard$ BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.obras) OR EXISTS(SELECT 1 FROM public.tipologias)
 OR EXISTS(SELECT 1 FROM public.saidas_producao) OR EXISTS(SELECT 1 FROM public.fabricantes)
 OR EXISTS(SELECT 1 FROM storage.objects)
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 THEN RAISE EXCEPTION 'Piloto fora do estado autorizado'; END IF;
END $guard$;
CREATE SEQUENCE public.codigo_modulacao_interno_seq;
CREATE TABLE public.tipologias_modulacoes_contadores (
 tipologia_principal_id uuid PRIMARY KEY REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 ultimo_numero integer NOT NULL CHECK(ultimo_numero>=0));
CREATE TABLE public.tipologias_modulacoes (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE RESTRICT,
 tipologia_principal_id uuid NOT NULL REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 codigo_interno text NOT NULL DEFAULT ('MOD-'||lpad(nextval('public.codigo_modulacao_interno_seq'::regclass)::text,6,'0')),
 descricao text NOT NULL CHECK(length(btrim(descricao)) BETWEEN 5 AND 1000),
 quantidade_modulos integer CHECK(quantidade_modulos BETWEEN 1 AND 100),
 tipologia_legada_id uuid REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 criado_por uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 criado_em timestamptz NOT NULL DEFAULT now(),
 numero_variacao integer NOT NULL CHECK(numero_variacao>=1),
 UNIQUE(empresa_id,codigo_interno));
CREATE UNIQUE INDEX tipologias_modulacoes_sufixo_por_familia_unique ON public.tipologias_modulacoes(tipologia_principal_id,numero_variacao);
CREATE INDEX tipologias_modulacoes_principal_idx ON public.tipologias_modulacoes(tipologia_principal_id);
CREATE INDEX tipologias_modulacoes_busca_descricao_idx ON public.tipologias_modulacoes(empresa_id,tipologia_principal_id,upper(btrim(descricao)));
CREATE FUNCTION public.atribuir_numero_variacao_tipologia() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE v_next integer;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.tipologias t WHERE t.id=NEW.tipologia_principal_id AND t.empresa_id=NEW.empresa_id AND t.tipologia_principal_id IS NULL)
 OR (NEW.tipologia_legada_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.tipologias t WHERE t.id=NEW.tipologia_legada_id AND t.empresa_id=NEW.empresa_id))
 THEN RAISE EXCEPTION 'Família ou tipologia legada de outra empresa ou inválida'; END IF;
 IF TG_OP='UPDATE' AND NEW.tipologia_principal_id IS NOT DISTINCT FROM OLD.tipologia_principal_id THEN
  IF NEW.numero_variacao IS DISTINCT FROM OLD.numero_variacao THEN RAISE EXCEPTION 'O sufixo e permanente; nao pode ser editado diretamente.'; END IF;
  RETURN NEW;
 END IF;
 INSERT INTO public.tipologias_modulacoes_contadores(tipologia_principal_id,ultimo_numero)
 VALUES(NEW.tipologia_principal_id,1) ON CONFLICT(tipologia_principal_id) DO UPDATE
 SET ultimo_numero=public.tipologias_modulacoes_contadores.ultimo_numero+1 RETURNING ultimo_numero INTO v_next;
 NEW.numero_variacao:=v_next; RETURN NEW;
END $fn$;
CREATE TRIGGER auto_numero_variacao_tipologia BEFORE INSERT OR UPDATE OF numero_variacao,tipologia_principal_id,empresa_id,tipologia_legada_id ON public.tipologias_modulacoes FOR EACH ROW EXECUTE FUNCTION public.atribuir_numero_variacao_tipologia();
CREATE TABLE public.tipologias_abreviacoes(
 tipologia_id uuid PRIMARY KEY REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE RESTRICT,
 descricao_base text NOT NULL CHECK(length(btrim(descricao_base)) BETWEEN 2 AND 300),
 atualizado_por uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
 atualizado_em timestamptz NOT NULL DEFAULT now());
CREATE INDEX tipologias_abreviacoes_empresa_idx ON public.tipologias_abreviacoes(empresa_id);
CREATE TABLE public.tipologias_croquis(
 tipologia_id uuid PRIMARY KEY REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 imagem_base64 text NOT NULL, mime_type text NOT NULL DEFAULT 'image/webp' CHECK(mime_type='image/webp'),
 origem text NOT NULL DEFAULT 'Cadastro manual', codigo_esquadria_referencia text,
 tamanho_bytes integer NOT NULL CHECK(tamanho_bytes BETWEEN 1 AND 150000),
 cadastrado_em timestamptz NOT NULL DEFAULT now(), atualizado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_por uuid NOT NULL REFERENCES auth.users(id));
CREATE TABLE public.tipologias_origens(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 tipologia_id uuid NOT NULL REFERENCES public.tipologias(id) ON DELETE RESTRICT,
 codigo_origem text NOT NULL CHECK(length(btrim(codigo_origem))>0),
 descricao_origem text NOT NULL CHECK(length(btrim(descricao_origem))>0),
 ativo boolean NOT NULL DEFAULT true,registrado_em timestamptz NOT NULL DEFAULT now(),alterado_em timestamptz NOT NULL DEFAULT now(),
 tipo_chave_origem text NOT NULL DEFAULT 'codigo_tipologia_relatorio' CHECK(tipo_chave_origem IN ('codigo_tipologia_relatorio','codigo_esquadria_relatorio')),
 UNIQUE(empresa_id,codigo_origem,descricao_origem));
CREATE INDEX tipologias_origens_tipologia_idx ON public.tipologias_origens(tipologia_id);
-- Restrição composta impede divergência de empresa até em gravação privilegiada.
ALTER TABLE public.tipologias ADD CONSTRAINT piloto_tipologia_empresa_id_uq UNIQUE(empresa_id,id);
ALTER TABLE public.tipologias_modulacoes ADD FOREIGN KEY(empresa_id,tipologia_principal_id) REFERENCES public.tipologias(empresa_id,id), ADD FOREIGN KEY(empresa_id,tipologia_legada_id) REFERENCES public.tipologias(empresa_id,id);
ALTER TABLE public.tipologias_abreviacoes ADD FOREIGN KEY(empresa_id,tipologia_id) REFERENCES public.tipologias(empresa_id,id);
ALTER TABLE public.tipologias_origens ADD FOREIGN KEY(empresa_id,tipologia_id) REFERENCES public.tipologias(empresa_id,id);
ALTER TABLE public.fabricantes ADD COLUMN criado_em timestamptz NOT NULL DEFAULT now(),ADD COLUMN criado_por uuid REFERENCES auth.users(id);
ALTER TABLE public.usuarios_login ADD COLUMN criado_em timestamptz, ADD COLUMN atualizado_em timestamptz, ADD COLUMN excluido_por uuid REFERENCES auth.users(id),
 ADD COLUMN login_chave text GENERATED ALWAYS AS (lower(regexp_replace(btrim(login),'[[:space:]]+',' ','g'))) STORED;
UPDATE public.usuarios_login l SET criado_em=a.created_at,atualizado_em=a.created_at FROM auth.users a WHERE a.id=l.usuario_id AND l.criado_em IS NULL;
ALTER TABLE public.usuarios_login ALTER COLUMN criado_em SET NOT NULL, ALTER COLUMN criado_em SET DEFAULT now(), ALTER COLUMN atualizado_em SET NOT NULL, ALTER COLUMN atualizado_em SET DEFAULT now(), ADD CONSTRAINT piloto_login_chave_unica UNIQUE(login_chave);
-- Dependências do carregamento da expedição.
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid PRIMARY KEY REFERENCES public.esquadrias(id) ON DELETE RESTRICT,folhas_por_unidade integer NOT NULL CHECK(folhas_por_unidade BETWEEN 1 AND 12),configurado_por uuid NOT NULL REFERENCES auth.users(id),configurado_em timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.romaneios_motoristas(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE RESTRICT,nome text NOT NULL CHECK(length(btrim(nome)) BETWEEN 2 AND 140),ativo boolean NOT NULL DEFAULT true,criado_em timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.romaneios_veiculos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE RESTRICT,placa text NOT NULL CHECK(length(btrim(placa)) BETWEEN 7 AND 12),ativo boolean NOT NULL DEFAULT true,criado_em timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.saidas_producao ADD COLUMN data_saida date NOT NULL CHECK(data_saida>=DATE '2000-01-01'),ADD COLUMN usuario_id uuid NOT NULL REFERENCES auth.users(id),ADD COLUMN registrada_em timestamptz NOT NULL DEFAULT now();
-- Nenhum grant de escrita a clientes. Contadores privados mesmo no schema public.
DO $acl$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['tipologias_modulacoes','tipologias_modulacoes_contadores','tipologias_abreviacoes','tipologias_croquis','tipologias_origens','esquadrias_saida_config','romaneios_motoristas','romaneios_veiculos'] LOOP
 EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC,anon,authenticated',t);
 END LOOP;
END $acl$;
REVOKE ALL ON SEQUENCE public.codigo_modulacao_interno_seq FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.atribuir_numero_variacao_tipologia() FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.tipologias_modulacoes,public.tipologias_abreviacoes,public.tipologias_croquis,public.tipologias_origens,public.esquadrias_saida_config,public.romaneios_motoristas,public.romaneios_veiculos,public.liberacoes_corte,public.saidas_producao,public.romaneios,public.romaneios_itens,public.usuarios_login TO authenticated;
CREATE POLICY piloto_tipologias_leitura ON public.tipologias FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'cadastros.consultar') OR public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_fabricantes_leitura ON public.fabricantes FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'cadastros.consultar') OR public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_modulacoes_leitura ON public.tipologias_modulacoes FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'cadastros.consultar') OR public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_abreviacoes_leitura ON public.tipologias_abreviacoes FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'cadastros.consultar') OR public.ew_pode(empresa_id,'obras.consultar'));
CREATE POLICY piloto_origens_leitura ON public.tipologias_origens FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'cadastros.editar'));
CREATE POLICY piloto_croquis_leitura ON public.tipologias_croquis FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.tipologias t WHERE t.id=tipologia_id AND public.ew_pode(t.empresa_id,'cadastros.editar')));
CREATE POLICY piloto_liberacoes_leitura ON public.liberacoes_corte FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.esquadrias e WHERE e.id=esquadria_id AND (public.ew_pode(e.empresa_id,'liberacoes.consultar') OR public.ew_pode(e.empresa_id,'relatorios.operacionais') OR public.ew_pode(e.empresa_id,'romaneios.consultar'))));
CREATE POLICY piloto_config_saida_leitura ON public.esquadrias_saida_config FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.esquadrias e WHERE e.id=esquadria_id AND (public.ew_pode(e.empresa_id,'romaneios.consultar') OR public.ew_pode(e.empresa_id,'obras.consultar'))));
CREATE POLICY piloto_saidas_leitura ON public.saidas_producao FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.esquadrias e WHERE e.id=esquadria_id AND (public.ew_pode(e.empresa_id,'romaneios.consultar') OR public.ew_pode(e.empresa_id,'relatorios.operacionais'))));
CREATE POLICY piloto_romaneios_leitura ON public.romaneios FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'romaneios.consultar') OR public.ew_pode(empresa_id,'relatorios.operacionais'));
CREATE POLICY piloto_romaneios_itens_leitura ON public.romaneios_itens FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.romaneios r WHERE r.id=romaneio_id AND (public.ew_pode(r.empresa_id,'romaneios.consultar') OR public.ew_pode(r.empresa_id,'relatorios.operacionais'))));
CREATE POLICY piloto_motoristas_leitura ON public.romaneios_motoristas FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'romaneios.consultar') OR public.ew_pode(empresa_id,'romaneios.emitir') OR public.ew_pode(empresa_id,'romaneios.transferir'));
CREATE POLICY piloto_veiculos_leitura ON public.romaneios_veiculos FOR SELECT TO authenticated USING(public.ew_pode(empresa_id,'romaneios.consultar') OR public.ew_pode(empresa_id,'romaneios.emitir') OR public.ew_pode(empresa_id,'romaneios.transferir'));
CREATE POLICY piloto_login_leitura ON public.usuarios_login FOR SELECT TO authenticated USING(public.ew_sessao_eh_atual() AND (usuario_id=auth.uid() OR public.ew_pode(empresa_id,'usuarios.gerenciar')));
NOTIFY pgrst,'reload schema';
COMMIT;
