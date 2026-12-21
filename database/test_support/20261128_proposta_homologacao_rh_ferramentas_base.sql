-- PROPOSTA DE HOMOLOGAÇÃO. Estruturas do catálogo real, sem dados.
-- Depende do esquema privado do PR #192; executar somente em fixture descartável.
-- Não aplicar em Supabase. Trigger e RPCs serão compatibilizados separadamente.
CREATE TABLE ew_financeiro_interna.ferramentas (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 codigo text NOT NULL,
 nome text NOT NULL,
 tipo text NOT NULL,
 local_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.ferramentas_custodia (
 empresa_id uuid NOT NULL,
 entrega_id uuid NOT NULL,
 item_id uuid NOT NULL,
 devolucao_id uuid,
 cancelada boolean NOT NULL DEFAULT false
);
CREATE TABLE ew_financeiro_interna.ferramentas_devolucoes (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 entrega_id uuid NOT NULL,
 numero bigint NOT NULL,
 itens jsonb NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estorno_id uuid
);
CREATE TABLE ew_financeiro_interna.ferramentas_entregas (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 numero bigint NOT NULL,
 funcionario_id uuid NOT NULL,
 funcionario_nome text NOT NULL,
 matricula text NOT NULL,
 itens jsonb NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estorno_id uuid
);
CREATE TABLE ew_financeiro_interna.ferramentas_estornos (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 tipo text NOT NULL,
 romaneio_id uuid NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.ferramentas_ocorrencias (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 item_id uuid NOT NULL,
 sequencia bigint NOT NULL,
 estado text NOT NULL,
 motivo text NOT NULL,
 custo_centavos bigint NOT NULL,
 entrega_id uuid,
 local_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 devolucao_id uuid
);
CREATE TABLE ew_financeiro_interna.folhas_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 galpao_id uuid NOT NULL,
 competencia date NOT NULL,
 salarios bigint NOT NULL,
 encargos bigint NOT NULL,
 beneficios bigint NOT NULL,
 referencia text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_id uuid,
 estorno_motivo text
);
CREATE TABLE ew_financeiro_interna.funcionarios_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 matricula text NOT NULL,
 nome text NOT NULL,
 funcao text NOT NULL,
 galpao_id uuid NOT NULL,
 admissao date NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.horas_industriais (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 galpao_id uuid NOT NULL,
 data_trabalho date NOT NULL,
 minutos bigint NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_operacao_id uuid,
 estorno_motivo text
);
CREATE TABLE ew_financeiro_interna.maleta_itens (
 empresa_id uuid NOT NULL,
 maleta_id uuid NOT NULL,
 item_id uuid NOT NULL
);
CREATE TABLE ew_financeiro_interna.movimentacoes_industriais (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 tipo text NOT NULL,
 entidade_id uuid NOT NULL,
 evento text NOT NULL,
 data_evento date NOT NULL,
 origem_id uuid NOT NULL,
 destino_id uuid,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_empresa_id_codigo_key UNIQUE (empresa_id, codigo);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas ADD CONSTRAINT ferramentas_tipo_check CHECK ((tipo = ANY (ARRAY['MAQUINA'::text, 'FERRAMENTA'::text, 'BATERIA'::text, 'CARREGADOR'::text, 'MALETA'::text, 'ACESSORIO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_pkey PRIMARY KEY (empresa_id, entrega_id, item_id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_numero_key UNIQUE (empresa_id, numero);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_empresa_id_numero_key UNIQUE (empresa_id, numero);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_empresa_id_tipo_romaneio_id_key UNIQUE (empresa_id, tipo, romaneio_id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 300)));
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ADD CONSTRAINT ferramentas_estornos_tipo_check CHECK ((tipo = ANY (ARRAY['ENTREGA'::text, 'DEVOLUCAO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_custo_centavos_check CHECK (((custo_centavos >= 0) AND (custo_centavos <= '100000000000'::bigint)));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_estado_check CHECK ((estado = ANY (ARRAY['DISPONIVEL'::text, 'AVARIA'::text, 'MANUTENCAO_PREVENTIVA'::text, 'MANUTENCAO_CORRETIVA'::text, 'EXTRAVIO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 300)));
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_beneficios_check CHECK ((beneficios >= 0));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_competencia_check CHECK ((EXTRACT(day FROM competencia) = (1)::numeric));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_encargos_check CHECK ((encargos >= 0));
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.folhas_industriais ADD CONSTRAINT folhas_industriais_salarios_check CHECK ((salarios >= 0));
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD CONSTRAINT funcionarios_industriais_empresa_id_matricula_key UNIQUE (empresa_id, matricula);
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ADD CONSTRAINT funcionarios_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_minutos_check CHECK (((minutos >= 0) AND (minutos <= 10000000)));
ALTER TABLE ew_financeiro_interna.horas_industriais ADD CONSTRAINT horas_industriais_pkey PRIMARY KEY (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_check CHECK ((maleta_id <> item_id));
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_item_id_key UNIQUE (empresa_id, item_id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_pkey PRIMARY KEY (empresa_id, maleta_id, item_id);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_check CHECK ((((evento = 'TRANSFERENCIA'::text) AND (destino_id IS NOT NULL) AND (destino_id <> origem_id)) OR ((evento = 'DESLIGAMENTO'::text) AND (tipo = 'FUNCIONARIO'::text) AND (destino_id IS NULL))));
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_empresa_id_tipo_entidade_id_data__key UNIQUE (empresa_id, tipo, entidade_id, data_evento);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_evento_check CHECK ((evento = ANY (ARRAY['TRANSFERENCIA'::text, 'DESLIGAMENTO'::text])));
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_pkey PRIMARY KEY (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ADD CONSTRAINT movimentacoes_industriais_tipo_check CHECK ((tipo = ANY (ARRAY['FUNCIONARIO'::text, 'ATIVO'::text])));
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_devolucao_id_fkey FOREIGN KEY (empresa_id, devolucao_id) REFERENCES ew_financeiro_interna.ferramentas_devolucoes(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD CONSTRAINT ferramentas_custodia_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD CONSTRAINT ferramentas_devolucoes_empresa_id_estorno_id_fkey FOREIGN KEY (empresa_id, estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD CONSTRAINT ferramentas_entregas_empresa_id_estorno_id_fkey FOREIGN KEY (empresa_id, estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_devolucao_id_fkey FOREIGN KEY (empresa_id, devolucao_id) REFERENCES ew_financeiro_interna.ferramentas_devolucoes(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_entrega_id_fkey FOREIGN KEY (empresa_id, entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD CONSTRAINT ferramentas_ocorrencias_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_item_id_fkey FOREIGN KEY (empresa_id, item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
ALTER TABLE ew_financeiro_interna.maleta_itens ADD CONSTRAINT maleta_itens_empresa_id_maleta_id_fkey FOREIGN KEY (empresa_id, maleta_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id, id);
CREATE INDEX ew_audit_custodia_devolucao_idx ON ew_financeiro_interna.ferramentas_custodia USING btree (empresa_id, devolucao_id);
CREATE UNIQUE INDEX ferramenta_custodia_ativa ON ew_financeiro_interna.ferramentas_custodia USING btree (empresa_id, item_id) WHERE ((devolucao_id IS NULL) AND (NOT cancelada));
CREATE INDEX ew_audit_devolucao_entrega_idx ON ew_financeiro_interna.ferramentas_devolucoes USING btree (empresa_id, entrega_id);
CREATE INDEX ew_audit_ocorrencia_devolucao_idx ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, devolucao_id);
CREATE INDEX ew_audit_ocorrencia_entrega_idx ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, entrega_id);
CREATE INDEX ferramentas_ocorrencias_item ON ew_financeiro_interna.ferramentas_ocorrencias USING btree (empresa_id, item_id, sequencia DESC);
CREATE UNIQUE INDEX ew_folha_ativa ON ew_financeiro_interna.folhas_industriais USING btree (empresa_id, galpao_id, competencia) WHERE (estornado_em IS NULL);
CREATE UNIQUE INDEX ew_folha_estorno ON ew_financeiro_interna.folhas_industriais USING btree (empresa_id, estorno_id) WHERE (estorno_id IS NOT NULL);
CREATE UNIQUE INDEX ew_horas_dia_ativo ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, galpao_id, data_trabalho) WHERE (estornado_em IS NULL);
CREATE UNIQUE INDEX ew_horas_estorno_op ON ew_financeiro_interna.horas_industriais USING btree (empresa_id, estorno_operacao_id) WHERE (estorno_operacao_id IS NOT NULL);
ALTER TABLE ew_financeiro_interna.ferramentas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_custodia FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_devolucoes FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_entregas FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_estornos FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_ocorrencias FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.folhas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.folhas_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.funcionarios_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.funcionarios_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.horas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.horas_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.maleta_itens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.maleta_itens FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.movimentacoes_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.movimentacoes_industriais FROM PUBLIC,anon,authenticated,service_role;
