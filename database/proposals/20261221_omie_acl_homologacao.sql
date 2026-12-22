-- EWGEST — Complemento de ACL das propostas OMIE v46.30.02.
-- Escopo: apenas as 8 tabelas OMIE recém-criadas; nenhuma tabela operacional.
-- No projeto de homologação, os grants padrão de postgres incluem TRUNCATE,
-- REFERENCES, TRIGGER, MAINTAIN para service_role. Normaliza ACL explicitamente.
-- Aplicar após equivalências e API bidirecional, antes de habilitar a integração.
-- Recuperação inicial: os rollbacks versionados das duas propostas removem as
-- tabelas recém-criadas. Não executar esses rollbacks após ingestão de dados sem backup.
BEGIN;
REVOKE ALL ON TABLE
 public.ew_omie_config_empresa,
 public.ew_omie_equivalencias,
 public.ew_omie_exportacoes_log,
 public.ew_omie_conexoes,
 public.ew_omie_vinculos,
 public.ew_omie_pedidos_compra_importados,
 public.ew_omie_ordens_servico_envios,
 public.ew_omie_sync_historico
FROM service_role;
GRANT SELECT, INSERT, UPDATE ON TABLE
 public.ew_omie_conexoes,
 public.ew_omie_vinculos,
 public.ew_omie_pedidos_compra_importados,
 public.ew_omie_ordens_servico_envios,
 public.ew_omie_sync_historico
TO service_role;
COMMIT;
