-- EWGEST — Validação PostgreSQL 17 da proposta 20261221_integracao_omie_api_bidirecional.sql
-- Executa sobre a base de equivalências (PR #238) e valida:
-- idempotência, permissões 01–08, bloqueio de exposição de credenciais_cifradas,
-- isolamento por empresa (42501), trava fiscal CHECK e anti-duplicidade.

\set ON_ERROR_STOP on

\i scripts/test-omie-equivalencias-postgres.sql

-- Aplica a migração da API bidirecional duas vezes para provar idempotência
\i database/proposals/20261221_integracao_omie_api_bidirecional.sql
\i database/proposals/20261221_integracao_omie_api_bidirecional.sql

DO $$
DECLARE
  v_res jsonb;
  v_emp_a uuid := '11111111-1111-1111-1111-111111111111';
  v_obra_a uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_obra_b uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
BEGIN
  -- 1. Novas permissões granulares provisionadas corretamente
  IF (SELECT count(*) FROM public.ew_permissoes_catalogo WHERE chave IN ('omie.sincronizar', 'omie.configurar_credenciais')) <> 2 THEN
    RAISE EXCEPTION 'Esperadas 2 novas flags de API OMIE no catálogo';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel = 1 AND chave IN ('omie.sincronizar', 'omie.configurar_credenciais') AND NOT permitido) THEN
    RAISE EXCEPTION 'Nível 01 deve ter todas as flags de API OMIE habilitadas';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel = 8 AND chave IN ('omie.sincronizar', 'omie.configurar_credenciais') AND permitido) THEN
    RAISE EXCEPTION 'Nível 08 deve iniciar desmarcado';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel = 2 AND chave = 'omie.configurar_credenciais' AND permitido) THEN
    RAISE EXCEPTION 'omie.configurar_credenciais deve ser restrita ao nível 01 por padrão';
  END IF;

  -- 2. Trava rígida CHECK impede desativar bloqueio de faturamento fiscal
  BEGIN
    INSERT INTO public.ew_omie_conexoes(empresa_id, modo_operacao, bloquear_faturamento_fiscal)
    VALUES (v_emp_a, 'homologacao', false);
    RAISE EXCEPTION 'CHECK bloquear_faturamento_fiscal = true deveria impedir inserção com false';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  -- 3. Insere conexão com credencial cifrada simulada e confirma que RPC de leitura JAMAIS a expõe
  INSERT INTO public.ew_omie_conexoes(empresa_id, modo_operacao, auth_tipo, app_key_mascarada, credenciais_cifradas, omie_empresa_nome)
  VALUES (v_emp_a, 'homologacao', 'app_key_secret', '1234••••890', 'v1:SEGREDOCIFRADO_NAO_EXPOR', 'GVG TESTE OMIE');

  INSERT INTO public.ew_omie_vinculos(empresa_id, entidade, ewgest_id, codigo_integracao, omie_id, documento_chave, nome_referencia)
  VALUES (v_emp_a, 'projeto', v_obra_a::text, 'EWGEST-OBRA-A', 8801001, 'OB-2026', 'Residencial Essence');

  -- Anti-duplicidade em ew_omie_vinculos
  BEGIN
    INSERT INTO public.ew_omie_vinculos(empresa_id, entidade, ewgest_id, codigo_integracao, omie_id)
    VALUES (v_emp_a, 'projeto', v_obra_a::text, 'EWGEST-OBRA-A', 8801002);
    RAISE EXCEPTION 'Duplicidade em ew_omie_vinculos deveria falhar';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- Anti-duplicidade em pedidos de compra importados
  INSERT INTO public.ew_omie_pedidos_compra_importados(empresa_id, obra_id, omie_n_cod_ped, numero_pedido, fornecedor_nome, valor_total_centavos, importado_por)
  VALUES (v_emp_a, v_obra_a, 9100501, 'PC-41', 'PerfilSul', 120500, '10000000-0000-0000-0000-000000000001');
  BEGIN
    INSERT INTO public.ew_omie_pedidos_compra_importados(empresa_id, obra_id, omie_n_cod_ped, numero_pedido, fornecedor_nome, valor_total_centavos, importado_por)
    VALUES (v_emp_a, v_obra_a, 9100501, 'PC-41', 'PerfilSul', 120500, '10000000-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'Pedido de compra duplicado deveria ser bloqueado por UNIQUE(empresa_id, omie_n_cod_ped)';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- Trava fiscal em OS
  INSERT INTO public.ew_omie_ordens_servico_envios(empresa_id, obra_id, c_cod_int_os, omie_n_cod_os, omie_c_num_os, valor_total_centavos, enviado_por)
  VALUES (v_emp_a, v_obra_a, 'EWGEST-OS-A-01', 9903001, 'OS-3001', 350000, '10000000-0000-0000-0000-000000000001');

  -- 4. Consulta via RPC autorizada na Empresa A (ADM nível 01): confirma dados e ausência total de credenciais_cifradas
  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000001', true);

  v_res := public.ew_omie_api_status_consultar(v_emp_a, v_obra_a);
  IF v_res::text LIKE '%SEGREDOCIFRADO_NAO_EXPOR%' OR (v_res->'conexao') ? 'credenciais_cifradas' THEN
    RAISE EXCEPTION 'Vazamento: credenciais_cifradas jamais podem aparecer na RPC de leitura';
  END IF;
  IF (v_res->'conexao'->>'configurada')::boolean <> true OR v_res->'conexao'->>'app_key_mascarada' <> '1234••••890' THEN
    RAISE EXCEPTION 'Status de conexão não retornado corretamente';
  END IF;
  IF jsonb_array_length(v_res->'pedidos_compra') <> 1 OR jsonb_array_length(v_res->'ordens_servico') <> 1 THEN
    RAISE EXCEPTION 'Pedidos de compra ou OS da obra não retornados pela RPC';
  END IF;

  -- 5. Isolamento entre empresas e permissão negada (nível 08)
  BEGIN
    PERFORM public.ew_omie_api_status_consultar(v_emp_a, v_obra_b);
    RAISE EXCEPTION 'Obra de outra empresa deveria falhar com 42501';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000008', true);
  BEGIN
    PERFORM public.ew_omie_api_status_consultar(v_emp_a, v_obra_a);
    RAISE EXCEPTION 'Usuário sem omie.consultar deveria falhar com 42501';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  -- 6. Validação dos novos CHECKs (produto, pedido_venda, em_processamento) e lock distribuído atômico
  v_res := public.ew_omie_adquirir_lock_distribuido(v_emp_a, 'pedido_venda', 'EWPV-TESTE-01', v_obra_a::text, '00000000-0000-0000-0000-000000000001', 45, false);
  IF (v_res->>'adquirido')::boolean <> true OR v_res->>'status_atual' <> 'em_processamento' THEN
    RAISE EXCEPTION 'Primeira aquisição do lock atômico deveria ter sucesso: %', v_res;
  END IF;

  -- Segunda aquisição concorrente dentro do TTL deve ser bloqueada atomicamente
  v_res := public.ew_omie_adquirir_lock_distribuido(v_emp_a, 'pedido_venda', 'EWPV-TESTE-01', v_obra_a::text, '00000000-0000-0000-0000-000000000001', 45, false);
  IF (v_res->>'adquirido')::boolean <> false OR v_res->>'status_atual' <> 'em_processamento' THEN
    RAISE EXCEPTION 'Segunda aquisição concorrente deveria ser bloqueada atomicamente: %', v_res;
  END IF;

  -- Após conclusão (sincronizado com omie_id), novo envio sem permitir_atualizacao preserva sem sobrescrever
  UPDATE public.ew_omie_vinculos
  SET omie_id = 7701001, status = 'sincronizado'
  WHERE empresa_id = v_emp_a AND entidade = 'pedido_venda' AND codigo_integracao = 'EWPV-TESTE-01';

  v_res := public.ew_omie_adquirir_lock_distribuido(v_emp_a, 'pedido_venda', 'EWPV-TESTE-01', v_obra_a::text, '00000000-0000-0000-0000-000000000001', 45, false);
  IF (v_res->>'adquirido')::boolean <> false OR (v_res->>'existente_omie_id')::bigint <> 7701001 THEN
    RAISE EXCEPTION 'Reenvio sem permitir_atualizacao deve preservar omie_id existente sem sobrescrever: %', v_res;
  END IF;

  -- Entidade produto também aceita pelo CHECK e lock atômico
  v_res := public.ew_omie_adquirir_lock_distribuido(v_emp_a, 'produto', 'EWPROD-TESTE-01', 'EA2', '00000000-0000-0000-0000-000000000001', 45, false);
  IF (v_res->>'adquirido')::boolean <> true THEN
    RAISE EXCEPTION 'Lock atômico para entidade produto deveria ser adquirido: %', v_res;
  END IF;

  -- 7. Validação de ausência de defaults fiscais presumidos em ew_omie_config_empresa
  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000001', true);
  v_res := public.ew_omie_salvar_config_empresa(v_emp_a, '{"local_estoque_padrao":"PADRAO"}'::jsonb);
  IF COALESCE(v_res->>'ncm_esquadria_padrao', '') <> '' OR COALESCE(v_res->>'origem_mercadoria_padrao', '') <> '' THEN
    RAISE EXCEPTION 'Defaults fiscais presumidos não devem ser gravados automaticamente: %', v_res;
  END IF;
END $$;

-- 8. Validação REAL como role service_role (não-superuser, exatamente como no Supabase)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN NOSUPERUSER BYPASSRLS;
  END IF;
END $$;

-- Reaplica a migração API após garantir existência de service_role para aplicar o bloco DO de GRANTs
\i database/proposals/20261221_integracao_omie_api_bidirecional.sql

DO $$
DECLARE
  v_emp_a uuid := '11111111-1111-1111-1111-111111111111';
  v_obra_a uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_res jsonb;
  v_cnt integer;
BEGIN
  SET LOCAL ROLE service_role;

  -- SELECT / INSERT / UPDATE nas 5 tabelas OMIE devem funcionar como service_role
  SELECT count(*) INTO v_cnt FROM public.ew_omie_conexoes WHERE empresa_id = v_emp_a;
  IF v_cnt <> 1 THEN
    RAISE EXCEPTION 'service_role deveria conseguir ler ew_omie_conexoes';
  END IF;

  UPDATE public.ew_omie_conexoes
  SET ultimo_teste_mensagem = 'OK via service_role'
  WHERE empresa_id = v_emp_a;

  INSERT INTO public.ew_omie_sync_historico(
    operacao_id, empresa_id, obra_id, acao, direcao, modo_operacao, status, mensagem, executado_por
  ) VALUES (
    '99999999-9999-9999-9999-999999999901', v_emp_a, v_obra_a, 'testar_conexao', 'diagnostico', 'homologacao', 'sucesso', 'Teste service_role', '00000000-0000-0000-0000-000000000001'
  );

  -- EXECUTE na RPC de lock atômico deve funcionar como service_role
  v_res := public.ew_omie_adquirir_lock_distribuido(
    v_emp_a, 'ordem_servico', 'EWOS-SVC-ROLE-01', v_obra_a::text, '00000000-0000-0000-0000-000000000001', 45, false
  );
  IF (v_res->>'adquirido')::boolean <> true THEN
    RAISE EXCEPTION 'service_role deveria conseguir adquirir lock distribuído: %', v_res;
  END IF;

  -- Privilégio mínimo: DELETE deve ser NEGADO para service_role
  BEGIN
    DELETE FROM public.ew_omie_vinculos WHERE empresa_id = v_emp_a;
    RAISE EXCEPTION 'service_role NÃO deve ter permissão DELETE em ew_omie_vinculos';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  RESET ROLE;
END $$;

-- 9. Validação do Rollback completo (assinatura 7 parâmetros) + preservação de dados preexistentes + reaplicação
\i database/rollback/20261221_rollback_integracao_omie_api_bidirecional.sql

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'ew_omie_adquirir_lock_distribuido') THEN
    RAISE EXCEPTION 'Rollback API falhou: ew_omie_adquirir_lock_distribuido ainda existe';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'ew_omie_vinculos') THEN
    RAISE EXCEPTION 'Rollback API falhou: ew_omie_vinculos ainda existe';
  END IF;
  -- Dados preexistentes e tabelas de equivalências devem estar intactos
  IF (SELECT count(*) FROM public.empresas) < 2 OR (SELECT count(*) FROM public.obras) < 2 THEN
    RAISE EXCEPTION 'Rollback API apagou dados preexistentes de empresas/obras!';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'ew_omie_config_empresa') THEN
    RAISE EXCEPTION 'Rollback API não deve remover tabelas de equivalências';
  END IF;
END $$;

\i database/rollback/20261221_rollback_integracao_omie_equivalencias.sql

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'ew_omie_config_empresa') THEN
    RAISE EXCEPTION 'Rollback equivalências falhou: ew_omie_config_empresa ainda existe';
  END IF;
  IF (SELECT count(*) FROM public.empresas) < 2 OR (SELECT count(*) FROM public.obras) < 2 THEN
    RAISE EXCEPTION 'Rollback equivalências apagou dados preexistentes de empresas/obras!';
  END IF;
END $$;

-- Reaplicação limpa após rollback completo
\i database/proposals/20261221_integracao_omie_equivalencias.sql
\i database/proposals/20261221_integracao_omie_api_bidirecional.sql

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'ew_omie_adquirir_lock_distribuido') THEN
    RAISE EXCEPTION 'Reaplicação após rollback falhou: ew_omie_adquirir_lock_distribuido ausente';
  END IF;
END $$;

\echo 'OK: test-omie-api-postgres validado com sucesso (incluindo service_role, rollback 7 params e reaplicação limpa).'
