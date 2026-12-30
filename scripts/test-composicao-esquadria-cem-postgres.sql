-- EWGEST — Teste automatizado em PostgreSQL 17 descartável para Issue #280:
-- Valida migração SQL v46.30.17, importação atômica de composição por esquadria,
-- reutilização de catálogos sem duplicação, variantes internas determinísticas por empresa,
-- consulta de estoque físico (zerado, outro galpão, saldo positivo, sem vínculo, isolamento),
-- recuperação idempotente de obra legada sem alterar estoque/histórico e rollback completo.

\set ON_ERROR_STOP on

-- 1. Fixture mínima compatível com o schema real do EWGEST (em PostgreSQL descartável de CI)
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS auth;

CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;

CREATE TABLE public.empresas (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), nome text NOT NULL);
CREATE TABLE public.usuarios_empresas (
  usuario_id uuid NOT NULL, empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  perfil text NOT NULL, nivel_acesso smallint NOT NULL DEFAULT 1,
  PRIMARY KEY (usuario_id, empresa_id)
);
CREATE TABLE public.usuarios_login (
  usuario_id uuid NOT NULL, empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  perfil text NOT NULL, nivel_acesso smallint NOT NULL DEFAULT 1,
  ativo boolean NOT NULL DEFAULT true, excluido_em timestamptz NULL,
  PRIMARY KEY (usuario_id, empresa_id)
);
CREATE TABLE public.ew_niveis_permissoes (
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  nivel smallint NOT NULL, chave text NOT NULL, permitido boolean NOT NULL,
  PRIMARY KEY (empresa_id, nivel, chave)
);
CREATE TABLE public.tipologias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  codigo text NOT NULL
);
CREATE TABLE public.obras (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  codigo text, nome text NOT NULL, cliente text,
  situacao text NOT NULL DEFAULT 'ativa',
  arquivada_em timestamptz NULL, cadastro_manual boolean NOT NULL DEFAULT false
);
CREATE TABLE public.esquadrias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
  codigo text NOT NULL, descricao text, localizacao text,
  largura_mm numeric NOT NULL, altura_mm numeric NOT NULL,
  quantidade integer NOT NULL, qtd_liberada integer NOT NULL DEFAULT 0,
  qtd_fabricada integer NOT NULL DEFAULT 0,
  tipologia_id uuid NULL REFERENCES public.tipologias(id),
  rotulo_tipologia_relatorio text NULL, quantidade_modulos integer NULL,
  reconhecimento_regra_cem_id uuid NULL
);
CREATE TABLE public.ew_perfis (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  codigo text NOT NULL, fabricante text NOT NULL, descricao text NOT NULL,
  linha text NOT NULL DEFAULT '', prenativo text NOT NULL DEFAULT '',
  peso_kg_m numeric NULL, unidade_referencia text NOT NULL DEFAULT 'BARRA',
  ativo boolean NOT NULL DEFAULT true,
  UNIQUE (empresa_id, codigo, fabricante)
);
CREATE TABLE public.ew_acessorios (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  codigo text NOT NULL, fabricante text NOT NULL, descricao text NOT NULL,
  linha text NOT NULL DEFAULT '', prenativo text NOT NULL DEFAULT '',
  unidade_item text NOT NULL DEFAULT 'PC', unidade_embalagem text NOT NULL DEFAULT '',
  ativo boolean NOT NULL DEFAULT true,
  UNIQUE (empresa_id, codigo, fabricante)
);
CREATE TABLE public.ew_materiais_alias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  tipo text NOT NULL, perfil_id uuid NULL REFERENCES public.ew_perfis(id),
  acessorio_id uuid NULL REFERENCES public.ew_acessorios(id),
  fabricante text NOT NULL, codigo_alternativo text NOT NULL
);
CREATE TABLE public.ew_materiais_variacoes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  tipo text NOT NULL,
  perfil_id uuid NULL REFERENCES public.ew_perfis(id),
  acessorio_id uuid NULL REFERENCES public.ew_acessorios(id),
  acabamento text NOT NULL DEFAULT 'NÃO INFORMADO',
  cor text NOT NULL DEFAULT 'NÃO INFORMADA',
  codigo_cor text NOT NULL DEFAULT '',
  ativo boolean NOT NULL DEFAULT true,
  UNIQUE (empresa_id, tipo, perfil_id, acessorio_id, acabamento, cor, codigo_cor)
);
CREATE TABLE public.ew_estoque_obras_movimentos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  obra_id uuid NOT NULL REFERENCES public.obras(id),
  variacao_id uuid NOT NULL REFERENCES public.ew_materiais_variacoes(id),
  comprimento_mm integer NULL, unidade text NOT NULL,
  quantidade_delta numeric NOT NULL, origem text NOT NULL DEFAULT 'ENTRADA',
  local_estoque text NOT NULL DEFAULT 'IMBIRIBEIRA',
  criado_em timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN END; $$;
CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS(
    SELECT 1 FROM public.usuarios_login ul
    JOIN public.usuarios_empresas ue ON ue.usuario_id=ul.usuario_id AND ue.empresa_id=ul.empresa_id
    JOIN public.ew_niveis_permissoes np ON np.empresa_id=ue.empresa_id AND np.nivel=ue.nivel_acesso
      AND np.chave=p_chave AND np.permitido
    WHERE ul.usuario_id=auth.uid() AND ul.empresa_id=p_empresa_id AND ul.ativo AND ul.excluido_em IS NULL
  );
$$;
CREATE OR REPLACE FUNCTION public.ew_pode_atual(p_chave text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS(SELECT 1 FROM public.usuarios_login ul WHERE ul.usuario_id=auth.uid() AND public.ew_pode(ul.empresa_id,p_chave));
$$;
CREATE OR REPLACE FUNCTION public.ew_exigir_permissao(p_chave text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.ew_pode_atual(p_chave) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: %', p_chave; END IF;
END;
$$;
CREATE OR REPLACE FUNCTION public.ew_criar_obra_estoque(p_empresa_id uuid, p_nome text, p_codigo text) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE v_id uuid;
BEGIN
  INSERT INTO public.obras(empresa_id, nome, codigo) VALUES (p_empresa_id, p_nome, p_codigo) RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id);
END;
$$;
CREATE OR REPLACE FUNCTION public.ew_buscar_regra_cem(p_empresa_id uuid, p_descricao text, p_modulos integer) RETURNS uuid
LANGUAGE sql AS $$ SELECT NULL::uuid; $$;

-- Stub fiel de ew_importar_cem_conciliado que cadastra/reutiliza ew_perfis, ew_acessorios e ew_materiais_variacoes
CREATE OR REPLACE FUNCTION public.ew_importar_cem_conciliado(
  p_empresa_id uuid, p_codigo_obra text, p_perfis jsonb, p_acessorios jsonb, p_operacao_id uuid, p_decisoes jsonb
) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_item jsonb; v_var jsonb; v_mat_id uuid; v_var_id uuid;
  v_np int := 0; v_ep int := 0; v_na int := 0; v_ea int := 0; v_nv int := 0; v_lk int := 0;
BEGIN
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_perfis) LOOP
    SELECT id INTO v_mat_id FROM public.ew_perfis
     WHERE empresa_id=p_empresa_id AND upper(codigo)=upper(v_item->>'codigo') AND upper(fabricante)=upper(v_item->>'fabricante');
    IF v_mat_id IS NULL THEN
      INSERT INTO public.ew_perfis(empresa_id, codigo, fabricante, descricao)
      VALUES (p_empresa_id, upper(v_item->>'codigo'), upper(v_item->>'fabricante'), v_item->>'descricao')
      RETURNING id INTO v_mat_id;
      v_np := v_np + 1;
    ELSE v_ep := v_ep + 1; END IF;
    FOR v_var IN SELECT value FROM jsonb_array_elements(v_item->'variacoes') LOOP
      SELECT id INTO v_var_id FROM public.ew_materiais_variacoes
       WHERE empresa_id=p_empresa_id AND tipo='perfil' AND perfil_id=v_mat_id
         AND acabamento=upper(v_var->>'acabamento') AND cor=upper(v_var->>'cor') AND codigo_cor=upper(coalesce(v_var->>'codigo_cor',''));
      IF v_var_id IS NULL THEN
        INSERT INTO public.ew_materiais_variacoes(empresa_id, tipo, perfil_id, acabamento, cor, codigo_cor)
        VALUES (p_empresa_id, 'perfil', v_mat_id, upper(v_var->>'acabamento'), upper(v_var->>'cor'), upper(coalesce(v_var->>'codigo_cor','')))
        RETURNING id INTO v_var_id;
        v_nv := v_nv + 1;
      END IF;
      v_lk := v_lk + 1;
    END LOOP;
  END LOOP;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_acessorios) LOOP
    SELECT id INTO v_mat_id FROM public.ew_acessorios
     WHERE empresa_id=p_empresa_id AND upper(codigo)=upper(v_item->>'codigo') AND upper(fabricante)=upper(v_item->>'fabricante');
    IF v_mat_id IS NULL THEN
      INSERT INTO public.ew_acessorios(empresa_id, codigo, fabricante, descricao)
      VALUES (p_empresa_id, upper(v_item->>'codigo'), upper(v_item->>'fabricante'), v_item->>'descricao')
      RETURNING id INTO v_mat_id;
      v_na := v_na + 1;
    ELSE v_ea := v_ea + 1; END IF;
    FOR v_var IN SELECT value FROM jsonb_array_elements(v_item->'variacoes') LOOP
      SELECT id INTO v_var_id FROM public.ew_materiais_variacoes
       WHERE empresa_id=p_empresa_id AND tipo='acessorio' AND acessorio_id=v_mat_id
         AND acabamento=upper(v_var->>'acabamento') AND cor=upper(v_var->>'cor') AND codigo_cor=upper(coalesce(v_var->>'codigo_cor',''));
      IF v_var_id IS NULL THEN
        INSERT INTO public.ew_materiais_variacoes(empresa_id, tipo, acessorio_id, acabamento, cor, codigo_cor)
        VALUES (p_empresa_id, 'acessorio', v_mat_id, upper(v_var->>'acabamento'), upper(v_var->>'cor'), upper(coalesce(v_var->>'codigo_cor','')))
        RETURNING id INTO v_var_id;
        v_nv := v_nv + 1;
      END IF;
      v_lk := v_lk + 1;
    END LOOP;
  END LOOP;
  RETURN jsonb_build_object(
    'perfis_novos', v_np, 'perfis_existentes', v_ep,
    'acessorios_novos', v_na, 'acessorios_existentes', v_ea,
    'variacoes_novas', v_nv, 'vinculos_por_obra', v_lk,
    'esquadrias_alteradas', 0, 'estoque_fisico_alterado', false
  );
END;
$$;

-- 2. Aplica a migração proposta (Issue #280)
\i database/proposals/20261230_composicao_esquadria_cem_v463017.sql

-- 3. Cenários de teste reais (importação, variantes, estoque por galpão, isolamento multiempresa, legado e permissões)
DO $$
DECLARE
  v_emp_a uuid := '11111111-1111-1111-1111-111111111111';
  v_emp_b uuid := '22222222-2222-2222-2222-222222222222';
  v_adm_a uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_sem_perm uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  v_adm_b uuid := 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  v_res1 jsonb;
  v_res2 jsonb;
  v_obra1 uuid;
  v_obra2 uuid;
  v_esq1 uuid;
  v_esq2 uuid;
  v_esq1_obra2 uuid;
  v_var1 uuid;
  v_var2 uuid;
  v_var1_obra2 uuid;
  v_comp jsonb;
  v_est_geral jsonb;
  v_est_afog jsonb;
  v_var_cg_pint uuid;
  v_var_ac1 uuid;
  v_obra_legada uuid;
  v_esq_legada uuid;
  v_rec1 jsonb;
  v_rec2 jsonb;
  v_denied boolean := false;
BEGIN
  INSERT INTO public.empresas(id, nome) VALUES (v_emp_a, 'Empresa A'), (v_emp_b, 'Empresa B');
  INSERT INTO public.usuarios_empresas VALUES
    (v_adm_a, v_emp_a, 'administrador', 1),
    (v_sem_perm, v_emp_a, 'operador', 8),
    (v_adm_b, v_emp_b, 'administrador', 1);
  INSERT INTO public.usuarios_login VALUES
    (v_adm_a, v_emp_a, 'administrador', 1, true, NULL),
    (v_sem_perm, v_emp_a, 'operador', 8, true, NULL),
    (v_adm_b, v_emp_b, 'administrador', 1, true, NULL);
  INSERT INTO public.ew_niveis_permissoes VALUES
    (v_emp_a, 1, 'obras.importar', true),
    (v_emp_a, 1, 'obras.consultar', true),
    (v_emp_a, 1, 'liberacoes.criar', true),
    (v_emp_a, 1, 'estoque.consultar', true),
    (v_emp_b, 1, 'obras.importar', true),
    (v_emp_b, 1, 'obras.consultar', true),
    (v_emp_b, 1, 'liberacoes.criar', true);

  -- Autentica como ADM da Empresa A
  PERFORM set_config('request.jwt.claim.sub', v_adm_a::text, true);

  -- 3.1 Importa Obra 1 com:
  --     - esq1 e esq2 (composição integral confirmada -> COMPLETA com variantes distintas)
  --     - esq3 (perfis/acessórios CEM sem confirmação de vidros/outros -> FORÇADA como PARCIAL sem variante,
  --       e contendo itens com quantidade necessária 0 e NULL para provar que NÃO vira ZERADO)
  v_res1 := public.ew_importar_obra_cem(
    v_emp_a, 'OB-280-1', 'Obra Teste 280', 'Cliente A',
    jsonb_build_array(
      jsonb_build_object(
        'codigo', 'EA01', 'descricao', 'JANELA 2F', 'localizacao', 'SALA',
        'referencia_tipologia', 'GOLD-JCR2F', 'quantidade', 2, 'largura_mm', 1200, 'altura_mm', 1000,
        'cem_itemobra', '1', 'composicao_status', 'COMPLETA', 'composicao_integral_confirmada', true,
        'composicao', jsonb_build_array(
          jsonb_build_object('tipo','perfil','codigo_cem','CG1016','fabricante_cem','HYDRO','descricao_cem','MARCO','acabamento','PINTURA','cor','PINTURA RAL 9005','codigo_cor','PINTURA RAL 9005','unidade','CORTE','comprimento_corte_mm',1200,'quantidade_calculo_total',4,'quantidade_calculo_unitaria',2,'linhas_calculo',2),
          jsonb_build_object('tipo','acessorio','codigo_cem','AC001','fabricante_cem','FERMAX','descricao_cem','FECHO','acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','unidade','PC','comprimento_corte_mm',NULL,'quantidade_calculo_total',4,'quantidade_calculo_unitaria',2,'linhas_calculo',1)
        )
      ),
      jsonb_build_object(
        'codigo', 'EA01', 'descricao', 'JANELA 2F', 'localizacao', 'QUARTO',
        'referencia_tipologia', 'GOLD-JCR2F', 'quantidade', 1, 'largura_mm', 1200, 'altura_mm', 1000,
        'cem_itemobra', '2', 'composicao_status', 'COMPLETA', 'composicao_integral_confirmada', true,
        'composicao', jsonb_build_array(
          jsonb_build_object('tipo','perfil','codigo_cem','CG1016','fabricante_cem','HYDRO','descricao_cem','MARCO','acabamento','NATURAL','cor','NATURAL','codigo_cor','','unidade','CORTE','comprimento_corte_mm',1200,'quantidade_calculo_total',2,'quantidade_calculo_unitaria',2,'linhas_calculo',1),
          jsonb_build_object('tipo','acessorio','codigo_cem','AC001','fabricante_cem','FERMAX','descricao_cem','FECHO','acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','unidade','PC','comprimento_corte_mm',NULL,'quantidade_calculo_total',2,'quantidade_calculo_unitaria',2,'linhas_calculo',1)
        )
      ),
      jsonb_build_object(
        'codigo', 'EA02', 'descricao', 'FIXO SEM VIDRO CONFIRMADO', 'localizacao', 'HALL',
        'referencia_tipologia', 'GOLD-FIXO', 'quantidade', 1, 'largura_mm', 1000, 'altura_mm', 1000,
        'cem_itemobra', '3', 'composicao_status', 'COMPLETA', 'composicao_integral_confirmada', false,
        'composicao', jsonb_build_array(
          jsonb_build_object('tipo','perfil','codigo_cem','CG1016','fabricante_cem','HYDRO','descricao_cem','MARCO','acabamento','NATURAL','cor','NATURAL','codigo_cor','','unidade','CORTE','comprimento_corte_mm',1000,'quantidade_calculo_total',0,'quantidade_calculo_unitaria',0,'linhas_calculo',1),
          jsonb_build_object('tipo','acessorio','codigo_cem','AC001','fabricante_cem','FERMAX','descricao_cem','FECHO','acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','unidade','PC','comprimento_corte_mm',NULL,'quantidade_calculo_total',NULL,'quantidade_calculo_unitaria',NULL,'linhas_calculo',1)
        )
      )
    ),
    jsonb_build_array(
      jsonb_build_object('codigo','CG1016','fabricante','HYDRO','descricao','MARCO','variacoes',jsonb_build_array(
        jsonb_build_object('acabamento','PINTURA','cor','PINTURA RAL 9005','codigo_cor','PINTURA RAL 9005','linhas_calculo',2),
        jsonb_build_object('acabamento','NATURAL','cor','NATURAL','codigo_cor','','linhas_calculo',2)
      ))
    ),
    jsonb_build_array(
      jsonb_build_object('codigo','AC001','fabricante','FERMAX','descricao','FECHO','variacoes',jsonb_build_array(
        jsonb_build_object('acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','linhas_calculo',3)
      ))
    ),
    gen_random_uuid(), '[]'::jsonb
  );

  IF (v_res1->>'composicoes_gravadas')::int <> 3
     OR (v_res1->>'composicoes_completas')::int <> 2
     OR (v_res1->>'composicoes_parciais')::int <> 1 THEN
    RAISE EXCEPTION 'Esperadas 2 completas e 1 parcial (sem confirmação integral), obtido: %', v_res1;
  END IF;

  v_obra1 := (v_res1->>'obra_id')::uuid;
  v_esq1 := (v_res1->'esquadrias_ids'->>0)::uuid;
  v_esq2 := (v_res1->'esquadrias_ids'->>1)::uuid;

  -- Esquadria 3 (sem confirmação de vidros/outros componentes) DEVE ficar PARCIAL e SEM variante interna
  IF (SELECT composicao_status FROM public.esquadrias WHERE id = (v_res1->'esquadrias_ids'->>2)::uuid) <> 'PARCIAL'
     OR (SELECT variante_interna_id FROM public.esquadrias WHERE id = (v_res1->'esquadrias_ids'->>2)::uuid) IS NOT NULL THEN
    RAISE EXCEPTION 'Composição sem confirmação integral de vidros/outros componentes nunca pode ser COMPLETA nem gerar variante integral.';
  END IF;

  -- Esquadria 3 possui itens com quantidade necessária 0 e NULL: NENHUM pode virar ZERADO/falta confirmada!
  v_est_geral := public.ew_consultar_estoque_composicao_esquadria(v_emp_a, (v_res1->'esquadrias_ids'->>2)::uuid, 'AFOGADOS');
  IF (SELECT count(*) FROM jsonb_array_elements(v_est_geral->'itens') x WHERE x->>'status_estoque' <> 'SEM_NECESSIDADE_CONFIRMADA') <> 0 THEN
    RAISE EXCEPTION 'Itens com quantidade necessária zero ou desconhecida não podem apontar falta confirmada: %', v_est_geral;
  END IF;

  SELECT variante_interna_id INTO v_var1 FROM public.esquadrias WHERE id = v_esq1;
  SELECT variante_interna_id INTO v_var2 FROM public.esquadrias WHERE id = v_esq2;
  IF v_var1 IS NULL OR v_var2 IS NULL OR v_var1 = v_var2 THEN
    RAISE EXCEPTION 'Variantes internas de acabamentos distintos não podem coincidir (% vs %)', v_var1, v_var2;
  END IF;
  IF (SELECT resumo_canonico->>'escopo_composicao' FROM public.ew_esquadrias_variantes WHERE id = v_var1) <> 'INTEGRAL' THEN
    RAISE EXCEPTION 'Variante interna deve registrar escopo_composicao = INTEGRAL.';
  END IF;
  -- Catálogo não duplicou: 1 perfil CG1016 e 1 acessório AC001
  IF (SELECT count(*) FROM public.ew_perfis WHERE empresa_id = v_emp_a) <> 1
     OR (SELECT count(*) FROM public.ew_acessorios WHERE empresa_id = v_emp_a) <> 1 THEN
    RAISE EXCEPTION 'Catálogo de perfis/acessórios foi duplicado indevidamente.';
  END IF;

  -- 3.2 Segunda obra na MESMA empresa com composição integral idêntica à esq1 compartilha a MESMA variante interna
  v_res2 := public.ew_importar_obra_cem(
    v_emp_a, 'OB-280-2', 'Obra Teste 280 B', 'Cliente A',
    jsonb_build_array(
      jsonb_build_object(
        'codigo', 'EA01', 'descricao', 'OUTRA DESCRICAO TEXTO', 'localizacao', 'COB',
        'referencia_tipologia', 'GOLD-JCR2F', 'quantidade', 5, 'largura_mm', 1200, 'altura_mm', 1000,
        'cem_itemobra', '1', 'composicao_status', 'COMPLETA', 'composicao_integral_confirmada', true,
        'composicao', jsonb_build_array(
          jsonb_build_object('tipo','acessorio','codigo_cem','AC001','fabricante_cem','FERMAX','descricao_cem','FECHO','acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','unidade','PC','comprimento_corte_mm',NULL,'quantidade_calculo_total',10,'quantidade_calculo_unitaria',2,'linhas_calculo',1),
          jsonb_build_object('tipo','perfil','codigo_cem','CG1016','fabricante_cem','HYDRO','descricao_cem','MARCO','acabamento','PINTURA','cor','PINTURA RAL 9005','codigo_cor','PINTURA RAL 9005','unidade','CORTE','comprimento_corte_mm',1200,'quantidade_calculo_total',10,'quantidade_calculo_unitaria',2,'linhas_calculo',1)
        )
      )
    ),
    '[]'::jsonb, '[]'::jsonb, gen_random_uuid(), '[]'::jsonb
  );
  v_obra2 := (v_res2->>'obra_id')::uuid;
  v_esq1_obra2 := (v_res2->'esquadrias_ids'->>0)::uuid;
  SELECT variante_interna_id INTO v_var1_obra2 FROM public.esquadrias WHERE id = v_esq1_obra2;
  IF v_var1_obra2 IS DISTINCT FROM v_var1 THEN
    RAISE EXCEPTION 'Composição equivalente na mesma empresa deveria reutilizar variante_interna_id (% vs %)', v_var1, v_var1_obra2;
  END IF;

  -- 3.3 Consulta de composição e aviso de estoque físico por galpão (sem somar outra obra!)
  v_comp := public.ew_consultar_composicao_esquadria(v_emp_a, v_esq1);
  IF jsonb_array_length(v_comp->'itens') <> 2 THEN
    RAISE EXCEPTION 'Consulta de esq1 deveria retornar 2 itens: %', v_comp;
  END IF;

  SELECT id INTO v_var_cg_pint FROM public.ew_materiais_variacoes WHERE empresa_id=v_emp_a AND tipo='perfil' AND acabamento='PINTURA';
  SELECT id INTO v_var_ac1 FROM public.ew_materiais_variacoes WHERE empresa_id=v_emp_a AND tipo='acessorio';

  -- Coloca saldo físico de AC001 em IMBIRIBEIRA na Obra 1, e saldo de CG1016 SOMENTE na Obra 2 (não pode vazar para Obra 1!)
  INSERT INTO public.ew_estoque_obras_movimentos(empresa_id, obra_id, variacao_id, unidade, quantidade_delta, local_estoque)
  VALUES
    (v_emp_a, v_obra1, v_var_ac1, 'PC', 10, 'IMBIRIBEIRA'),
    (v_emp_a, v_obra2, v_var_cg_pint, 'BARRA', 50, 'AFOGADOS');

  v_est_afog := public.ew_consultar_estoque_composicao_esquadria(v_emp_a, v_esq1, 'AFOGADOS');
  IF (SELECT count(*) FROM jsonb_array_elements(v_est_afog->'itens') x WHERE x->>'codigo'='CG1016' AND x->>'status_estoque'='ZERADO') <> 1 THEN
    RAISE EXCEPTION 'CG1016 deveria estar ZERADO na Obra 1 (saldo da Obra 2 não pode vazar): %', v_est_afog;
  END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(v_est_afog->'itens') x WHERE x->>'codigo'='AC001' AND x->>'status_estoque'='SOMENTE_OUTRO_GALPAO') <> 1 THEN
    RAISE EXCEPTION 'AC001 deveria indicar SOMENTE_OUTRO_GALPAO em AFOGADOS: %', v_est_afog;
  END IF;

  v_est_geral := public.ew_consultar_estoque_composicao_esquadria(v_emp_a, v_esq1, NULL);
  IF v_est_geral->>'escopo_tipo' <> 'GERAL_OBRA'
     OR (SELECT count(*) FROM jsonb_array_elements(v_est_geral->'itens') x WHERE x->>'codigo'='AC001' AND x->>'status_estoque'='SALDO_POSITIVO' AND (x->>'suficiencia_confirmada')::boolean=false) <> 1 THEN
    RAISE EXCEPTION 'Escopo geral deveria apontar AC001 como SALDO_POSITIVO sem suficiência confirmada: %', v_est_geral;
  END IF;

  -- 3.4 Proteções de servidor:
  --     (a) ew_gravar_composicao_esquadrias_cem NUNCA pode sobrescrever esquadria já COMPLETA
  v_denied := false;
  BEGIN
    PERFORM public.ew_gravar_composicao_esquadrias_cem(
      v_emp_a, v_obra1, jsonb_build_array(v_esq1),
      jsonb_build_array(jsonb_build_object('cem_itemobra','1','composicao_status','PARCIAL','composicao','[]'::jsonb)),
      'RECUPERACAO_ZIP_LEGADO', gen_random_uuid()
    );
  EXCEPTION WHEN OTHERS THEN v_denied := true;
  END;
  IF NOT v_denied OR (SELECT count(*) FROM public.ew_esquadrias_composicao_itens WHERE esquadria_id = v_esq1) <> 2 THEN
    RAISE EXCEPTION 'ew_gravar_composicao_esquadrias_cem sobrescreveu composição histórica completa!';
  END IF;

  --     (b) ew_gravar_composicao_esquadrias_cem NUNCA pode vincular ITEMOBRA já ocupado por outra esquadria da mesma obra
  v_denied := false;
  BEGIN
    PERFORM public.ew_gravar_composicao_esquadrias_cem(
      v_emp_a, v_obra1, jsonb_build_array((v_res1->'esquadrias_ids'->>2)::uuid),
      jsonb_build_array(jsonb_build_object('cem_itemobra','1','composicao_status','PARCIAL','composicao','[]'::jsonb)),
      'RECUPERACAO_ZIP_LEGADO', gen_random_uuid()
    );
  EXCEPTION WHEN OTHERS THEN v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'ew_gravar_composicao_esquadrias_cem permitiu ITEMOBRA duplicado ou reatribuição indevida!';
  END IF;

  -- 3.5 Recuperação idempotente de obra legada (sem alterar estoque ou qtd_liberada, nem duplicar ITEMOBRA)
  INSERT INTO public.obras(empresa_id, nome, codigo) VALUES (v_emp_a, 'Obra Legada', 'LEG-01') RETURNING id INTO v_obra_legada;
  INSERT INTO public.esquadrias(empresa_id, obra_id, codigo, largura_mm, altura_mm, quantidade, qtd_liberada)
  VALUES (v_emp_a, v_obra_legada, 'EA10', 1000, 1000, 2, 1) RETURNING id INTO v_esq_legada;

  v_rec1 := public.ew_recuperar_composicao_obra_cem(
    v_emp_a, v_obra_legada,
    jsonb_build_array(jsonb_build_object(
      'esquadria_id', v_esq_legada, 'cem_itemobra', '7',
      'composicao_status', 'COMPLETA', 'composicao_integral_confirmada', true,
      'composicao', jsonb_build_array(
        jsonb_build_object('tipo','acessorio','codigo_cem','AC001','fabricante_cem','FERMAX','descricao_cem','FECHO','acabamento','NÃO INFORMADO','cor','PRETO','codigo_cor','','unidade','PC','quantidade_calculo_total',4,'quantidade_calculo_unitaria',2,'linhas_calculo',1)
      )
    )),
    gen_random_uuid()
  );
  IF (v_rec1->>'esquadrias_atualizadas')::int <> 1 OR (v_rec1->>'composicoes_completas')::int <> 1 OR (v_rec1->>'estoque_fisico_alterado')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Recuperação legada falhou: %', v_rec1;
  END IF;
  -- Re-execução idempotente preserva esquadria já completa sem reescrever itens
  v_rec2 := public.ew_recuperar_composicao_obra_cem(
    v_emp_a, v_obra_legada,
    jsonb_build_array(jsonb_build_object('esquadria_id', v_esq_legada, 'cem_itemobra', '7', 'composicao_status', 'PARCIAL', 'composicao', '[]'::jsonb)),
    gen_random_uuid()
  );
  IF (v_rec2->>'ja_completas_preservadas')::int <> 1
     OR (SELECT qtd_liberada FROM public.esquadrias WHERE id=v_esq_legada) <> 1
     OR (SELECT count(*) FROM public.ew_esquadrias_composicao_itens WHERE esquadria_id=v_esq_legada) <> 1 THEN
    RAISE EXCEPTION 'Idempotência/preservação de histórico legada falhou: %', v_rec2;
  END IF;

  -- Outra esquadria na mesma obra legada tentando usar o MESMO ITEMOBRA '7' DEVE falhar no servidor
  INSERT INTO public.esquadrias(empresa_id, obra_id, codigo, largura_mm, altura_mm, quantidade, qtd_liberada)
  VALUES (v_emp_a, v_obra_legada, 'EA11', 1000, 1000, 1, 0) RETURNING id INTO v_esq_legada;
  v_denied := false;
  BEGIN
    PERFORM public.ew_recuperar_composicao_obra_cem(
      v_emp_a, v_obra_legada,
      jsonb_build_array(jsonb_build_object(
        'esquadria_id', v_esq_legada, 'cem_itemobra', '7',
        'composicao_status', 'PARCIAL', 'composicao', '[]'::jsonb
      )),
      gen_random_uuid()
    );
  EXCEPTION WHEN OTHERS THEN v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'ew_recuperar_composicao_obra_cem permitiu vínculo ITEMOBRA duplicado na mesma obra!';
  END IF;

  -- 3.6 Isolamento multiempresa e permissão negada
  PERFORM set_config('request.jwt.claim.sub', v_adm_b::text, true);
  BEGIN
    PERFORM public.ew_consultar_composicao_esquadria(v_emp_a, v_esq1);
  EXCEPTION WHEN OTHERS THEN v_denied := true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Empresa B não pode consultar composição da Empresa A!'; END IF;

  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_sem_perm::text, true);
  BEGIN
    PERFORM public.ew_consultar_estoque_composicao_esquadria(v_emp_a, v_esq1, 'AFOGADOS');
  EXCEPTION WHEN OTHERS THEN v_denied := true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Usuário sem permissão não pode consultar estoque na liberação!'; END IF;

  RAISE NOTICE 'OK: migração SQL Issue #280 validada (parcial vs integral, sem falso zero, bloqueio de sobrescrita/ITEMOBRA duplicado e isolamento).';
END $$;

-- 4. Valida rollback integral sem perda de obras/esquadrias/estoque pré-existentes
\i database/proposals/20261230_composicao_esquadria_cem_v463017_rollback.sql

DO $$
BEGIN
  IF to_regclass('public.ew_esquadrias_composicao_itens') IS NOT NULL
     OR to_regclass('public.ew_esquadrias_variantes') IS NOT NULL THEN
    RAISE EXCEPTION 'Rollback não removeu as tabelas novas.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='esquadrias'
       AND column_name IN ('cem_itemobra','composicao_status','variante_interna_id','composicao_atualizada_em')
  ) THEN
    RAISE EXCEPTION 'Rollback não removeu colunas adicionadas em esquadrias.';
  END IF;
  IF (SELECT count(*) FROM public.esquadrias) <> 6 OR (SELECT count(*) FROM public.ew_estoque_obras_movimentos) <> 2 THEN
    RAISE EXCEPTION 'Rollback alterou registros pré-existentes indevidamente.';
  END IF;
  RAISE NOTICE 'OK: rollback Issue #280 validado com preservação integral dos dados existentes.';
END $$;
