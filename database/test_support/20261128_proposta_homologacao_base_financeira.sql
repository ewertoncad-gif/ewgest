-- PROPOSTA: somente homologação após revisão, backup e testes. Sem RPC pública.
-- Executar em transação controlada pelo responsável; não cria dados históricos.
CREATE SCHEMA ew_financeiro_interna;
REVOKE ALL ON SCHEMA ew_financeiro_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ew_financeiro_interna.titulos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 operacao_id uuid NOT NULL, dados_operacao jsonb NOT NULL,
 tipo text NOT NULL CHECK(tipo IN ('PAGAR','RECEBER')),
 origem_tipo text NOT NULL CHECK(origem_tipo IN ('MANUAL','FATURAMENTO_OBRA','DESPESA_OBRA','NOTA_ESTOQUE')),
 origem_id uuid,
 descricao text NOT NULL CHECK(length(btrim(descricao)) BETWEEN 3 AND 200),
 contraparte text NOT NULL CHECK(length(btrim(contraparte)) BETWEEN 1 AND 200),
 numero_documento text NOT NULL CHECK(length(numero_documento)<=120),
 categoria text NOT NULL CHECK(length(btrim(categoria)) BETWEEN 1 AND 80),
 centro_custo text NOT NULL CHECK(length(btrim(centro_custo)) BETWEEN 1 AND 180),
 galpao_id uuid,
 competencia date NOT NULL, vencimento date NOT NULL,
 valor_centavos bigint NOT NULL CHECK(valor_centavos BETWEEN 1 AND 100000000000000),
 criado_por uuid NOT NULL, criado_em timestamptz NOT NULL DEFAULT now(),
 cancelado_em timestamptz, cancelado_por uuid, cancelamento_motivo text, cancelamento_operacao_id uuid,
 UNIQUE(empresa_id,id), UNIQUE(empresa_id,operacao_id), UNIQUE(empresa_id,cancelamento_operacao_id),
 CHECK((origem_tipo='MANUAL')=(origem_id IS NULL)),
 CHECK((cancelado_em IS NULL AND cancelado_por IS NULL AND cancelamento_motivo IS NULL AND cancelamento_operacao_id IS NULL) OR
 (cancelado_em IS NOT NULL AND cancelado_por IS NOT NULL AND cancelamento_motivo IS NOT NULL AND length(btrim(cancelamento_motivo)) BETWEEN 5 AND 400 AND cancelamento_operacao_id IS NOT NULL))
);
CREATE UNIQUE INDEX ew_fin_titulo_origem_ativa ON ew_financeiro_interna.titulos(empresa_id,origem_tipo,origem_id) WHERE origem_id IS NOT NULL AND cancelado_em IS NULL;
CREATE INDEX ew_fin_titulos_vencimento ON ew_financeiro_interna.titulos(empresa_id,vencimento,id);
CREATE TABLE ew_financeiro_interna.baixas(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), empresa_id uuid NOT NULL, titulo_id uuid NOT NULL,
 operacao_id uuid NOT NULL, valor_centavos bigint NOT NULL CHECK(valor_centavos BETWEEN 1 AND 100000000000000),
 data_baixa date NOT NULL, meio text NOT NULL CHECK(length(meio)<=80), observacoes text NOT NULL CHECK(length(observacoes)<=400),
 criado_por uuid NOT NULL, criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz, estornado_por uuid, estorno_motivo text, estorno_operacao_id uuid,
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),
 UNIQUE(empresa_id,operacao_id), UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_motivo IS NULL AND estorno_operacao_id IS NULL) OR
 (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_motivo IS NOT NULL AND length(btrim(estorno_motivo)) BETWEEN 5 AND 400 AND estorno_operacao_id IS NOT NULL))
);
CREATE INDEX ew_fin_baixas_titulo ON ew_financeiro_interna.baixas(empresa_id,titulo_id,estornado_em);
CREATE INDEX ew_fin_baixas_data ON ew_financeiro_interna.baixas(empresa_id,data_baixa);
ALTER TABLE ew_financeiro_interna.titulos ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.baixas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ew_financeiro_interna FROM PUBLIC,anon,authenticated,service_role;
