-- EWGEST — Proposta SQL versionada (NÃO aplicada em produção).
-- Correção da inconsistência de faturamento em obras arquivadas e reimportadas:
--   1. FK composta (empresa_id, obra_id) em ew_obra_faturamentos (NOT VALID p/ não quebrar legado antes de saneamento)
--   2. Trigger bloqueando novo faturamento em obra arquivada (arquivada_em IS NOT NULL) ou de outra empresa
--   3. Reforço de ew_inspecionar_reversao_obra (cobre cancelado_em IS NULL + títulos/apropriações/reconhecimentos ativos)
--   4. Atualização da view ew_financeiro_interna.documentos_origem (condicional) marcando obra arquivada como não válida p/ novos títulos e identificando [Arquivada] sem apagar histórico
--   5. RPC de auditoria ew_auditoria_faturamento_obras_arquivadas(p_empresa_id) isolada por empresa e UUID único da obra
-- Preserva 100% dos históricos legítimos (nenhum DELETE ou sobrescrita de registros antigos).

BEGIN;

-- 1. Constraint composta (empresa_id, obra_id) garantindo que faturamento só se associe à obra da mesma empresa
DO $$
BEGIN
  IF to_regclass('public.obras') IS NOT NULL
     AND to_regclass('public.ew_obra_faturamentos') IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM pg_constraint
       WHERE conname = 'ew_fk_faturamento_obra_empresa'
         AND conrelid = 'public.ew_obra_faturamentos'::regclass
     ) THEN
    -- Garante índice/constraint única em obras(empresa_id, id) se ainda não existir
    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid = 'public.obras'::regclass
        AND contype IN ('p', 'u')
        AND conkey = (
          SELECT array_agg(attnum ORDER BY ord)
          FROM unnest(ARRAY['empresa_id', 'id']) WITH ORDINALITY AS t(col, ord)
          JOIN pg_attribute a ON a.attrelid = 'public.obras'::regclass AND a.attname = t.col AND NOT a.attisdropped
        )
    ) THEN
      ALTER TABLE public.obras ADD CONSTRAINT ew_obras_empresa_id_id_key UNIQUE (empresa_id, id);
    END IF;

    ALTER TABLE public.ew_obra_faturamentos
      ADD CONSTRAINT ew_fk_faturamento_obra_empresa
      FOREIGN KEY (empresa_id, obra_id)
      REFERENCES public.obras(empresa_id, id)
      NOT VALID;
  END IF;
END $$;

-- 2. Trigger impedindo:
--    (a) registrar novo faturamento em obra arquivada ou de outra empresa;
--    (b) alterar empresa_id ou obra_id de faturamento já gravado (vínculo por UUID imutável);
--    (c) reativar faturamento (status <> 'cancelado' ou cancelado_em IS NULL) em obra já arquivada.
--    Permite UPDATE de cancelamento/saneamento (status = 'cancelado' AND cancelado_em IS NOT NULL) em obra arquivada.
CREATE OR REPLACE FUNCTION public.ew_faturamento_bloquear_obra_arquivada()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
  v_arquivada timestamptz;
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.obra_id IS DISTINCT FROM OLD.obra_id OR NEW.empresa_id IS DISTINCT FROM OLD.empresa_id) THEN
    RAISE EXCEPTION 'FATURAMENTO_VINCULO_IMUTAVEL: não é permitido alterar obra_id ou empresa_id de um faturamento registrado.' USING ERRCODE = 'P0001';
  END IF;

  SELECT o.arquivada_em INTO v_arquivada
  FROM public.obras o
  WHERE o.id = NEW.obra_id AND o.empresa_id = NEW.empresa_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'INTEGRIDADE_OBRA_EMPRESA: obra não encontrada na empresa informada.' USING ERRCODE = '23503';
  END IF;

  IF v_arquivada IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      RAISE EXCEPTION 'OBRA_ARQUIVADA_FATURAMENTO_BLOQUEADO: não é permitido registrar faturamento em obra já arquivada.' USING ERRCODE = 'P0001';
    END IF;
    -- Em UPDATE sobre obra já arquivada, permite apenas cancelamento/saneamento explícito
    IF NEW.status <> 'cancelado' OR NEW.cancelado_em IS NULL THEN
      RAISE EXCEPTION 'OBRA_ARQUIVADA_FATURAMENTO_BLOQUEADO: não é permitido reativar ou manter ativo faturamento de obra já arquivada.' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$fn$;

REVOKE ALL ON FUNCTION public.ew_faturamento_bloquear_obra_arquivada() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('public.ew_obra_faturamentos') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS ew_faturamento_bloquear_obra_arquivada ON public.ew_obra_faturamentos;
    CREATE TRIGGER ew_faturamento_bloquear_obra_arquivada
      BEFORE INSERT OR UPDATE OF empresa_id, obra_id, status, cancelado_em ON public.ew_obra_faturamentos
      FOR EACH ROW
      EXECUTE FUNCTION public.ew_faturamento_bloquear_obra_arquivada();
  END IF;
END $$;

-- 2b. Trigger em ew_obra_faturamentos_itens garantindo que a esquadria pertence exatamente à mesma
--     (empresa_id, obra_id) do cabeçalho do faturamento (impede cruzar item da obra arquivada com a obra reimportada).
CREATE OR REPLACE FUNCTION public.ew_faturamento_item_validar_obra()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
  v_fat_obra uuid;
BEGIN
  SELECT f.obra_id INTO v_fat_obra
  FROM public.ew_obra_faturamentos f
  WHERE f.id = NEW.faturamento_id AND f.empresa_id = NEW.empresa_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'INTEGRIDADE_FATURAMENTO_ITEM: cabeçalho de faturamento não encontrado na empresa informada.' USING ERRCODE = '23503';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.esquadrias e
    WHERE e.id = NEW.esquadria_id
      AND e.empresa_id = NEW.empresa_id
      AND e.obra_id = v_fat_obra
  ) THEN
    RAISE EXCEPTION 'INTEGRIDADE_FATURAMENTO_ESQUADRIA: a esquadria não pertence à mesma obra (UUID) e empresa do faturamento.' USING ERRCODE = '23503';
  END IF;

  RETURN NEW;
END;
$fn$;

REVOKE ALL ON FUNCTION public.ew_faturamento_item_validar_obra() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('public.ew_obra_faturamentos_itens') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS ew_faturamento_item_validar_obra ON public.ew_obra_faturamentos_itens;
    CREATE TRIGGER ew_faturamento_item_validar_obra
      BEFORE INSERT OR UPDATE OF empresa_id, faturamento_id, esquadria_id ON public.ew_obra_faturamentos_itens
      FOR EACH ROW
      EXECUTE FUNCTION public.ew_faturamento_item_validar_obra();
  END IF;
END $$;

-- 3. Reforço de ew_inspecionar_reversao_obra (preserva integralmente regras v46.29.79 e fecha brechas de faturamento/títulos)
CREATE OR REPLACE FUNCTION public.ew_inspecionar_reversao_obra(p_obra_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare v_obra public.obras%rowtype;v_uid uuid:=auth.uid();
 v_n_esq int;v_lib int;v_lib_cancel int;v_lotes int;v_planos int;
 v_rom int;v_rom_cancel int;v_saida int;v_saida_cancel int;
 v_mov int;v_mov_abertos int;v_fabr int;v_liberadas int;v_refs int;
 v_saldos int;v_insumos_saldos int;v_conciliadas int:=0;v_conciliadas_nf int:=0;v_motivos text[]:=array[]::text[];
 v_titulos_ativos int:=0;v_aprop_ativas int:=0;v_reconc_ativas int:=0;
begin
 perform public.ew_exigir_sessao_atual();
 select * into v_obra from public.obras where id=p_obra_id;
 if not found then raise exception 'Obra não encontrada ou acesso negado.' using errcode='42501';end if;
 if v_uid is null or not exists (
  select 1 from public.usuarios_empresas ue
  join public.usuarios_login ul on ul.usuario_id=ue.usuario_id and ul.empresa_id=ue.empresa_id
  where ue.empresa_id=v_obra.empresa_id and ue.usuario_id=v_uid
   and ue.perfil in ('administrador','gerenciador') and ue.perfil=ul.perfil
   and ul.ativo and ul.excluido_em is null
 ) then raise exception 'Obra não encontrada ou acesso negado.' using errcode='42501';end if;
 if not (coalesce(public.ew_pode(v_obra.empresa_id,'obras.estornar'),false) or coalesce(public.ew_pode(v_obra.empresa_id,'estoque.estornar'),false) or coalesce(public.ew_pode(v_obra.empresa_id,'liberacoes.cancelar'),false)) then raise exception 'Obra não encontrada ou acesso negado.' using errcode='42501';end if;
 select count(*),coalesce(sum(e.qtd_liberada),0),coalesce(sum(e.qtd_fabricada),0)
 into v_n_esq,v_liberadas,v_fabr from public.esquadrias e where e.obra_id=p_obra_id;
 select count(*) filter(where l.cancelado_em is null),
 count(*) filter(where l.cancelado_em is not null)
 into v_lib,v_lib_cancel from public.liberacoes_corte l
 join public.esquadrias e on e.id=l.esquadria_id where e.obra_id=p_obra_id;
 select count(*) into v_lotes from public.ew_liberacoes_lotes
 where obra_id=p_obra_id and cancelado_em is null;
 select count(*) into v_planos from public.ew_planos_liberados p
 left join public.liberacoes_corte l on l.id=p.liberacao_id
 where p.obra_id=p_obra_id and (l.id is null or l.cancelado_em is null);
 select count(*) filter(where status<>'cancelado'),
 count(*) filter(where status='cancelado')
 into v_rom,v_rom_cancel from public.romaneios where obra_id=p_obra_id;
 select count(*) filter(where s.cancelado_em is null),
 count(*) filter(where s.cancelado_em is not null)
 into v_saida,v_saida_cancel from public.saidas_producao s
 join public.esquadrias e on e.id=s.esquadria_id where e.obra_id=p_obra_id;
 select count(*),
 count(*) filter(where m.origem<>'ESTORNO' and m.estorno_de_id is null
  and not exists(select 1 from public.ew_estoque_obras_movimentos x where x.estorno_de_id=m.id))
 into v_mov,v_mov_abertos from public.ew_estoque_obras_movimentos m where m.obra_id=p_obra_id;
 select count(*) into v_saldos from (
  select m.variacao_id,m.comprimento_mm,m.unidade,m.local_estoque
  from public.ew_estoque_obras_movimentos m where m.obra_id=p_obra_id
  group by 1,2,3,4 having sum(m.quantidade_delta)<>0
 ) saldo;
 select count(*) into v_insumos_saldos from (
  select m.insumo_id,m.local_estoque from public.ew_insumos_movimentos m
  where m.empresa_id=v_obra.empresa_id and m.obra_id=p_obra_id
  group by m.insumo_id,m.local_estoque having sum(m.quantidade_delta)<>0
 ) x;
 select count(*) into v_refs from (
  select a.id from public.classificacoes_tipologias_auditoria a
   join public.esquadrias e on e.id=a.esquadria_referencia_id
   where e.obra_id=p_obra_id and a.obra_id<>p_obra_id
  union all
  select r.id from public.esquadrias_descricoes_revisoes r
   join public.esquadrias e on e.id=r.esquadria_referencia_id
   where e.obra_id=p_obra_id and r.obra_id<>p_obra_id
 ) xs;
 v_conciliadas_nf:=public.ew_transferencias_nfe_conciliadas(p_obra_id);
 v_conciliadas:=v_conciliadas_nf;
 IF v_conciliadas=0 THEN
  v_conciliadas:=public.ew_transferencias_internas_conciliadas(p_obra_id);
 END IF;
 IF v_conciliadas>0 AND v_conciliadas=v_mov_abertos THEN
  v_mov_abertos:=0;
 ELSE
  v_conciliadas:=0;v_conciliadas_nf:=0;
 END IF;
 if v_rom>0 then v_motivos:=array_append(v_motivos,'Cancele todos os romaneios emitidos.');end if;
 if v_saida>0 then v_motivos:=array_append(v_motivos,'Estorne todas as saídas de produção ainda ativas.');end if;
 if v_lib>0 or v_lotes>0 or v_planos>0 or v_liberadas>0 then
  v_motivos:=array_append(v_motivos,'Cancele as liberações para corte e seus lotes.');end if;
 if v_fabr>0 then v_motivos:=array_append(v_motivos,'Existem quantidades fabricadas a conciliar.');end if;
 if v_mov_abertos>0 or v_saldos>0 then
  v_motivos:=array_append(v_motivos,'Estorne as movimentações do estoque e confira saldo zero por material e galpão.');end if;
 if v_insumos_saldos>0 then v_motivos:=array_append(v_motivos,
  'Estorne ou transfira todo o estoque de vidros e outros insumos antes de arquivar a obra.');end if;
 if v_refs>0 then v_motivos:=array_append(v_motivos,'Há referências vinculadas a outra obra.');end if;
 if exists(select 1 from public.ew_compras_solicitacoes s where s.empresa_id=v_obra.empresa_id and s.obra_id=p_obra_id and s.status='ABERTA') then
  v_motivos:=array_append(v_motivos,'Cancele as solicitações de compra abertas (e suas cotações) antes de excluir a obra.');end if;
 if exists(select 1 from public.ew_compras_pedidos p where p.empresa_id=v_obra.empresa_id and p.obra_id=p_obra_id and p.status<>'CANCELADO') then
  v_motivos:=array_append(v_motivos,'Estorne os recebimentos e cancele os pedidos de compra antes de excluir a obra.');end if;
 if exists(select 1 from public.ew_compras_recebimentos r join public.ew_compras_pedidos p on p.id=r.pedido_id and p.empresa_id=r.empresa_id where p.empresa_id=v_obra.empresa_id and p.obra_id=p_obra_id and r.estornado_em is null) then
  v_motivos:=array_append(v_motivos,'Estorne os recebimentos por pedido ainda ativos.');end if;
 if exists(select 1 from public.ew_obra_despesas d where d.empresa_id=v_obra.empresa_id and d.obra_id=p_obra_id and d.status<>'cancelada') then
  v_motivos:=array_append(v_motivos,'Cancele as despesas e notas fiscais ainda ativas no Financeiro antes de excluir a obra.');end if;
 -- Verifica faturamentos por status E cancelado_em para impedir arquivamento com faturamento residual ativo
 if exists(select 1 from public.ew_obra_faturamentos f where f.empresa_id=v_obra.empresa_id and f.obra_id=p_obra_id and (f.status<>'cancelado' or f.cancelado_em is null)) then
  v_motivos:=array_append(v_motivos,'Cancele todos os faturamentos ainda emitidos/ativos antes de excluir a obra.');end if;
 -- Verifica títulos, apropriações e reconhecimentos financeiros vinculados à obra (quando módulo empresarial existir)
 if to_regclass('ew_financeiro_interna.titulos') is not null then
  execute 'select count(*) from ew_financeiro_interna.titulos t join public.ew_obra_faturamentos f on f.id=t.origem_id and f.empresa_id=t.empresa_id where t.empresa_id=$1 and f.obra_id=$2 and t.origem_tipo=''FATURAMENTO_OBRA'' and t.cancelado_em is null'
   into v_titulos_ativos using v_obra.empresa_id, p_obra_id;
  if v_titulos_ativos>0 then
   v_motivos:=array_append(v_motivos,'Cancele os títulos financeiros de faturamento ainda ativos antes de excluir a obra.');end if;
 end if;
 if to_regclass('ew_financeiro_interna.apropriacoes_obra') is not null then
  execute 'select count(*) from ew_financeiro_interna.apropriacoes_obra a where a.empresa_id=$1 and a.obra_id=$2 and a.estornado_em is null'
   into v_aprop_ativas using v_obra.empresa_id, p_obra_id;
  if v_aprop_ativas>0 then
   v_motivos:=array_append(v_motivos,'Estorne as apropriações financeiras da obra antes de excluí-la.');end if;
 end if;
 if to_regclass('ew_financeiro_interna.reconhecimento_material') is not null then
  execute 'select count(*) from ew_financeiro_interna.reconhecimento_material r where r.empresa_id=$1 and r.obra_id=$2 and r.estornado_em is null'
   into v_reconc_ativas using v_obra.empresa_id, p_obra_id;
  if v_reconc_ativas>0 then
   v_motivos:=array_append(v_motivos,'Estorne os reconhecimentos de material vinculados à obra antes de excluí-la.');end if;
 end if;
 if v_obra.arquivada_em is not null then
  v_motivos:=array_append(v_motivos,'Esta obra já foi retirada do acompanhamento ativo.');end if;
 return jsonb_build_object(
 'obra_id',v_obra.id,'nome',v_obra.nome,'codigo',v_obra.codigo,'motivos',to_jsonb(v_motivos),
 'permitido',cardinality(v_motivos)=0,'arquivada_em',v_obra.arquivada_em,
 'resumo',jsonb_build_object(
  'esquadrias',v_n_esq,'liberacoes',v_lib,'liberacoes_canceladas',v_lib_cancel,
  'unidades_liberadas',v_liberadas,'fabricadas',v_fabr,'lotes_cem',v_lotes,
  'planos_liberados',v_planos,'romaneios',v_rom,'romaneios_cancelados',v_rom_cancel,
  'saidas_producao',v_saida,'saidas_canceladas',v_saida_cancel,
  'movimentos_estoque',v_mov,'movimentos_pendentes',v_mov_abertos,
  'transferencias_nfe_conciliadas',v_conciliadas_nf,
  'transferencias_conciliadas',v_conciliadas,
  'saldos_nao_zerados',v_saldos,'saldos_insumos_nao_zerados',v_insumos_saldos,
  'referencias_externas',v_refs,
  'titulos_faturamento_ativos',v_titulos_ativos,
  'apropriacoes_ativas',v_aprop_ativas,
  'reconhecimentos_material_ativos',v_reconc_ativas));
end;$function$;

REVOKE EXECUTE ON FUNCTION public.ew_inspecionar_reversao_obra(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_inspecionar_reversao_obra(uuid) TO authenticated;

-- 4. View ew_financeiro_interna.documentos_origem: preserva histórico legítimo, mas marca obra arquivada como
--    valido = false (não gera novos títulos pendentes) e acrescenta marcador [Arquivada] para não confundir com obra reimportada.
DO $$
BEGIN
  IF to_regclass('ew_financeiro_interna.documentos_origem') IS NOT NULL THEN
    EXECUTE $view$
      CREATE OR REPLACE VIEW ew_financeiro_interna.documentos_origem AS
       SELECT f.empresa_id,'FATURAMENTO_OBRA'::text origem_tipo,f.id origem_id,'RECEBER'::text tipo,
        ('Faturamento '||f.categoria||' · '||coalesce(o.nome,'Obra')||CASE WHEN o.arquivada_em IS NOT NULL THEN ' [Arquivada]' ELSE '' END)::text descricao,
        coalesce(nullif(o.cliente,''),o.nome,'Cliente') contraparte,
        coalesce(f.numero_documento,'') numero_documento,f.categoria categoria,f.data_faturamento competencia,
        round(f.valor_total*100)::bigint valor_centavos,
        (f.status='emitido' AND f.cancelado_em IS NULL AND o.arquivada_em IS NULL) valido
       FROM public.ew_obra_faturamentos f JOIN public.obras o ON o.empresa_id=f.empresa_id AND o.id=f.obra_id
       UNION ALL
       SELECT d.empresa_id,'DESPESA_OBRA',d.id,'PAGAR',
        'Despesa '||d.categoria||' · '||coalesce(o.nome,'Obra')||CASE WHEN o.arquivada_em IS NOT NULL THEN ' [Arquivada]' ELSE '' END,
        coalesce(nullif(d.fornecedor,''),'Fornecedor'),coalesce(d.numero_documento,''),d.categoria,d.data_documento,
        round(d.valor*100)::bigint,
        (d.status='aprovada' AND d.cancelado_em IS NULL AND o.arquivada_em IS NULL)
       FROM public.ew_obra_despesas d JOIN public.obras o ON o.empresa_id=d.empresa_id AND o.id=d.obra_id
       UNION ALL
       SELECT n.empresa_id,'NOTA_ESTOQUE',n.id,'PAGAR','Compra de estoque próprio',coalesce(f.nome,'Fornecedor'),
        coalesce(n.numero_documento,''),'estoque próprio',n.data_documento,n.valor_centavos,
        (n.status='ATIVA' AND n.cancelado_em IS NULL)
       FROM public.ew_compras_notas_empresa n LEFT JOIN public.ew_fornecedores f ON f.empresa_id=n.empresa_id AND f.id=n.fornecedor_id
    $view$;
  END IF;
END $$;

-- 5. RPC de auditoria dedicada: separa faturamentos legítimos históricos de divergências reais por (empresa_id, obra_id)
CREATE OR REPLACE FUNCTION public.ew_auditoria_faturamento_obras_arquivadas(p_empresa_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_ativos_arquivadas jsonb;
  v_sem_obra_empresa jsonb;
  v_itens_divergentes jsonb;
  v_reimportadas jsonb;
  v_itens_hist_arq integer := 0;
  v_itens_ativos_ok integer := 0;
  v_divergencias integer := 0;
BEGIN
  PERFORM public.ew_exigir_sessao_atual();
  IF v_uid IS NULL OR p_empresa_id IS NULL THEN
    RAISE EXCEPTION 'Empresa obrigatória.' USING ERRCODE = '42501';
  END IF;
  IF NOT (
    COALESCE(public.ew_pode(p_empresa_id, 'auditoria.consultar'), false)
    AND COALESCE(public.ew_pode(p_empresa_id, 'financeiro.consultar'), false)
    AND COALESCE(public.ew_pode(p_empresa_id, 'obras.consultar'), false)
  ) THEN
    RAISE EXCEPTION 'Acesso negado à auditoria de integridade de faturamentos.' USING ERRCODE = '42501';
  END IF;

  -- A. Faturamentos ainda emitidos/não cancelados em obra arquivada (anomalia crítica)
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'faturamento_id', f.id,
    'obra_id', f.obra_id,
    'obra_codigo', o.codigo,
    'obra_nome', o.nome,
    'arquivada_em', o.arquivada_em,
    'status', f.status,
    'cancelado_em', f.cancelado_em,
    'valor_total', f.valor_total,
    'data_faturamento', f.data_faturamento
  ) ORDER BY f.criado_em DESC), '[]'::jsonb)
  INTO v_ativos_arquivadas
  FROM public.ew_obra_faturamentos f
  JOIN public.obras o ON o.id = f.obra_id AND o.empresa_id = f.empresa_id
  WHERE f.empresa_id = p_empresa_id
    AND o.arquivada_em IS NOT NULL
    AND (f.status <> 'cancelado' OR f.cancelado_em IS NULL);

  -- B. Faturamentos sem obra correspondente na mesma empresa (empresa_id, obra_id)
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'faturamento_id', f.id,
    'obra_id', f.obra_id,
    'status', f.status,
    'valor_total', f.valor_total
  ) ORDER BY f.criado_em DESC), '[]'::jsonb)
  INTO v_sem_obra_empresa
  FROM public.ew_obra_faturamentos f
  WHERE f.empresa_id = p_empresa_id
    AND NOT EXISTS (
      SELECT 1 FROM public.obras o
      WHERE o.id = f.obra_id AND o.empresa_id = f.empresa_id
    );

  -- B2. Itens faturados cuja esquadria não pertence à mesma (empresa_id, obra_id) do cabeçalho
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'item_id', fi.id,
    'faturamento_id', fi.faturamento_id,
    'esquadria_id', fi.esquadria_id
  ) ORDER BY fi.id), '[]'::jsonb)
  INTO v_itens_divergentes
  FROM public.ew_obra_faturamentos_itens fi
  WHERE fi.empresa_id = p_empresa_id
    AND NOT EXISTS (
      SELECT 1
      FROM public.ew_obra_faturamentos f
      JOIN public.esquadrias e ON e.id = fi.esquadria_id AND e.empresa_id = f.empresa_id AND e.obra_id = f.obra_id
      WHERE f.id = fi.faturamento_id AND f.empresa_id = fi.empresa_id
    );

  -- C. Obras ativas reimportadas (mesmo código de obras arquivadas anteriores), associadas estritamente por UUID único
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'obra_ativa_id', oa.id,
    'codigo', oa.codigo,
    'nome', oa.nome,
    'faturamentos_emitidos_obra_ativa', (
      SELECT count(*) FROM public.ew_obra_faturamentos fa
      WHERE fa.empresa_id = p_empresa_id AND fa.obra_id = oa.id AND fa.status = 'emitido' AND fa.cancelado_em IS NULL
    ),
    'obras_arquivadas_mesmo_codigo', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'obra_arquivada_id', oq.id,
        'arquivada_em', oq.arquivada_em,
        'faturamentos_emitidos', (
          SELECT count(*) FROM public.ew_obra_faturamentos fq
          WHERE fq.empresa_id = p_empresa_id AND fq.obra_id = oq.id AND (fq.status <> 'cancelado' OR fq.cancelado_em IS NULL)
        ),
        'faturamentos_cancelados_historico', (
          SELECT count(*) FROM public.ew_obra_faturamentos fq
          WHERE fq.empresa_id = p_empresa_id AND fq.obra_id = oq.id AND fq.status = 'cancelado' AND fq.cancelado_em IS NOT NULL
        )
      ) ORDER BY oq.arquivada_em DESC), '[]'::jsonb)
      FROM public.obras oq
      WHERE oq.empresa_id = p_empresa_id
        AND oq.arquivada_em IS NOT NULL
        AND upper(btrim(coalesce(oq.codigo, ''))) <> ''
        AND upper(btrim(oq.codigo)) = upper(btrim(oa.codigo))
    )
  ) ORDER BY oa.codigo, oa.id), '[]'::jsonb)
  INTO v_reimportadas
  FROM public.obras oa
  WHERE oa.empresa_id = p_empresa_id
    AND oa.arquivada_em IS NULL
    AND upper(btrim(coalesce(oa.codigo, ''))) <> ''
    AND EXISTS (
      SELECT 1 FROM public.obras oq
      WHERE oq.empresa_id = p_empresa_id
        AND oq.arquivada_em IS NOT NULL
        AND upper(btrim(oq.codigo)) = upper(btrim(oa.codigo))
    );

  -- D. Contagem separada de itens faturados: obras ativas (emitidos) vs histórico de obras arquivadas/cancelados
  SELECT
    count(*) FILTER (WHERE o.arquivada_em IS NULL AND f.status = 'emitido' AND f.cancelado_em IS NULL),
    count(*) FILTER (WHERE o.arquivada_em IS NOT NULL OR f.status = 'cancelado' OR f.cancelado_em IS NOT NULL)
  INTO v_itens_ativos_ok, v_itens_hist_arq
  FROM public.ew_obra_faturamentos_itens fi
  JOIN public.ew_obra_faturamentos f ON f.id = fi.faturamento_id AND f.empresa_id = fi.empresa_id
  JOIN public.obras o ON o.id = f.obra_id AND o.empresa_id = f.empresa_id
  WHERE fi.empresa_id = p_empresa_id;

  v_divergencias := jsonb_array_length(v_ativos_arquivadas) + jsonb_array_length(v_sem_obra_empresa) + jsonb_array_length(v_itens_divergentes);

  RETURN jsonb_build_object(
    'empresa_id', p_empresa_id,
    'consultado_em', statement_timestamp(),
    'faturamentos_ativos_em_obra_arquivada', v_ativos_arquivadas,
    'faturamentos_sem_obra_empresa', v_sem_obra_empresa,
    'itens_faturados_esquadria_divergente', v_itens_divergentes,
    'obras_reimportadas_mesmo_codigo', v_reimportadas,
    'resumo', jsonb_build_object(
      'divergencias_criticas', v_divergencias,
      'itens_faturados_obras_ativas', v_itens_ativos_ok,
      'itens_faturados_historico_arquivado_ou_cancelado', v_itens_hist_arq,
      'ok_para_sincronizacao_externa', (v_divergencias = 0)
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.ew_auditoria_faturamento_obras_arquivadas(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_faturamento_obras_arquivadas(uuid) TO authenticated;

COMMIT;
