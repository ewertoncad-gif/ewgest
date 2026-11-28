-- Reforça vínculos financeiros históricos sem alterar registros ou permissões.
SET LOCAL lock_timeout = '3s';
CREATE UNIQUE INDEX ew_audit_esquadrias_empresa_id_uq ON public.esquadrias(empresa_id,id);
CREATE INDEX ew_audit_aprop_obra_empresa_idx ON ew_financeiro_interna.apropriacoes_obra(empresa_id,obra_id);
CREATE INDEX ew_audit_aprop_titulo_empresa_idx ON ew_financeiro_interna.apropriacoes_obra(empresa_id,titulo_id);
CREATE INDEX ew_audit_manut_titulo_empresa_idx ON ew_financeiro_interna.manutencao_conciliacoes(empresa_id,titulo_id);
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ADD CONSTRAINT ew_fk_aprop_obra_empresa FOREIGN KEY (empresa_id,obra_id) REFERENCES public.obras(empresa_id,id);
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ADD CONSTRAINT ew_fk_aprop_titulo_empresa FOREIGN KEY (empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT ew_fk_manut_titulo_empresa FOREIGN KEY (empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id);
ALTER TABLE ew_financeiro_interna.previsoes_conclusao_obra ADD CONSTRAINT ew_fk_previsao_obra_empresa FOREIGN KEY (empresa_id,obra_id) REFERENCES public.obras(empresa_id,id);
ALTER TABLE public.ew_obra_faturamentos_itens ADD CONSTRAINT ew_fk_fatura_esq_empresa FOREIGN KEY (empresa_id,esquadria_id) REFERENCES public.esquadrias(empresa_id,id);
