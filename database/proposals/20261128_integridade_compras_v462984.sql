-- Integridade referencial por empresa: preserva chaves e dados existentes.
SET LOCAL lock_timeout = '3s';
CREATE UNIQUE INDEX ew_compras_solicitacoes_empresa_id_id_audit_uq ON public.ew_compras_solicitacoes(empresa_id,id);
CREATE UNIQUE INDEX ew_compras_cotacoes_empresa_id_id_audit_uq ON public.ew_compras_cotacoes(empresa_id,id);
CREATE UNIQUE INDEX ew_compras_pedidos_empresa_id_id_audit_uq ON public.ew_compras_pedidos(empresa_id,id);
CREATE UNIQUE INDEX ew_compras_locais_empresa_empresa_id_id_audit_uq ON public.ew_compras_locais_empresa(empresa_id,id);
CREATE UNIQUE INDEX ew_fornecedores_empresa_id_id_audit_uq ON public.ew_fornecedores(empresa_id,id);
ALTER TABLE public.ew_compras_solicitacoes ADD CONSTRAINT ew_fk_solic_obra_empresa FOREIGN KEY (empresa_id,obra_id) REFERENCES public.obras(empresa_id,id);
ALTER TABLE public.ew_compras_solicitacoes ADD CONSTRAINT ew_fk_solic_local_empresa FOREIGN KEY (empresa_id,local_empresa_id) REFERENCES public.ew_compras_locais_empresa(empresa_id,id);
ALTER TABLE public.ew_compras_solicitacoes ADD CONSTRAINT ew_fk_solic_grupo_empresa FOREIGN KEY (empresa_id,agrupada_em) REFERENCES public.ew_compras_solicitacoes(empresa_id,id);
ALTER TABLE public.ew_compras_cotacoes ADD CONSTRAINT ew_fk_cot_solic_empresa FOREIGN KEY (empresa_id,solicitacao_id) REFERENCES public.ew_compras_solicitacoes(empresa_id,id);
ALTER TABLE public.ew_compras_cotacoes ADD CONSTRAINT ew_fk_cot_forn_empresa FOREIGN KEY (empresa_id,fornecedor_id) REFERENCES public.ew_fornecedores(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD CONSTRAINT ew_fk_ped_solic_empresa FOREIGN KEY (empresa_id,solicitacao_id) REFERENCES public.ew_compras_solicitacoes(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD CONSTRAINT ew_fk_ped_cot_empresa FOREIGN KEY (empresa_id,cotacao_id) REFERENCES public.ew_compras_cotacoes(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD CONSTRAINT ew_fk_ped_forn_empresa FOREIGN KEY (empresa_id,fornecedor_id) REFERENCES public.ew_fornecedores(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD CONSTRAINT ew_fk_ped_obra_empresa FOREIGN KEY (empresa_id,obra_id) REFERENCES public.obras(empresa_id,id);
ALTER TABLE public.ew_compras_pedidos ADD CONSTRAINT ew_fk_ped_local_empresa FOREIGN KEY (empresa_id,local_empresa_id) REFERENCES public.ew_compras_locais_empresa(empresa_id,id);
ALTER TABLE public.ew_compras_recebimentos ADD CONSTRAINT ew_fk_receb_ped_empresa FOREIGN KEY (empresa_id,pedido_id) REFERENCES public.ew_compras_pedidos(empresa_id,id);
