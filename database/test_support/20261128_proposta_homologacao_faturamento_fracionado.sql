-- PROPOSTA de homologação, tarefa #189. Não é migração automática.
-- Executar somente após autorização, backup e validação em ambiente isolado.
-- O chamador controla a transação. Sem preenchimento fictício de metadados.
LOCK TABLE public.ew_obra_faturamentos,public.ew_obra_faturamentos_itens IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF EXISTS (SELECT 1 FROM public.ew_obra_faturamentos) OR EXISTS (SELECT 1 FROM public.ew_obra_faturamentos_itens) THEN
  RAISE EXCEPTION 'Há faturamentos existentes; reconciliar histórico antes da migração.';
 END IF;
 IF (SELECT format_type(a.atttypid,a.atttypmod) FROM pg_attribute a WHERE a.attrelid='public.ew_obra_faturamentos_itens'::regclass AND a.attname='quantidade' AND NOT a.attisdropped) IS DISTINCT FROM 'integer' THEN
  RAISE EXCEPTION 'Esquema de origem diferente do inventariado.';
 END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.ew_obra_faturamentos'::regclass)
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.ew_obra_faturamentos_itens'::regclass) THEN
  RAISE EXCEPTION 'RLS obrigatório antes da migração.';
 END IF;
END;$guard$;
ALTER TABLE public.ew_obra_faturamentos
 ADD COLUMN data_faturamento date NOT NULL,
 ADD COLUMN numero_documento text NOT NULL DEFAULT '',
 ADD COLUMN observacoes text NOT NULL DEFAULT '',
 ADD COLUMN criado_por uuid NOT NULL,
 ADD COLUMN cancelado_por uuid,
 ADD COLUMN cancelado_em timestamptz,
 ADD COLUMN operacao_id uuid,
 ADD CONSTRAINT ew_fatura_empresa_id_unique UNIQUE(id,empresa_id),
 ADD CONSTRAINT ew_obra_faturamentos_categoria_check CHECK(categoria IN ('fabricacao','instalacao')),
 ADD CONSTRAINT ew_obra_faturamentos_status_check CHECK(status IN ('emitido','cancelado'));
ALTER TABLE public.ew_obra_faturamentos_itens ALTER COLUMN quantidade TYPE numeric(14,6) USING quantidade::numeric(14,6);
CREATE UNIQUE INDEX ew_audit_esquadrias_empresa_id_uq ON public.esquadrias(empresa_id,id);
ALTER TABLE public.ew_obra_faturamentos_itens
 ADD CONSTRAINT ew_fatura_itens_empresa_fk FOREIGN KEY(faturamento_id,empresa_id) REFERENCES public.ew_obra_faturamentos(id,empresa_id),
 ADD CONSTRAINT ew_fk_fatura_esq_empresa FOREIGN KEY(empresa_id,esquadria_id) REFERENCES public.esquadrias(empresa_id,id);
CREATE UNIQUE INDEX ew_fatura_documento_categoria_unico ON public.ew_obra_faturamentos(empresa_id,obra_id,categoria,upper(btrim(numero_documento))) WHERE status='emitido';
CREATE UNIQUE INDEX ew_fatura_operacao_unica ON public.ew_obra_faturamentos(empresa_id,operacao_id) WHERE operacao_id IS NOT NULL;
CREATE INDEX ew_faturas_por_obra_idx ON public.ew_obra_faturamentos(empresa_id,obra_id,categoria,status);
CREATE INDEX ew_audit_fatura_esq_empresa_idx ON public.ew_obra_faturamentos_itens(empresa_id,esquadria_id);
-- Nenhuma mudança de grants ou políticas neste bloco; a camada de autorização
-- e as RPCs reais são gates independentes antes de liberar o módulo.
