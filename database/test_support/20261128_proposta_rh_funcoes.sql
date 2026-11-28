-- Candidate for isolated testing only. Historical employee descriptions remain intact.
BEGIN;
CREATE TABLE ew_financeiro_interna.rh_funcoes(
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),id uuid NOT NULL,nome text NOT NULL CHECK(char_length(btrim(nome)) BETWEEN 2 AND 100),ativo boolean NOT NULL DEFAULT true,
 criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(empresa_id,id)
);
CREATE UNIQUE INDEX rh_funcoes_nome_unico ON ew_financeiro_interna.rh_funcoes(empresa_id,lower(regexp_replace(btrim(nome),'[[:space:]]+',' ','g')));
CREATE TABLE ew_financeiro_interna.rh_funcoes_auditoria(empresa_id uuid NOT NULL,operacao_id uuid NOT NULL,funcao_id uuid NOT NULL,antes jsonb,depois jsonb NOT NULL,usuario_id uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(empresa_id,operacao_id),FOREIGN KEY(empresa_id,funcao_id) REFERENCES ew_financeiro_interna.rh_funcoes(empresa_id,id));
ALTER TABLE ew_financeiro_interna.rh_funcoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.rh_funcoes_auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.rh_funcoes,ew_financeiro_interna.rh_funcoes_auditoria FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD COLUMN funcao_id uuid,ADD CONSTRAINT funcionarios_funcao_fk FOREIGN KEY(empresa_id,funcao_id) REFERENCES ew_financeiro_interna.rh_funcoes(empresa_id,id);
-- Import distinct historical spellings, without altering the recorded original names.
INSERT INTO ew_financeiro_interna.rh_funcoes(empresa_id,id,nome,criado_por)
 SELECT DISTINCT ON (empresa_id,lower(regexp_replace(btrim(funcao),'[[:space:]]+',' ','g'))) empresa_id,gen_random_uuid(),regexp_replace(btrim(funcao),'[[:space:]]+',' ','g'),criado_por
 FROM ew_financeiro_interna.funcionarios_industriais WHERE char_length(btrim(funcao)) BETWEEN 2 AND 100
 ORDER BY empresa_id,lower(regexp_replace(btrim(funcao),'[[:space:]]+',' ','g')),criado_em,id;
UPDATE ew_financeiro_interna.funcionarios_industriais f SET funcao_id=c.id FROM ew_financeiro_interna.rh_funcoes c WHERE c.empresa_id=f.empresa_id AND lower(c.nome)=lower(regexp_replace(btrim(f.funcao),'[[:space:]]+',' ','g'));
CREATE FUNCTION public.ew_rh_funcoes_listar(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome,'ativo',ativo) ORDER BY nome,id),'[]'::jsonb) FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id);
END $fn$;
CREATE FUNCTION public.ew_rh_funcao_salvar(p_empresa_id uuid,p_operacao_id uuid,p_funcao_id uuid,p_nome text,p_ativo boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE a ew_financeiro_interna.rh_funcoes%ROWTYPE;old jsonb;payload jsonb;v_id uuid;v_nome text;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 v_nome:=regexp_replace(btrim(p_nome),'[[:space:]]+',' ','g');
 IF p_operacao_id IS NULL OR p_ativo IS NULL OR v_nome IS NULL OR char_length(v_nome) NOT BETWEEN 2 AND 100 OR v_nome~'[[:cntrl:]]' THEN RAISE EXCEPTION 'Função inválida.';END IF;
 v_id:=coalesce(p_funcao_id,p_operacao_id);
 payload:=jsonb_build_object('id',v_id,'nome',v_nome,'ativo',p_ativo);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RH_FUNCOES',0));
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rh_funcoes_auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id) THEN
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rh_funcoes_auditoria WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id AND depois=payload) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
 RETURN payload||jsonb_build_object('repetido',true);END IF;
 SELECT * INTO a FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id AND id=v_id FOR UPDATE;
 IF p_funcao_id IS NOT NULL AND NOT FOUND THEN RAISE EXCEPTION 'Função inexistente.';END IF;
 IF p_funcao_id IS NULL AND FOUND THEN RAISE EXCEPTION 'Identificador já utilizado.';END IF;
 IF p_funcao_id IS NULL THEN INSERT INTO ew_financeiro_interna.rh_funcoes(empresa_id,id,nome,ativo,criado_por) VALUES(p_empresa_id,v_id,v_nome,p_ativo,auth.uid());
 ELSE old:=jsonb_build_object('id',a.id,'nome',a.nome,'ativo',a.ativo);UPDATE ew_financeiro_interna.rh_funcoes SET nome=v_nome,ativo=p_ativo WHERE empresa_id=p_empresa_id AND id=v_id;END IF;
 INSERT INTO ew_financeiro_interna.rh_funcoes_auditoria(empresa_id,operacao_id,funcao_id,antes,depois,usuario_id) VALUES(p_empresa_id,p_operacao_id,v_id,old,payload,auth.uid());
 RETURN payload||jsonb_build_object('repetido',false);
END $fn$;
-- All new employees, even through an older client, must resolve to a registered active function.
CREATE FUNCTION ew_financeiro_interna.rh_guardar_funcao() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE f ew_financeiro_interna.rh_funcoes%ROWTYPE;
BEGIN
 SELECT * INTO f FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=NEW.empresa_id AND ativo
 AND lower(nome)=lower(regexp_replace(btrim(NEW.funcao),'[[:space:]]+',' ','g')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Selecione uma função ativa cadastrada no RH.';END IF;
 NEW.funcao_id:=f.id;NEW.funcao:=f.nome;RETURN NEW;
END $fn$;
CREATE TRIGGER rh_funcao_obrigatoria BEFORE INSERT ON ew_financeiro_interna.funcionarios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.rh_guardar_funcao();
CREATE FUNCTION public.ew_rh_funcionario_cadastrar(p_empresa_id uuid,p_operacao_id uuid,p_funcao_id uuid,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE nome_func text;old_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 IF p_operacao_id IS NULL OR p_funcao_id IS NULL OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Cadastro inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RH_FUNCOES',0));
 SELECT funcao_id,funcao INTO old_id,nome_func FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN IF old_id IS DISTINCT FROM p_funcao_id THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
 ELSE SELECT nome INTO nome_func FROM ew_financeiro_interna.rh_funcoes WHERE empresa_id=p_empresa_id AND id=p_funcao_id AND ativo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Função indisponível.';END IF;END IF;
 RETURN public.ew_industrial_cadastrar(p_empresa_id,p_operacao_id,'FUNCIONARIO',p_dados||jsonb_build_object('funcao',nome_func));
END $fn$;
REVOKE ALL ON FUNCTION public.ew_rh_funcoes_listar(uuid),public.ew_rh_funcao_salvar(uuid,uuid,uuid,text,boolean),public.ew_rh_funcionario_cadastrar(uuid,uuid,uuid,jsonb),ew_financeiro_interna.rh_guardar_funcao() FROM PUBLIC,anon,authenticated,service_role;
-- No production grants. Fixture grants only.
COMMIT;
