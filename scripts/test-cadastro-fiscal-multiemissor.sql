\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;CREATE ROLE authenticated NOLOGIN;CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida';END IF;END $$;
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT e='00000000-0000-0000-0000-000000000001' AND auth.uid()='00000000-0000-0000-0000-000000000099' AND (current_setting('test.escrita',true)='sim' OR k NOT IN('financeiro.faturar','cadastros.editar')) $$;
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid REFERENCES empresas(id),nome text,codigo text,arquivada_em timestamptz,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_empresas_faturamento_catalogo(id uuid PRIMARY KEY,empresa_id uuid REFERENCES empresas(id),nome text,ativo boolean,UNIQUE(empresa_id,id));
CREATE TABLE public.ew_obra_orcamento_niveis(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,linha integer,empresa_faturamento_id uuid,nivel_nome text,categoria_base text,valor numeric,faturar boolean,FOREIGN KEY(empresa_id,obra_id) REFERENCES obras(empresa_id,id),FOREIGN KEY(empresa_id,empresa_faturamento_id) REFERENCES ew_empresas_faturamento_catalogo(empresa_id,id));
INSERT INTO empresas VALUES('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
INSERT INTO obras VALUES('60000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Obra sintética','TESTE',NULL);
INSERT INTO ew_empresas_faturamento_catalogo VALUES('70000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','GVG (sintética)',true),('70000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','Artefal (sintética)',true),('70000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002','Outra empresa',true);
INSERT INTO ew_obra_orcamento_niveis SELECT gen_random_uuid(),'00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000001',v.linha,v.emissor::uuid,v.nome,v.categoria,v.valor,v.faturar FROM (VALUES(1,'70000000-0000-0000-0000-000000000001','Fabricação','fabricacao',32000,true),(2,'70000000-0000-0000-0000-000000000001','Instalação','instalacao',8000,true),(3,'70000000-0000-0000-0000-000000000002','Outros insumos','outros',24000,true),(4,'70000000-0000-0000-0000-000000000001','Alumínio','aluminio',73200,false))v(linha,emissor,nome,categoria,valor,faturar);
CREATE TEMP TABLE orcamento_original AS SELECT * FROM ew_obra_orcamento_niveis;
\ir ../database/proposals/20261128_cadastro_fiscal_multiplos_emissores.sql
GRANT EXECUTE ON FUNCTION public.ew_fiscal_cadastros(uuid),public.ew_fiscal_cadastro_salvar(uuid,uuid,text,uuid,jsonb),public.ew_fiscal_previa_obra(uuid,uuid) TO authenticated;
SELECT set_config('test.uid','00000000-0000-0000-0000-000000000099',false),set_config('test.escrita','sim',false);
SET ROLE authenticated;
DO $$ DECLARE e uuid:='00000000-0000-0000-0000-000000000001';o uuid:='60000000-0000-0000-0000-000000000001';a uuid:='70000000-0000-0000-0000-000000000001';b uuid:='70000000-0000-0000-0000-000000000002';op uuid:=gen_random_uuid();j jsonb;denied boolean:=false;
BEGIN
 PERFORM public.ew_fiscal_cadastro_salvar(e,op,'EMISSOR',a,'{"razao":"Emissor sintético A"}');
 IF public.ew_fiscal_cadastro_salvar(e,op,'EMISSOR',a,'{"razao":"Emissor sintético A"}')->>'repetido'<>'true' THEN RAISE EXCEPTION 'Idempotência';END IF;
 PERFORM public.ew_fiscal_cadastro_salvar(e,gen_random_uuid(),'EMISSOR',b,'{"razao":"Emissor sintético B"}');
 PERFORM public.ew_fiscal_cadastro_salvar(e,gen_random_uuid(),'OBRA',o,'{"razao":"Cliente sintético","entrega":"Local de obra"}');
 j:=public.ew_fiscal_previa_obra(e,o);
 IF jsonb_array_length(j->'grupos')<>2 OR j->>'emissao_habilitada'<>'false' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'grupos') g WHERE g->>'emissor_id'=a::text AND (g->>'valor_contratual')::numeric=40000 AND jsonb_array_length(g->'linhas')=2) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'grupos') g WHERE g->>'emissor_id'=b::text AND (g->>'valor_contratual')::numeric=24000 AND jsonb_array_length(g->'linhas')=1) THEN RAISE EXCEPTION 'Separação de emissoras incorreta';END IF;
 BEGIN PERFORM public.ew_fiscal_cadastro_salvar(e,gen_random_uuid(),'EMISSOR','70000000-0000-0000-0000-000000000003','{}');EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Emissor de outra empresa aceito';END IF;
 denied:=false;BEGIN PERFORM public.ew_fiscal_cadastro_salvar(e,gen_random_uuid(),'EMISSOR',a,'{"certificado":"não armazenar"}');EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Segredo aceito';END IF;
 PERFORM set_config('test.escrita','nao',true);
 denied:=false;BEGIN PERFORM public.ew_fiscal_cadastro_salvar(e,gen_random_uuid(),'EMISSOR',a,'{}');EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Consulta alterou cadastro';END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF EXISTS(SELECT * FROM orcamento_original EXCEPT SELECT * FROM ew_obra_orcamento_niveis) OR (SELECT count(*) FROM ew_fiscal_interna.auditoria)<>3 THEN RAISE EXCEPTION 'Orçamento ou auditoria divergente';END IF;
 IF has_function_privilege('anon','public.ew_fiscal_previa_obra(uuid,uuid)','EXECUTE') OR has_table_privilege('authenticated','ew_fiscal_interna.emissores','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'ACL fiscal';END IF;
END $$;
\echo PASS: duas emissoras na mesma obra, cadastro separado, flags, histórico e emissão bloqueada
