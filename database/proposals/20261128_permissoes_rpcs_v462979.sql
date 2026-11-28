-- Mantém as assinaturas e regras anteriores, exigindo flags nos dois RPCs legados.
CREATE OR REPLACE FUNCTION public.cadastrar_transporte_romaneio(p_tipo text, p_valor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_uid uuid:=auth.uid(); v_empresa uuid;v_valor text;v_id uuid;
BEGIN
  PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL THEN RAISE EXCEPTION 'Entre no EWGEST.'; END IF;
 SELECT ue.empresa_id INTO v_empresa FROM public.usuarios_empresas ue
 JOIN public.empresas e ON e.id=ue.empresa_id
 WHERE ue.usuario_id=v_uid AND ue.perfil IN ('administrador','gerenciador','supervisor','almoxarife')
 AND EXISTS(SELECT 1 FROM public.usuarios_login ul
     WHERE ul.usuario_id=v_uid AND ul.empresa_id=ue.empresa_id AND ul.ativo AND ul.perfil=ue.perfil)
 ORDER BY (e.nome='GVG ESQUADRIAS') DESC LIMIT 1;
 IF v_empresa IS NULL THEN RAISE EXCEPTION 'Apenas ADM, supervisor ou almoxarife podem cadastrar transportes.'; END IF;
 IF NOT coalesce(public.ew_pode(v_empresa,'romaneios.emitir'),false) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: romaneios.emitir' USING ERRCODE='42501'; END IF;
 v_valor:=upper(btrim(coalesce(p_valor,'')));
 IF p_tipo='motorista' THEN
  IF length(v_valor) NOT BETWEEN 2 AND 140 THEN RAISE EXCEPTION 'Informe nome de motorista válido.'; END IF;
  INSERT INTO public.romaneios_motoristas(empresa_id,nome) VALUES(v_empresa,v_valor)
  ON CONFLICT DO NOTHING;
  SELECT id INTO v_id FROM public.romaneios_motoristas
   WHERE empresa_id=v_empresa AND upper(btrim(nome))=v_valor;
 ELSIF p_tipo='veiculo' THEN
  IF v_valor !~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$' THEN
    RAISE EXCEPTION 'Placa inválida. Informe sete caracteres, como ABC1D23 ou ABC1234.';
  END IF;
  INSERT INTO public.romaneios_veiculos(empresa_id,placa) VALUES(v_empresa,v_valor)
  ON CONFLICT DO NOTHING;
  SELECT id INTO v_id FROM public.romaneios_veiculos
   WHERE empresa_id=v_empresa AND upper(btrim(placa))=v_valor;
 ELSE RAISE EXCEPTION 'Cadastro deve ser motorista ou veiculo.'; END IF;
 RETURN pg_catalog.jsonb_build_object('id',v_id,'tipo',p_tipo,'valor',v_valor);
END;$function$;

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
 -- Transferências internas históricas ficam conciliadas quando todas as NF-e
 -- físicas foram estornadas e o saldo em cada galpão já é exatamente zero.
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
 if exists(select 1 from public.ew_obra_faturamentos f where f.empresa_id=v_obra.empresa_id and f.obra_id=p_obra_id and f.status<>'cancelado') then
  v_motivos:=array_append(v_motivos,'Cancele os faturamentos ainda emitidos antes de excluir a obra.');end if;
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
  'referencias_externas',v_refs));
end;$function$;

REVOKE EXECUTE ON FUNCTION public.cadastrar_transporte_romaneio(text,text), public.ew_inspecionar_reversao_obra(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cadastrar_transporte_romaneio(text,text), public.ew_inspecionar_reversao_obra(uuid) TO authenticated;
