-- Complementa a regra autorizada por descrição somente em novas entradas do CEM.
-- Reversão funcional: DROP TRIGGER ew_tipologia_cem_exata ON public.esquadrias;
-- Preservar os vínculos já gravados e o histórico privado.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE TABLE ew_tipologias_interna.vinculos_exatos (
 esquadria_id uuid PRIMARY KEY, empresa_id uuid NOT NULL, obra_id uuid NOT NULL,
 tipologia_id uuid NOT NULL, modulacao_id uuid NOT NULL, codigo text NOT NULL,
 descricao text NOT NULL, origem text NOT NULL, importado_por uuid,
 criado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE ew_tipologias_interna.vinculos_exatos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_tipologias_interna.vinculos_exatos FROM PUBLIC,anon,authenticated;

CREATE FUNCTION ew_tipologias_interna.par_exato(
 emp uuid, local_obra text, referencia text, texto text, qtd integer
) RETURNS TABLE(t_id uuid,m_id uuid) LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT t.id,m.id FROM public.tipologias t
 JOIN public.tipologias_modulacoes m ON m.empresa_id=t.empresa_id AND m.tipologia_principal_id=t.id
 WHERE t.empresa_id=emp AND t.tipologia_principal_id IS NULL AND NOT t.provisoria
 AND btrim(referencia)<>'' AND btrim(texto)<>''
 AND btrim(referencia) COLLATE "C"<>btrim(local_obra)
 AND btrim(referencia) !~* '^EA[0-9]'
 AND btrim(t.codigo) COLLATE "C"=btrim(referencia)
 AND btrim(t.descricao) COLLATE "C"=btrim(texto)
 AND btrim(m.descricao) COLLATE "C"=btrim(texto)
 AND NOT EXISTS (SELECT FROM public.tipologias x WHERE x.empresa_id=emp AND x.id<>t.id
   AND btrim(x.codigo) COLLATE "C"=btrim(referencia))
 AND NOT EXISTS (SELECT FROM public.tipologias_modulacoes x WHERE x.empresa_id=emp
   AND x.tipologia_principal_id=t.id AND x.id<>m.id)
 AND (SELECT count(DISTINCT n)<=1 AND coalesce(bool_and(n BETWEEN 1 AND 100),true)
   FROM unnest(ARRAY[qtd,t.quantidade_modulos,m.quantidade_modulos,
    ew_tipologias_interna.modulos_explicitos(texto)]) n)
 -- Uma autorização anterior, inclusive revogada, nunca é contornada.
 AND NOT EXISTS (SELECT FROM ew_tipologias_interna.regras_cem r WHERE r.empresa_id=emp
   AND r.descricao_origem COLLATE "C"=btrim(texto))
 AND NOT EXISTS (SELECT FROM public.esquadrias e WHERE e.empresa_id=emp
   AND btrim(e.descricao) COLLATE "C"=btrim(texto)
   AND (e.modulacao_id<>m.id OR e.tipologia_id<>t.id))
 AND NOT EXISTS (SELECT FROM public.classificacoes_tipologias_auditoria a WHERE a.empresa_id=emp
   AND btrim(a.descricao_origem) COLLATE "C"=btrim(texto) AND a.modulacao_id<>m.id)
$$;

CREATE FUNCTION ew_tipologias_interna.vincular_exata() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE par record;
BEGIN
 IF NEW.tipologia_id IS NOT NULL OR NEW.modulacao_id IS NOT NULL OR NEW.reconhecimento_regra_cem_id IS NOT NULL
    OR nullif(btrim(NEW.rotulo_tipologia_relatorio),'') IS NULL OR auth.uid() IS NULL
    OR public.ew_pode(NEW.empresa_id,'obras.importar') IS NOT TRUE THEN RETURN NEW; END IF;
 PERFORM ew_tipologias_interna.bloquear_empresa(NEW.empresa_id);
 SELECT * INTO par FROM ew_tipologias_interna.par_exato(NEW.empresa_id,NEW.codigo,
   NEW.rotulo_tipologia_relatorio,NEW.descricao,NEW.quantidade_modulos);
 IF FOUND THEN
   NEW.tipologia_id:=par.t_id;
   NEW.modulacao_id:=par.m_id;
   INSERT INTO ew_tipologias_interna.vinculos_exatos
    (esquadria_id,empresa_id,obra_id,tipologia_id,modulacao_id,codigo,descricao,origem,importado_por)
    VALUES(NEW.id,NEW.empresa_id,NEW.obra_id,par.t_id,par.m_id,NEW.rotulo_tipologia_relatorio,NEW.descricao,'CEM',auth.uid());
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION ew_tipologias_interna.par_exato(uuid,text,text,text,integer),
 ew_tipologias_interna.vincular_exata() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER ew_tipologia_cem_exata BEFORE INSERT ON public.esquadrias
 FOR EACH ROW WHEN (NEW.rotulo_tipologia_relatorio IS NOT NULL)
 EXECUTE FUNCTION ew_tipologias_interna.vincular_exata();
COMMIT;
